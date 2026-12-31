// SPDX-License-Identifier: Apache-2.0
import Cocoa
import ApplicationServices

final class SetupChecksView: NSView { override var isFlipped: Bool { true } }

final class ChemOfficeApplication: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let root: URL
    let work: URL
    init(root:URL = Bundle.main.resourceURL!,work:URL? = nil) {
        self.root = root; self.work = work ?? NativePaths.work(root:root)
        super.init()
    }
    let setupQueue = DispatchQueue(label:"ChemOLE Add-in for Mac installation checks")
    private var chemDrawInstallation = ChemDrawInstallationCheck() // Accessed only on setupQueue.
    private var verifiedHosts = Set<String>() // Accessed only on setupQueue.
    var setupStatus: NSTextField!
    var configurationButtons = [NSButton]()
    var helperButton: NSButton!
    var helper: Process?
    var output: FileHandle?
    var quitting = false
    var stoppingHelperForRevocation = false
    var preview = false
    var selfTest = false
    var setupRequested = false
    var mainWindow: NSWindow!
    var setupWindow: NSWindow!
    var statusItem: NSStatusItem!
    var statusMenu: NSMenu!
    var statusSummaryItem: NSMenuItem!
    var chemDrawMenuItem: NSMenuItem!
    var inDrawMenuItem: NSMenuItem!
    var loginMenuItem: NSMenuItem!
    var loginCheckbox: NSButton!
    var loginNote: NSTextField!
    var editorPopup: NSPopUpButton!
    let loginItem = NativeLoginItem()
    var shutdownTimeout: DispatchWorkItem?
    var helperShutdownTimeout: TimeInterval = 10
    var resumeHelperAfterShutdownFailure = false
    var details = [String:NSTextField]()
    var finishButton: NSButton!
    var timer: Timer?
    var terminationSignal: DispatchSourceSignal?
    var accessibilityObserver: NSObjectProtocol?
    var accessibilitySettleUntil = Date.distantPast
    var accessibilitySyncWorkItem: DispatchWorkItem?
    let trustProbeQueue = DispatchQueue(label: "com.chemole_addin.mac.trust-probe")
    var trustProbeInFlight = false
    var setupAttentionShown = false
    var checking = false
    var officeAccessDenied = Set<String>()
    var officeAccessRepairRequested = false
    var officeAccessRepairInProgress = false
    var officeAccessButtons = [String:NSButton]()
    var lastCheck = Date.distantPast
    var requirements = SetupRequirements()
    var startup = SetupStartupPolicy()
    var helperMessage = L("native.011")
    var latestActivity: HelperActivity?
    var failurePresentation = FailurePresentationPolicy()
    var presentingOperationFailure = false
    var version: String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? L("native.development") }
    var versionTitle: String {
        let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String
        return build.map { "v\(version) (\($0))" } ?? "v\(version)"
    }
    var appName: String { Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "ChemOLE Add-in for Mac" }
    var helperReady: Bool {
        guard let helper, helper.isRunning else { return false }
        return HelperStatus.read(work:work,expectedPID:helper.processIdentifier)?.phase == .ready
    }
    var readyForUse: Bool { startup.wantsRunning && requirements.satisfied && helperReady }

    static func run(preview: Bool = false, selfTest: Bool = false, setup: Bool = false) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ChemOfficeApplication()
        delegate.preview = preview; delegate.selfTest = selfTest; delegate.setupRequested = setup
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        buildApplicationMenu(); buildMainWindow(); buildSetupWindow(); buildStatusItem()
        if selfTest { runInterfaceSelfTest(); return }
        if preview {
            requirements = SetupRequirements(word:true,powerpoint:true,accessibility:true,applications:true)
            for key in OfficeHost.names { setDetail(key,L("native.013"),complete:true) }
            setDetail("accessibility",L("native.014"),complete:true)
            renderSetup(ready:true)
            if setupRequested { showSetup() } else { showMain() }
            return
        }
        if (try? Bundle.main.bundleURL.resourceValues(forKeys:[.volumeIsReadOnlyKey]).volumeIsReadOnly) == true {
            alert(L("install.copyTitle"),L("install.copyHint")); NSApp.terminate(nil); return
        }
        updateLoginState()
        let completed = UserDefaults.standard.string(forKey:"setupCompletedVersion")
        let configured = UserDefaults.standard.stringArray(forKey:"configuredOfficeHosts") ?? (completed == nil ? [] : ["word","powerpoint"])
        let newHost = OfficeHost.allCases.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0.bundle) != nil && !configured.contains($0.rawValue) }
        if ApplicationLaunchPolicy.showsSetup(requested:setupRequested || newHost,completedVersion:completed,currentVersion:version) {
            showSetup()
            if !liveAccessibilityTrustedSync() { requestAccessibility() }
        }
        signal(SIGTERM, SIG_IGN)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler { NSApp.terminate(nil) }
        termSource.resume()
        terminationSignal = termSource
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAccessibilityChange()
        }
        timer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in self?.refreshSetup() }
        refreshSetup(force:true)
    }
    private func liveAccessibilityTrustedSync() -> Bool {
        let monitorURL = root.appendingPathComponent("build/event-monitor")
        guard FileManager.default.isExecutableFile(atPath: monitorURL.path) else {
            return CGPreflightPostEventAccess()
        }
        let probe = Process()
        probe.executableURL = monitorURL
        probe.arguments = ["--check-trusted"]
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        do {
            try probe.run()
            probe.waitUntilExit()
            return probe.terminationStatus == 0
        } catch {
            return CGPreflightPostEventAccess()
        }
    }
    private func probeLiveAccessibility(completion: @escaping (Bool) -> Void) {
        guard !trustProbeInFlight else { return }
        trustProbeInFlight = true
        trustProbeQueue.async { [weak self] in
            guard let self else { return }
            let trusted = self.liveAccessibilityTrustedSync()
            DispatchQueue.main.async { [weak self] in
                self?.trustProbeInFlight = false
                completion(trusted)
            }
        }
    }
    private func applyAccessibilityTrust(_ trusted: Bool, triggerRefreshIfNeeded: Bool) {
        guard !preview && !selfTest && !quitting else { return }
        if !trusted {
            if requirements.accessibility || helper?.isRunning == true {
                handleAccessibilityRevoked(message: nil)
            }
            return
        }
        let changed = !requirements.accessibility
        requirements.accessibility = true
        setDetail("accessibility", L("native.014"), complete: true)
        if startup.shouldStart(requirements, processExists: helper != nil) {
            launchHelper()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.refreshSetup(force: false)
            }
        }
        if changed {
            if requirements.satisfied { setupAttentionShown = false }
            renderSetup(ready: readyForUse)
            if triggerRefreshIfNeeded && !requirements.satisfied {
                refreshSetup(force: false)
            }
        }
    }
    private func handleAccessibilityChange() {
        // System Settings posts com.apple.accessibility.api ~5-20ms BEFORE tccd commits
        // the new Accessibility state. Probe via a fresh child process after settle delay
        // so neither HIServices' cache nor TCCAccessResetInternal (-) can leave stale state.
        accessibilitySettleUntil = Date().addingTimeInterval(0.25)
        accessibilitySyncWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.syncAccessibilityState(triggerRefreshIfNeeded: true)
        }
        accessibilitySyncWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: workItem)
    }
    private func syncAccessibilityState(triggerRefreshIfNeeded: Bool) {
        guard !preview && !selfTest && !quitting else { return }
        guard Date() >= accessibilitySettleUntil else { return }
        probeLiveAccessibility { [weak self] trusted in
            self?.applyAccessibilityTrust(trusted, triggerRefreshIfNeeded: triggerRefreshIfNeeded)
        }
    }
    private func handleAccessibilityRevoked(message:String?) {
        let wasTrusted = requirements.accessibility
        requirements.accessibility = false
        setDetail("accessibility",L("native.101",appName),complete:false)
        helperMessage = message ?? L("native.005")
        // Do not steal focus from System Settings when the user revokes Accessibility live.
        if wasTrusted { setupAttentionShown = true }
        if let helper, helper.isRunning {
            if !stoppingHelperForRevocation {
                stoppingHelperForRevocation = true
                helper.terminate()
            }
        }
        renderSetup(ready:false)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        showMain()
        if !preview { refreshSetup(force:true) }
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if !preview && !selfTest && loginCheckbox != nil { updateLoginState(); updateEditorSelector() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func buildApplicationMenu() {
        let main = NSMenu(), applicationItem = NSMenuItem()
        main.addItem(applicationItem)
        let application = NSMenu(title:appName); applicationItem.submenu = application
        for (title,action,key) in [(L("native.015"),#selector(showMain),","),(L("native.016"),#selector(quitApp),"q")] {
            let item = NSMenuItem(title:title,action:action,keyEquivalent:key); item.target = self; application.addItem(item)
        }
        NSApp.mainMenu = main
    }
    func button(_ title:String,_ action:Selector) -> NSButton {
        let button = NSButton(title:title,target:self,action:action)
        button.bezelStyle = .rounded; configurationButtons.append(button)
        return button
    }
    func label(_ text:String,size:CGFloat = 13,bold:Bool = false) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString:text)
        field.font = bold ? .boldSystemFont(ofSize:size) : .systemFont(ofSize:size)
        return field
    }
    func window(_ title:String,width:CGFloat,height:CGFloat) -> NSWindow {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title = title; window.isReleasedWhenClosed = false; window.center()
        return window
    }
    func contentStack(_ window:NSWindow) -> NSStackView {
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!; content.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:content.leadingAnchor,constant:28),stack.trailingAnchor.constraint(equalTo:content.trailingAnchor,constant:-28),stack.topAnchor.constraint(equalTo:content.topAnchor,constant:26),stack.bottomAnchor.constraint(lessThanOrEqualTo:content.bottomAnchor,constant:-26)])
        return stack
    }
    func buildMainWindow() {
        mainWindow = window(appName,width:760,height:390)
        let stack = contentStack(mainWindow)
        stack.addArrangedSubview(label(appName,size:25,bold:true))
        let intro = label(L("native.024"))
        stack.addArrangedSubview(intro); intro.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        let actions = NSStackView(); actions.orientation = .horizontal; actions.spacing = 12; actions.distribution = .fillEqually
        for (title,action) in [(L("native.025"),#selector(showSetup)),(L("native.027"),#selector(installAddins)),(L("native.016"),#selector(quitApp))] {
            let entry = button(title,action); actions.addArrangedSubview(entry)
        }
        stack.addArrangedSubview(actions); actions.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        let editorLabel = label(NativeLocalization.currentLanguage == "zh" ? "结构式编辑软件" : "Structure editor")
        editorPopup = NSPopUpButton(frame:.zero,pullsDown:false)
        editorPopup.target = self; editorPopup.action = #selector(changeEditorPreference)
        updateEditorSelector()
        let editorRow = NSStackView(views:[editorLabel,editorPopup])
        editorRow.orientation = .horizontal; editorRow.alignment = .centerY; editorRow.spacing = 12
        stack.addArrangedSubview(editorRow)
        loginCheckbox = NSButton(checkboxWithTitle:L("native.029"),target:self,action:#selector(toggleLoginItem))
        stack.addArrangedSubview(loginCheckbox)
        loginNote = label(backgroundRunNote,size:12)
        loginNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(loginNote); loginNote.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
    }
    func buildStatusItem() {
        let zh = NativeLocalization.currentLanguage == "zh"
        statusItem = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        statusItem.button?.image = NativeMenuIcon.image(at:root.appendingPathComponent("assets/menu-bar-icon.png"))
        statusItem.button?.toolTip = appName
        statusMenu = NSMenu(title:appName)
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        statusSummaryItem = NSMenuItem(title:"\(L("native.077")) · v\(version)",action:nil,keyEquivalent:"")
        statusSummaryItem.isEnabled = false
        statusMenu.addItem(statusSummaryItem)
        statusMenu.addItem(.separator())
        chemDrawMenuItem = NSMenuItem(title:"",action:#selector(selectChemDrawEditor),keyEquivalent:"")
        chemDrawMenuItem.target = self
        statusMenu.addItem(chemDrawMenuItem)
        inDrawMenuItem = NSMenuItem(title:"",action:#selector(selectInDrawEditor),keyEquivalent:"")
        inDrawMenuItem.target = self
        statusMenu.addItem(inDrawMenuItem)
        statusMenu.addItem(.separator())
        let setupItem = NSMenuItem(title:zh ? "设置与权限…" : "Setup & Permissions…",action:#selector(showSetup),keyEquivalent:"")
        setupItem.target = self
        statusMenu.addItem(setupItem)
        let repairItem = NSMenuItem(title:zh ? "修复 Office 加载项…" : "Repair Office Add-in…",action:#selector(installAddins),keyEquivalent:"")
        repairItem.target = self
        statusMenu.addItem(repairItem)
        loginMenuItem = NSMenuItem(title:L("native.029"),action:#selector(toggleLoginItemFromMenu),keyEquivalent:"")
        loginMenuItem.target = self
        statusMenu.addItem(loginMenuItem)
        statusMenu.addItem(.separator())
        let quitItem = NSMenuItem(title:zh ? "退出 \(appName)" : "Quit \(appName)",action:#selector(quitApp),keyEquivalent:"")
        quitItem.target = self
        statusMenu.addItem(quitItem)
        statusItem.menu = statusMenu
        updateEditorSelector()
    }
    func menuWillOpen(_ menu: NSMenu) {
        if !preview && !selfTest { updateEditorSelector(); updateLoginState() }
    }
    func updateEditorSelector() {
        let zh = NativeLocalization.currentLanguage == "zh"
        let hasCD = !ChemDrawApplication.installed(kind:.chemdraw).isEmpty
        let hasID = !ChemDrawApplication.installed(kind:.indraw).isEmpty
        let cdTitle = hasCD
            ? (zh ? "ChemDraw（CDX → ChemDraw，INT → InDraw）" : "ChemDraw (CDX -> ChemDraw, INT -> InDraw)")
            : (zh ? "ChemDraw（未安装；将回退至 InDraw）" : "ChemDraw (Not installed; falls back to InDraw)")
        let idTitle = hasID
            ? (zh ? "InDraw（始终用 InDraw）" : "InDraw (Always use InDraw)")
            : (zh ? "InDraw（未安装）" : "InDraw (Not installed)")
        let current = EditorPreference.load(work:work)
        if editorPopup != nil {
            let items: [(EditorPreference, String)] = [(.chemdraw, cdTitle), (.indraw, idTitle)]
            editorPopup.removeAllItems()
            for (pref, title) in items {
                editorPopup.addItem(withTitle:title)
                editorPopup.lastItem?.representedObject = pref.rawValue
            }
            if let idx = items.firstIndex(where:{ $0.0 == current }) { editorPopup.selectItem(at:idx) }
            else { editorPopup.selectItem(at:0) }
        }
        if chemDrawMenuItem != nil && inDrawMenuItem != nil {
            chemDrawMenuItem.title = cdTitle
            chemDrawMenuItem.state = current == .chemdraw ? .on : .off
            chemDrawMenuItem.isEnabled = true
            inDrawMenuItem.title = idTitle
            inDrawMenuItem.state = current == .indraw ? .on : .off
            inDrawMenuItem.isEnabled = hasID || current == .indraw
        }
    }
    private func applyEditorPreference(_ pref: EditorPreference) {
        do { try pref.save(work:work); updateEditorSelector() }
        catch { alert(L("native.048"),error.localizedDescription) }
    }
    @objc func selectChemDrawEditor() { applyEditorPreference(.chemdraw) }
    @objc func selectInDrawEditor() { applyEditorPreference(.indraw) }
    @objc func changeEditorPreference() {
        guard let raw = editorPopup.selectedItem?.representedObject as? String,
              let pref = EditorPreference(rawValue:raw) else { return }
        applyEditorPreference(pref)
    }
    func buildSetupWindow() {
        setupWindow = window(L("native.031"),width:840,height:700)
        let stack = contentStack(setupWindow)
        stack.addArrangedSubview(label(L("native.025"),size:25,bold:true))
        setupStatus = label(L("native.033"),size:14,bold:true); stack.addArrangedSubview(setupStatus)
        let intro = label(L("native.034"))
        stack.addArrangedSubview(intro); intro.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
        let document = SetupChecksView(); document.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = document
        let checks = NSStackView(); checks.orientation = .vertical; checks.alignment = .leading; checks.spacing = 18
        checks.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(checks)
        stack.addArrangedSubview(scroll)
        NSLayoutConstraint.activate([scroll.widthAnchor.constraint(equalTo:stack.widthAnchor),scroll.heightAnchor.constraint(equalToConstant:240),document.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor),checks.leadingAnchor.constraint(equalTo:document.leadingAnchor),checks.trailingAnchor.constraint(equalTo:document.trailingAnchor),checks.topAnchor.constraint(equalTo:document.topAnchor),checks.bottomAnchor.constraint(equalTo:document.bottomAnchor)])
        for (key,title,action,buttonTitle) in [
            ("word",L("native.035"),#selector(officeFolderSettings),L("native.036")),
            ("powerpoint",L("native.037"),#selector(officeFolderSettings),L("native.036")),
            ("excel",L("excel.access"),#selector(officeFolderSettings),L("native.036")),
            ("accessibility",L("native.039"),#selector(accessibilitySettings),L("native.040")),
            ("helper",L("native.041"),#selector(startHelper),L("native.042"))
        ] {
            let heading = label(title,size:14,bold:true), detail = label(key == "helper" ? helperMessage : L("native.043"))
            details[key] = detail
            let words = NSStackView(views:[heading,detail]); words.orientation = .vertical; words.alignment = .leading; words.spacing = 5
            let actionButton = button(buttonTitle,action)
            if OfficeHost(rawValue:key) != nil { actionButton.identifier = NSUserInterfaceItemIdentifier(key); officeAccessButtons[key] = actionButton }
            if key == "helper" { helperButton = actionButton }
            let row = NSStackView(views:[words,actionButton]); row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 16
            checks.addArrangedSubview(row); row.widthAnchor.constraint(equalTo:checks.widthAnchor).isActive = true
            words.widthAnchor.constraint(equalTo:row.widthAnchor,constant:-248).isActive = true
            detail.widthAnchor.constraint(equalTo:words.widthAnchor).isActive = true
            actionButton.widthAnchor.constraint(equalToConstant:232).isActive = true
        }
        let note = label(L("native.044",appName),size:12)
        note.textColor = .secondaryLabelColor; stack.addArrangedSubview(note)
        note.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        finishButton = button(L("native.045"),#selector(finishSetup)); finishButton.keyEquivalent = "\r"; finishButton.isEnabled = false
        stack.addArrangedSubview(finishButton)
    }
    var backgroundRunNote: String {
        NativeLocalization.currentLanguage == "zh"
            ? "关闭窗口后继续在后台运行；可通过菜单栏图标快速切换编辑器、管理设置或退出，也可从“应用程序”或聚焦搜索重新打开此窗口。"
            : "Runs in the background after closing the window. Use the menu bar icon to switch editors, open settings, or quit, or reopen from Applications or Spotlight."
    }
    @objc func showMain() {
        if !preview && !selfTest { updateLoginState(); updateEditorSelector() }
        mainWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    @objc func showSetup() {
        setupWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    @objc func finishSetup() {
        guard preview || readyForUse else { return }
        setupWindow.orderOut(nil); showMain()
    }
    func updateLoginState() {
        let state = loginItem.state
        loginCheckbox.allowsMixedState = state == .requiresApproval
        loginCheckbox.state = state == .enabled ? .on : state == .requiresApproval ? .mixed : .off
        loginNote.stringValue = state == .requiresApproval ? L("native.046") : backgroundRunNote
        if loginMenuItem != nil {
            loginMenuItem.state = state == .enabled ? .on : state == .requiresApproval ? .mixed : .off
        }
    }
    @objc func toggleLoginItem() {
        guard !preview && !selfTest else { loginCheckbox.state = .off; return }
        setLoginItemEnabled(loginCheckbox.state != .off)
    }
    @objc func toggleLoginItemFromMenu() {
        guard !preview && !selfTest else { return }
        setLoginItemEnabled(loginItem.state != .enabled)
    }
    private func setLoginItemEnabled(_ enabled:Bool) {
        do {
            try loginItem.setEnabled(enabled); updateLoginState()
            if enabled && loginItem.state == .requiresApproval { loginItem.openApprovalSettings() }
        } catch {
            updateLoginState(); alert(L("native.048"),error.localizedDescription)
        }
    }
    func setDetail(_ key:String,_ text:String,complete:Bool) {
        details[key]?.stringValue = text; details[key]?.textColor = complete ? .systemGreen : .secondaryLabelColor
    }
    func renderSetup(ready:Bool) {
        finishButton.isEnabled = ready
        helperButton.title = L("native.042")
        let message: String
        if ready {
            if let error = latestActivity?.error { setDetail("helper",L("native.071")+error,complete:false); message = L("native.072") }
            else if latestActivity?.busy == true { setDetail("helper",latestActivity?.message ?? L("native.073"),complete:false); message = L("native.074") }
            else { setDetail("helper",L("native.075"),complete:true); message = L("native.076") }
        } else { setDetail("helper",helperMessage,complete:false); message = startup.wantsRunning ? L("native.077") : L("native.078") }
        setupStatus.stringValue = "\(message) · v\(version)"
        statusSummaryItem?.title = "\(message) · v\(version)"
    }
    func runInterfaceSelfTest() {
        func buttons(_ view:NSView) -> [NSButton] {
            if view is NSPopUpButton { return [] }
            return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons($0) }
        }
        let expectedMain = [L("native.025"),L("native.027"),L("native.016"),L("native.029")]
        let initiallyBlocked = !finishButton.isEnabled
        for key in OfficeHost.names { setDetail(key,L("native.013"),complete:true) }
        setDetail("accessibility",L("native.014"),complete:true)
        renderSetup(ready:true)
        func texts(_ view:NSView) -> [String] { (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap { texts($0) } }
        let menuActions = statusMenu.items.compactMap(\.action)
        var valid = !texts(mainWindow.contentView!).contains { $0.contains(L("native.076")) || $0.contains("v"+version) }
            && buttons(mainWindow.contentView!).map(\.title) == expectedMain
            && statusItem != nil && statusMenu.items.count == 10
            && menuActions == [#selector(selectChemDrawEditor), #selector(selectInDrawEditor), #selector(showSetup), #selector(installAddins), #selector(toggleLoginItemFromMenu), #selector(quitApp)]
            && details.count == 5 && buttons(setupWindow.contentView!).count == 6
            && initiallyBlocked && finishButton.isEnabled && NSApp.activationPolicy() == .accessory
            && Bundle.main.object(forInfoDictionaryKey:"LSUIElement") as? Bool == true
            && configurationButtons.allSatisfy { $0.target === self && $0.action != nil && responds(to:$0.action!) }
            && ["build/chemoffice","build/event-monitor","office/addin/manifest.xml","assets/demo.cdxml","assets/banner.svg","assets/menu-bar-icon.png"].allSatisfy { FileManager.default.fileExists(atPath:root.appendingPathComponent($0).path) }
            && {
                guard let iconFile = Bundle.main.object(forInfoDictionaryKey:"CFBundleIconFile") as? String, !iconFile.isEmpty else { return false }
                let fileName = iconFile.hasSuffix(".icns") ? iconFile : iconFile + ".icns"
                return FileManager.default.fileExists(atPath:root.appendingPathComponent(fileName).path)
            }()
            && !mainWindow.contentView!.subviews.flatMap(\.subviews).contains { $0.identifier?.rawValue == "brand-banner" }
        var failure = HelperActivity()
        failure.operation = "save"; failure.error = "Test write-back failure"; failure.editing = true
        let failureDialog = operationFailureAlert(OperationFailureNotice(failure))
        valid = valid && failureDialog.messageText == L("operation.saveFailed")
            && failureDialog.informativeText.contains("Test write-back failure")
            && failureDialog.informativeText.contains(L("operation.keepDraft"))
            && failureDialog.alertStyle == .warning && failureDialog.buttons.count == 1
            && !setupWindow.isVisible
        if let destination = ProcessInfo.processInfo.environment["CFM_UI_SNAPSHOTS"] {
            do {
                let directory = URL(fileURLWithPath:destination); try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                for (name,window) in [("main",mainWindow!),("setup",setupWindow!)] {
                    window.contentView!.layoutSubtreeIfNeeded()
                    let view = window.contentView!, bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    let picture = NSImage(size:view.bounds.size); picture.lockFocus()
                    NSColor.windowBackgroundColor.setFill(); view.bounds.fill(); bitmap.draw(in:view.bounds); picture.unlockFocus()
                    let flattened = NSBitmapImageRep(data:picture.tiffRepresentation!)!
                    try flattened.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(name+".png"))
                }
            } catch { valid = false; print("FAIL UI snapshots: \(error)") }
        }
        print(valid ? "PASS menu bar icon with quick editor switcher, setup/repair/login/quit actions, no update UI, main window reachable on reopen" : "FAIL native app interface self-test")
        exit(valid ? 0 : 1)
    }
    func refreshSetup(force:Bool = false) {
        guard !preview && !quitting else { return }
        let systemSettingsActive = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
        if !requirements.satisfied || !helperReady || systemSettingsActive {
            syncAccessibilityState(triggerRefreshIfNeeded: false)
        }
        if let helper {
            latestActivity = HelperActivity.read(work:work,pid:helper.processIdentifier)
            if !presentingOperationFailure, let notice = failurePresentation.notice(latestActivity) {
                presentingOperationFailure = true
                NSApp.activate(ignoringOtherApps:true)
                operationFailureAlert(notice).runModal()
                presentingOperationFailure = false
            }
        } else { latestActivity = nil }
        let ready = readyForUse
        if setupWindow.isVisible || !ready || force { renderSetup(ready:ready) }
        let checkInterval: TimeInterval = requirements.satisfied ? (setupWindow.isVisible ? 15 : 60) : 1
        guard !checking, force || officeAccessRepairRequested || Date().timeIntervalSince(lastCheck) >= checkInterval else { return }
        checking = true; lastCheck = Date()
        let repairOfficeAccess = officeAccessRepairRequested
        officeAccessRepairRequested = false
        officeAccessRepairInProgress = repairOfficeAccess
        if repairOfficeAccess { officeAccessButtons.values.forEach { $0.isEnabled = false } }
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? ""
        // Protected-container requests can wait for macOS consent. Keep the UI responsive.
        setupQueue.async { [self] in
            let hosts = OfficeHost.names.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier:NativePaths.officeBundles[$0]!) != nil }
            let hasChemDraw = chemDrawInstallation.hasInstallation(force:force)
            let installer = NativeInstaller(root:root,hosts:hosts)
            var failure: String?
            var repairFailure: String?
            if repairOfficeAccess {
                do { try NativeInstaller.resetOfficeFileAccess(bundleIdentifier:bundleIdentifier) }
                catch { repairFailure = error.localizedDescription }
            }
            if force || repairOfficeAccess { verifiedHosts.removeAll() }
            do {
                _ = try installer.install(report:false,verifiedHosts:verifiedHosts)
                verifiedHosts = Set(hosts).subtracting(installer.hostIssues.keys)
            } catch {
                verifiedHosts.removeAll()
                failure = error.localizedDescription
            }
            let liveTrusted = liveAccessibilityTrustedSync()
            DispatchQueue.main.async { [self] in
                checking = false
                officeAccessRepairInProgress = false
                officeAccessButtons.values.forEach { $0.isEnabled = true }
                officeAccessDenied = installer.deniedHosts
                let word = !hosts.contains("word") || (failure == nil && installer.hostIssues["word"] == nil)
                let powerpoint = !hosts.contains("powerpoint") || (failure == nil && installer.hostIssues["powerpoint"] == nil)
                let excel = !hosts.contains("excel") || (failure == nil && installer.hostIssues["excel"] == nil)
                let trusted = Date() >= accessibilitySettleUntil ? liveTrusted : requirements.accessibility
                requirements = SetupRequirements(word:word,powerpoint:powerpoint,excel:excel,accessibility:trusted,applications:hasChemDraw && !hosts.isEmpty)
                for (host,name,ok) in [("word","Word",word),("powerpoint","PowerPoint",powerpoint),("excel","Excel",excel)] {
                    let text: String
                    if !hosts.contains(host) { text = L("native.094",name) }
                    else if ok { text = L("native.013") }
                    else if officeAccessDenied.contains(host) { text = L("native.096",name) }
                    else { text = L("native.097",installer.hostIssues[host] ?? "") }
                    setDetail(host,failure ?? text,complete:ok && failure == nil)
                    officeAccessButtons[host]?.title = officeAccessDenied.contains(host) ? L("native.098") : L("native.036")
                }
                setDetail("accessibility",requirements.accessibility ? L("native.014") : L("native.101",appName),complete:requirements.accessibility)
                if word && powerpoint && excel && failure == nil { UserDefaults.standard.set(version,forKey:"installedVersion") }
                else { UserDefaults.standard.removeObject(forKey:"installedVersion") }
                if !hasChemDraw { helperMessage = L("native.102") }
                else if hosts.isEmpty { helperMessage = L("native.103") }
                else if !startup.wantsRunning { helperMessage = L("native.104") }
                else if !requirements.satisfied { helperMessage = L("native.011") }
                if startup.shouldStart(requirements,processExists:helper != nil) { launchHelper() }
                let ready = readyForUse
                if ready {
                    UserDefaults.standard.set(version,forKey:"setupCompletedVersion")
                    UserDefaults.standard.set(hosts,forKey:"configuredOfficeHosts")
                }
                else {
                    if let helper, helper.isRunning {
                        let health = HelperStatus.read(work:work,expectedPID:helper.processIdentifier)
                        helperMessage = health?.message ?? L("native.106")
                    }
                }
                renderSetup(ready:ready)
                if requirements.satisfied { setupAttentionShown = false }
                else if !setupAttentionShown { setupAttentionShown = true; showSetup() }
                if let repairFailure { alert(L("native.107"),repairFailure) }
            }
        }
    }
    func operationFailureAlert(_ notice:OperationFailureNotice) -> NSAlert {
        let dialog = NSAlert()
        dialog.alertStyle = .warning
        dialog.messageText = notice.title
        dialog.informativeText = notice.message
        dialog.addButton(withTitle:L("native.108"))
        return dialog
    }
    @discardableResult func alert(_ title:String,_ message:String,confirm:String = L("native.108"),cancel:Bool = false) -> Bool {
        NSApp.activate(ignoringOtherApps:true)
        let dialog = NSAlert(); dialog.messageText = title; dialog.informativeText = message
        dialog.addButton(withTitle:confirm)
        if cancel { dialog.addButton(withTitle:L("native.109")) }
        return dialog.runModal() == .alertFirstButtonReturn
    }
    @objc func installAddins() {
        showSetup()
        guard !preview else { return }
        startup.resume(); trustConnection()
        if !officeAccessDenied.isEmpty { requestOfficeAccessRepair() }
        else { refreshSetup(force:true) }
    }
    @objc func trustConnection() {
        guard !preview else { return }
        do {
            let installer = NativeInstaller(root:root)
            let cert = try installer.prepareTLS()
            if installer.certificateTrusted(cert) { return }
            guard alert(L("native.110"), L("native.111"),confirm:L("native.112"),cancel:true) else { return }
            try installer.trustCertificate(cert)
            alert(L("native.113"), L("native.114"))
        } catch { alert(L("native.115"),error.localizedDescription) }
    }
    @objc func startHelper() {
        guard !preview else { return }
        startup.resume(); helperMessage = L("native.116"); refreshSetup(force:true)
    }
    func launchHelper() {
        guard helper == nil else { return }
        do {
            try FileManager.default.createDirectory(at:work,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let log = work.appendingPathComponent("application.log")
            if !FileManager.default.fileExists(atPath:log.path) { FileManager.default.createFile(atPath:log.path,contents:nil) }
            output = try FileHandle(forWritingTo:log); output?.seekToEndOfFile()
            let process = Process()
            process.executableURL = root.appendingPathComponent("build/chemoffice"); process.arguments = ["run"]
            var env = ProcessInfo.processInfo.environment
            env["CFM_PARENT_PID"] = String(getpid())
            process.environment = env
            process.standardOutput = output; process.standardError = output
            observeHelperExit(process)
            try process.run(); helper = process; helperMessage = L("native.106")
        } catch {
            try? output?.close(); output = nil
            startup.failed(requirements); helperMessage = error.localizedDescription
            alert(L("operation.helperFailed"),helperMessage)
        }
    }
    func observeHelperExit(_ process:Process) {
        process.terminationHandler = { [weak self] child in
            DispatchQueue.main.async {
                guard let self, self.helper === child else { return }
                let health = HelperStatus.read(work:self.work,expectedPID:child.processIdentifier)
                let wasStoppingForRevocation = self.stoppingHelperForRevocation
                self.stoppingHelperForRevocation = false
                self.helper = nil; try? self.output?.close(); self.output = nil
                if self.quitting {
                    self.shutdownTimeout?.cancel(); self.shutdownTimeout = nil
                    NSApp.terminate(nil); return
                }
                if wasStoppingForRevocation || health?.phase == .accessibilityRevoked {
                    self.handleAccessibilityRevoked(message:health?.message)
                    self.syncAccessibilityState(triggerRefreshIfNeeded: true)
                    return
                }
                if Date() >= self.accessibilitySettleUntil, !self.liveAccessibilityTrustedSync() {
                    self.handleAccessibilityRevoked(message:health?.message)
                    return
                }
                if self.startup.wantsRunning {
                    self.startup.failed(self.requirements)
                    self.helperMessage = health?.message ?? L("native.117")
                    self.alert(L("operation.helperFailed"),self.helperMessage)
                } else { self.helperMessage = L("native.104") }
                self.renderSetup(ready:false)
            }
        }
    }

    @objc func stopHelper() {
        startup.pause(); helperMessage = L("native.104")
        if let helper, helper.isRunning { helper.terminate() }
        renderSetup(ready:false)
    }
    func requestOfficeAccessRepair() {
        guard !preview && !officeAccessRepairRequested && !officeAccessRepairInProgress else { return }
        officeAccessRepairRequested = true; startup.resume()
        helperMessage = L("native.121")
        renderSetup(ready:false); refreshSetup(force:true)
    }
    @objc func officeFolderSettings(_ sender:NSButton) {
        if let host = sender.identifier?.rawValue, officeAccessDenied.contains(host) { requestOfficeAccessRepair() }
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
    }
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    @objc func accessibilitySettings() {
        if !preview { requestAccessibility() }
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc func quitApp() { NSApp.terminate(nil) }
    func shutdownFailed(_ error:Error) {
        shutdownTimeout?.cancel(); shutdownTimeout = nil
        quitting = false
        if resumeHelperAfterShutdownFailure { startup.resume() }
        resumeHelperAfterShutdownFailure = false
        alert(L("app.quitFailed"),error.localizedDescription)
        refreshSetup(force:true)
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if let helper, helper.isRunning {
            if !quitting {
                quitting = true; resumeHelperAfterShutdownFailure = startup.wantsRunning
                let timeout = DispatchWorkItem { [weak self] in
                    guard let self, self.quitting, self.helper === helper else { return }
                    // Exit can race its main-queue callback. Leave that callback
                    // to finish shutdown when the process has already stopped.
                    guard helper.isRunning else { return }
                    self.shutdownFailed(ChemOfficeError(L("app.stopFailed")))
                }
                shutdownTimeout = timeout
                DispatchQueue.main.asyncAfter(deadline:.now()+helperShutdownTimeout,execute:timeout)
                stopHelper()
            }
            // Return to the outer event loop so the helper's main-queue exit
            // callback can run. terminateLater nests a loop inside this queue
            // and prevents that callback from supplying its termination reply.
            return .terminateCancel
        }
        shutdownTimeout?.cancel(); shutdownTimeout = nil
        timer?.invalidate()
        terminationSignal?.cancel()
        terminationSignal = nil
        accessibilitySyncWorkItem?.cancel()
        accessibilitySyncWorkItem = nil
        if let accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
            self.accessibilityObserver = nil
        }
        return .terminateNow
    }
}
