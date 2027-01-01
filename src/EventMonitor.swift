// SPDX-License-Identifier: Apache-2.0
// Managed figures and native OLE double clicks use the chemistry transaction worker.
// Clipboard access is scoped to an explicit Office paste of recognized chemical data.
import Cocoa
import ApplicationServices
let emitLock = NSLock()
let nativeOLEReplaySignature: Int64 = 0x43464d4f4c45

if CommandLine.arguments.dropFirst().first == "--discover-chemdraw" {
    let data = try JSONEncoder().encode(ChemDrawApplication.installed())
    print(String(decoding: data, as: UTF8.self))
    exit(0)
}

func runningApplication(_ target: String) -> NSRunningApplication? {
    if target.hasPrefix("/") {
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.resolvingSymlinksInPath().path == target }
    }
    return NSRunningApplication.runningApplications(withBundleIdentifier: target).first
}


if CommandLine.arguments.dropFirst().first == "--frontmost" {
    print(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")
    exit(0)
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--is-running" {
    print(runningApplication(CommandLine.arguments[2]) == nil ? "no" : "yes")
    exit(0)
}
if CommandLine.arguments.dropFirst().first == "--check-trusted" {
    // CGPreflightPostEventAccess() performs a read-only TCCAccessPreflight check
    // instead of AXIsProcessTrusted() (which calls TCCAccessRequest and silently
    // re-inserts a deleted app back into System Settings -> Accessibility).
    // Running it in a fresh short-lived child process avoids SkyLight's per-process cache.
    exit(CGPreflightPostEventAccess() ? 0 : 1)
}
if [5,6].contains(CommandLine.arguments.count) && CommandLine.arguments[1] == "--native-ole-open" {
    let host = CommandLine.arguments.count == 6 ? CommandLine.arguments[5] : "powerpoint"
    guard let office = OfficeHost(rawValue:host), let app = runningApplication(office.bundle),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
          let selected = selectedOfficeFigure(host),
          selected.reference == CommandLine.arguments[3], selected.tag == CommandLine.arguments[4],
          let data = Data(base64Encoded:CommandLine.arguments[2]), data.count < 16384,
          let down = CGEvent(withDataAllocator:nil,data:data as CFData), down.type == .leftMouseDown,
          down.getIntegerValueField(.mouseEventClickState) == 2,
          let up = down.copy() else { print("skipped"); exit(0) }
    down.setIntegerValueField(.eventSourceUserData,value:nativeOLEReplaySignature)
    up.setIntegerValueField(.eventSourceUserData,value:nativeOLEReplaySignature)
    down.timestamp = DispatchTime.now().uptimeNanoseconds
    up.type = .leftMouseUp; up.timestamp = down.timestamp+1_000_000
    down.post(tap:.cghidEventTap); up.post(tap:.cghidEventTap)
    RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    print("replayed"); exit(0)
}
func cancelOfficeMenus(_ ax:AXUIElement) {
    guard let raw = attribute(ax,kAXMenuBarAttribute) else { return }
    var pending = [unsafeBitCast(raw,to:AXUIElement.self)], menus = [AXUIElement](), visited = 0
    while let item = pending.popLast(), visited < 5000 {
        visited += 1
        if attribute(item,kAXRoleAttribute) as? String == "AXMenu" { menus.append(item) }
        pending += attribute(item,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    for menu in menus { _ = AXUIElementPerformAction(menu,kAXCancelAction as CFString) }
}

func activatePowerPointWindow(_ ax:AXUIElement,title:String) -> Bool {
    func trace(_ text:String) { if ProcessInfo.processInfo.environment["CFM_OLE_TRACE"] == "1" { print("window menu: "+text) } }
    guard let raw = attribute(ax,kAXMenuBarAttribute) else { return false }
    let bar = unsafeBitCast(raw,to:AXUIElement.self)
    guard let menu = (attribute(bar,kAXChildrenAttribute) as? [AXUIElement] ?? []).first(where: {
        attribute($0,kAXIdentifierAttribute) as? String == "WindowMenu_MenuItem"
    }), AXUIElementPerformAction(menu,kAXPressAction as CFString) == .success else { trace("missing menu"); return false }
    RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    var pending = attribute(menu,kAXChildrenAttribute) as? [AXUIElement] ?? [], matches = [AXUIElement](), visited = 0
    while let item = pending.popLast(), visited < 1000 {
        visited += 1
        if attribute(item,kAXRoleAttribute) as? String == "AXMenuItem",
           attribute(item,kAXTitleAttribute) as? String == title,
           attribute(item,kAXIdentifierAttribute) as? String == "makeKeyAndOrderFront:" { matches.append(item) }
        pending += attribute(item,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    guard matches.count == 1 else { trace("matches=\(matches.count) title=\(title)"); cancelOfficeMenus(ax); return false }
    trace("select \(title)")
    let selected = AXUIElementPerformAction(matches[0],kAXPressAction as CFString) == .success
    cancelOfficeMenus(ax)
    RunLoop.main.run(until:Date().addingTimeInterval(0.05))
    return selected
}

if CommandLine.arguments.count == 4 && ["--open-document","--open-document-background"].contains(CommandLine.arguments[1]) {
    let identifier = CommandLine.arguments[2]
    let document = URL(fileURLWithPath: CommandLine.arguments[3])
    let applicationURL: URL?
    if identifier.hasPrefix("/") {
        let url = URL(fileURLWithPath: identifier)
        applicationURL = ChemDrawApplication.inspect(url) == nil ? nil : url
    } else if let host = OfficeHost(bundle: identifier) {
        applicationURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: host.bundle)
    } else {
        applicationURL = nil
    }
    guard FileManager.default.fileExists(atPath: document.path),
          let application = applicationURL else {
        fputs(L("native.000"), stderr)
        exit(2)
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = CommandLine.arguments[1] == "--open-document"
    configuration.addsToRecentItems = false
    var completed = false
    var failure: Error?
    NSWorkspace.shared.open([document], withApplicationAt: application, configuration: configuration) { _, error in
        failure = error
        completed = true
    }
    let deadline = Date().addingTimeInterval(40)
    while !completed && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    guard completed, failure == nil else {
        fputs("\(failure?.localizedDescription ?? L("native.launchTimeout"))\n", stderr)
        exit(2)
    }
    if let openedApp = runningApplication(identifier),
       openedApp.bundleIdentifier == ChemDrawApplication.inDrawBundle {
        let ax = AXUIElementCreateApplication(openedApp.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.1)
        _ = AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
    print("opened")
    exit(0)
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--indraw-save" {
    guard let app = runningApplication(CommandLine.arguments[2]) else { exit(2) }
    app.activate(options: [.activateIgnoringOtherApps])
    let deadline = Date().addingTimeInterval(2)
    while NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    let src = CGEventSource(stateID: .hidSystemState)
    guard let down = CGEvent(keyboardEventSource: src, virtualKey: 1, keyDown: true),
          let up = CGEvent(keyboardEventSource: src, virtualKey: 1, keyDown: false) else { exit(2) }
    down.flags = .maskCommand; up.flags = .maskCommand
    down.setIntegerValueField(.eventSourceUserData, value: nativeOLEReplaySignature)
    up.setIntegerValueField(.eventSourceUserData, value: nativeOLEReplaySignature)
    down.post(tap: .cghidEventTap)
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    up.post(tap: .cghidEventTap)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    print("saved")
    exit(0)
}
if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--indraw-close" {
    guard let app = runningApplication(CommandLine.arguments[2]) else { print("closed"); exit(0) }
    let gesture = CommandLine.arguments[3]
    if gesture == "command-q" {
        app.terminate()
        print("closed")
        exit(0)
    }
    if gesture == "red-button" {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        let focused = attribute(ax, kAXFocusedWindowAttribute).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? unsafeBitCast($0, to: AXUIElement.self) : nil }
        let mainWin = attribute(ax, kAXMainWindowAttribute).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? unsafeBitCast($0, to: AXUIElement.self) : nil }
        let firstWin = (attribute(ax, kAXWindowsAttribute) as? [AXUIElement])?.first
        if let win = focused ?? mainWin ?? firstWin,
           let raw = attribute(win, kAXCloseButtonAttribute),
           CFGetTypeID(raw) == AXUIElementGetTypeID() {
            let btn = unsafeBitCast(raw, to: AXUIElement.self)
            _ = AXUIElementPerformAction(btn, kAXPressAction as CFString)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            print("closed")
            exit(0)
        }
    }
    if gesture == "command-w" {
        app.activate(options: [.activateIgnoringOtherApps])
        let deadline = Date().addingTimeInterval(2)
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        let src = CGEventSource(stateID: .hidSystemState)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: 13, keyDown: true),
           let up = CGEvent(keyboardEventSource: src, virtualKey: 13, keyDown: false) {
            down.flags = .maskCommand; up.flags = .maskCommand
            down.setIntegerValueField(.eventSourceUserData, value: nativeOLEReplaySignature)
            up.setIntegerValueField(.eventSourceUserData, value: nativeOLEReplaySignature)
            down.post(tap: .cghidEventTap)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            up.post(tap: .cghidEventTap)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    print("closed")
    exit(0)
}
if CommandLine.arguments.count == 4 && ["--activate-office", "--activate-window"].contains(CommandLine.arguments[1]) {
    guard let app = runningApplication(CommandLine.arguments[2]) else { exit(2) }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    if app.bundleIdentifier == "com.microsoft.Powerpoint" { cancelOfficeMenus(ax) }
    guard let windows = attribute(ax, kAXWindowsAttribute) as? [AXUIElement] else { exit(2) }
    let expected = CommandLine.arguments[3]
    var matches = windows.filter { (attribute($0, kAXTitleAttribute) as? String) == expected }
    if matches.isEmpty, app.bundleIdentifier == "com.microsoft.Powerpoint",
       ["pptx","pptm","ppt","ppsx","ppsm","pps","potx","potm","pot"].contains((expected as NSString).pathExtension.lowercased()) {
        let displayTitle = (expected as NSString).deletingPathExtension
        matches = windows.filter { attribute($0,kAXTitleAttribute) as? String == displayTitle }
    }
    guard matches.count == 1 else { exit(2) }
    let displayTitle = attribute(matches[0],kAXTitleAttribute) as? String ?? expected
    app.activate(options: [.activateIgnoringOtherApps])
    RunLoop.main.run(until:Date().addingTimeInterval(0.1))
    if app.bundleIdentifier == "com.microsoft.Powerpoint" { _ = activatePowerPointWindow(ax,title:displayTitle) }
    AXUIElementSetAttributeValue(matches[0], kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    AXUIElementSetAttributeValue(matches[0], kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementSetAttributeValue(matches[0], kAXFocusedAttribute as CFString, kCFBooleanTrue)
    guard AXUIElementPerformAction(matches[0], kAXRaiseAction as CFString) == .success else { exit(2) }
    let deadline = Date().addingTimeInterval(3)
    while Date() < deadline {
        let focused = attribute(ax,kAXFocusedWindowAttribute).map { unsafeBitCast($0,to:AXUIElement.self) }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
           (focused.flatMap({ attribute($0,kAXTitleAttribute) as? String }) == displayTitle || attribute(matches[0],kAXMainAttribute) as? Bool == true) { break }
        RunLoop.main.run(until:Date().addingTimeInterval(0.02))
    }
    print("activated")
    exit(0)
}
if CommandLine.arguments.count == 5 && CommandLine.arguments[1] == "--reveal-chemdraw" {
    func failedReveal() -> Never { fputs(L("native.revealDrawing")+"\n",stderr); exit(2) }
    func rectangle(_ value:Any?) -> CGRect? {
        guard let values = value as? [Double], values.count == 4,
              values.allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }), values[2] > 0, values[3] > 0 else { return nil }
        return CGRect(x:values[0],y:values[1],width:values[2],height:values[3])
    }
    let source = URL(fileURLWithPath:CommandLine.arguments[3]).resolvingSymlinksInPath()
    guard source.lastPathComponent.hasPrefix("CFM-") || source.lastPathComponent.hasPrefix("ChemOLE-"),
          let app = runningApplication(CommandLine.arguments[2]),
          let metadata = try? JSONSerialization.jsonObject(with:Data(CommandLine.arguments[4].utf8)) as? [String:Any],
          let page = rectangle(metadata["page"]), let drawing = rectangle(metadata["drawing"]), page.contains(drawing),
          let magnification = metadata["magnification"] as? Double, (1...999).contains(magnification),
          let windows = attribute(AXUIElementCreateApplication(app.processIdentifier),kAXWindowsAttribute) as? [AXUIElement] else { failedReveal() }
    let matches = windows.filter { window in
        guard attribute(window,kAXTitleAttribute) as? String == source.lastPathComponent else { return false }
        if let value = attribute(window,kAXDocumentAttribute) as? String, let url = URL(string:value), url.isFileURL {
            return url.resolvingSymlinksInPath().path == source.path
        }
        return true
    }
    guard matches.count == 1 else { failedReveal() }
    var pending = [matches[0]], areas = [AXUIElement](), visited = 0
    while !pending.isEmpty && visited < 200 {
        let item = pending.removeFirst(); visited += 1
        if attribute(item,kAXRoleAttribute) as? String == kAXScrollAreaRole { areas.append(item); continue }
        pending += attribute(item,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    guard areas.count == 1, let frame = elementFrame(areas[0]) else { failedReveal() }
    let scale = magnification/100
    let viewport = CGSize(width:frame.width/scale,height:frame.height/scale)
    let bars = (attribute(areas[0],kAXChildrenAttribute) as? [AXUIElement] ?? []).filter { attribute($0,kAXRoleAttribute) as? String == kAXScrollBarRole }
    for (vertical,minimum,length,start,extent,visible) in [
        (false,page.minX,page.width,drawing.minX,drawing.width,viewport.width),
        (true,page.minY,page.height,drawing.minY,drawing.height,viewport.height)
    ] {
        let scrollable = max(0,length-visible)
        if scrollable == 0 { continue }
        let orientation = vertical ? kAXVerticalOrientationValue:kAXHorizontalOrientationValue
        guard let bar = bars.first(where:{ attribute($0,kAXOrientationAttribute) as? String == orientation }) else { failedReveal() }
        let low = (attribute(bar,kAXMinValueAttribute) as? NSNumber)?.doubleValue ?? 0
        let high = (attribute(bar,kAXMaxValueAttribute) as? NSNumber)?.doubleValue ?? 1
        let current = (attribute(bar,kAXValueAttribute) as? NSNumber)?.doubleValue ?? low
        guard high > low else { failedReveal() }
        let origin = minimum + min(1,max(0,(current-low)/(high-low)))*scrollable
        if start >= origin && start+extent <= origin+visible { continue }
        // Large drawings start at their leading edge; small drawings are
        // centered where the paper bounds allow it. Only the view is scrolled.
        let desired = extent <= visible ? start+(extent-visible)/2:start-12
        let fraction = min(1,max(0,(desired-minimum)/scrollable))
        let target = low+fraction*(high-low)
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(bar,kAXValueAttribute as CFString,&settable) == .success, settable.boolValue,
              AXUIElementSetAttributeValue(bar,kAXValueAttribute as CFString,NSNumber(value:target)) == .success,
              let actual = (attribute(bar,kAXValueAttribute) as? NSNumber)?.doubleValue,
              abs(actual-target) <= max(0.01,(high-low)*0.01) else { failedReveal() }
    }
    print("revealed"); exit(0)
}
if CommandLine.arguments.count == 2 && CommandLine.arguments[1] == "--focused" {
    let app = NSWorkspace.shared.frontmostApplication
    let ax = app.map { AXUIElementCreateApplication($0.processIdentifier) }
    let window = (ax.flatMap { attribute($0, kAXFocusedWindowAttribute) } as! AXUIElement?) ?? (ax.flatMap { attribute($0,kAXMainWindowAttribute) } as! AXUIElement?)
    emit(["bundle": app?.bundleIdentifier ?? "none", "title": window.flatMap { attribute($0, kAXTitleAttribute) as? String } ?? "none"])
    exit(0)
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--capture" {
    guard let item = chemicalClipboard() else { print("none"); exit(1) }
    do { try captureChemicalClipboard(URL(fileURLWithPath: CommandLine.arguments[2]), item); print(item.0); exit(0) }
    catch { fputs("\(error)\n", stderr); exit(2) }
}
if CommandLine.arguments.count == 5 && CommandLine.arguments[1] == "--diagnose-paste-menu",
   let app = runningApplication(CommandLine.arguments[2]),
   let x = Double(CommandLine.arguments[3]), let y = Double(CommandLine.arguments[4]) {
    let targets = inspectPasteMenus(app.processIdentifier)
    for target in targets { print(L("native.pasteRectangle",target.frame)) }
    print(targets.contains { $0.frame.contains(CGPoint(x:x,y:y)) } ? "paste" : "other")
    exit(0)
}
guard CommandLine.arguments.count == 2 else { exit(64) }
let statePath = CommandLine.arguments[1]
var tap: CFMachPort?
var tapSource: CFRunLoopSource?
let monitorLoop = NativeMonitorLoop()
var tapTornDown = false
var accessibilityRevoked = false
var accessibilitySettleUntil = Date.distantPast
var accessibilityCheckWorkItem: DispatchWorkItem?
let trustProbeQueue = DispatchQueue(label: "com.chemole_addin.mac.monitor.trust-probe")
var trustProbeInFlight = false

@Sendable func teardownTap() {
    guard !tapTornDown else { return }
    tapTornDown = true
    interceptedClick.reset()
    if let activeTap = tap { CGEvent.tapEnable(tap: activeTap, enable: false) }
    if let activeSource = tapSource {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), activeSource, .commonModes)
        tapSource = nil
    }
    if let activeTap = tap {
        CFMachPortInvalidate(activeTap)
        tap = nil
    }
}

@Sendable func revokeAccessibilityAndExit() {
    guard !accessibilityRevoked else { return }
    accessibilityRevoked = true
    teardownTap()
    emit(["event": "accessibilityRevoked", "message": L("native.005")])
    monitorLoop.stop()
}

let monitorExecutablePath = CommandLine.arguments[0]
func probeTrustAsync(requireSystemSettingsFrontmost: Bool) {
    guard !accessibilityRevoked, !tapTornDown, !trustProbeInFlight,
          Date() >= accessibilitySettleUntil else { return }
    if requireSystemSettingsFrontmost,
       NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.systempreferences" {
        return
    }
    trustProbeInFlight = true
    trustProbeQueue.async {
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: monitorExecutablePath)
        probe.arguments = ["--check-trusted"]
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        var trusted = true
        do {
            try probe.run()
            probe.waitUntilExit()
            trusted = probe.terminationStatus == 0
        } catch {
            trusted = true
        }
        DispatchQueue.main.async {
            trustProbeInFlight = false
            if !trusted { revokeAccessibilityAndExit() }
        }
    }
}
var interceptedClick = InterceptedMouseClick<() -> Void>()
var inDrawTouchedSessionID: String?
var inDrawAXEnabledPID: pid_t = 0

func ensureInDrawAccessibility(_ pid: pid_t) {
    guard pid > 0, inDrawAXEnabledPID != pid else { return }
    inDrawAXEnabledPID = pid
    DispatchQueue.global(qos: .userInteractive).async {
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.1)
        _ = AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
}

func inDrawTabBarContains(_ window: AXUIElement, _ point: CGPoint) -> Bool {
    guard let winFrame = elementFrame(window), winFrame.width > 0, winFrame.height > 0 else { return false }
    return point.x >= winFrame.minX && point.x <= winFrame.maxX
        && point.y >= winFrame.minY && point.y <= winFrame.minY + 48
}

private func axDOMClasses(_ element: AXUIElement) -> [String] {
    (attribute(element, "AXDOMClassList") as? [String]) ?? []
}

private func axElementMatchesTabTitle(_ tab: AXUIElement, expectedTitle: String, expectedPath: String) -> Bool {
    let cleanExpected = expectedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanPath = expectedPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleanExpected.isEmpty || !cleanPath.isEmpty else { return false }
    let expectedStem = (cleanExpected as NSString).deletingPathExtension
    func matches(_ raw: String?) -> Bool {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return false }
        while text.hasPrefix("*") || text.hasPrefix("•") {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return false }
        // InDraw macOS winform.js splits filenames with lastIndexOf('\\'), so tab titles on macOS
        // contain the full POSIX path ("/Users/.../CFM-<uuid>.int") rather than just the basename.
        if !cleanPath.isEmpty && text == cleanPath { return true }
        if !cleanExpected.isEmpty && (text == cleanExpected || text.hasSuffix("/" + cleanExpected)) { return true }
        if !expectedStem.isEmpty && (text == expectedStem || text.hasSuffix("/" + expectedStem) || text.contains(expectedStem)) {
            return true
        }
        return false
    }
    for attrName in [kAXHelpAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
        if matches(attribute(tab, attrName) as? String) { return true }
    }
    var pending = (attribute(tab, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    var visited = 0
    while !pending.isEmpty && visited < 20 {
        let child = pending.removeFirst(); visited += 1
        for attrName in [kAXValueAttribute, kAXTitleAttribute, kAXHelpAttribute, kAXDescriptionAttribute] {
            if matches(attribute(child, attrName) as? String) { return true }
        }
        if let grand = attribute(child, kAXChildrenAttribute) as? [AXUIElement] {
            pending.append(contentsOf: grand)
        }
    }
    return false
}

private func inDrawTabCloseZoneContains(_ tab: AXUIElement, _ point: CGPoint) -> Bool {
    guard let tabFrame = elementFrame(tab), tabFrame.width >= 56, tabFrame.height > 0 else { return false }
    // InDraw's .tab has padding: 0 8px and .close-btn is 24x24px on the right edge.
    return point.x >= tabFrame.maxX - 34 && point.x <= tabFrame.maxX - 4
        && point.y >= tabFrame.minY && point.y <= tabFrame.maxY
}

private func findInDrawActiveTabInTopStrip(_ window: AXUIElement, winFrame: CGRect, expectedTitle: String, expectedPath: String) -> AXUIElement? {
    var queue = [window]
    var visited = 0
    while !queue.isEmpty && visited < 160 {
        let el = queue.removeFirst(); visited += 1
        AXUIElementSetMessagingTimeout(el, 0.02)
        if let f = elementFrame(el), f.height > 0, f.minY > winFrame.minY + 52 { continue }
        let classes = axDOMClasses(el)
        if classes.contains("tab") && !classes.contains("home") && classes.contains("active"),
           axElementMatchesTabTitle(el, expectedTitle: expectedTitle, expectedPath: expectedPath) {
            return el
        }
        if let children = attribute(el, kAXChildrenAttribute) as? [AXUIElement] {
            queue.append(contentsOf: children)
        }
    }
    return nil
}

func inDrawTabCloseContains(_ window: AXUIElement, pid: pid_t, _ point: CGPoint, expectedTitle: String, expectedPath: String) -> Bool {
    guard let winFrame = elementFrame(window), winFrame.width > 0, winFrame.height > 0,
          point.x >= winFrame.minX, point.x <= winFrame.maxX,
          point.y >= winFrame.minY, point.y <= winFrame.minY + 48 else { return false }
    let t0 = Date()
    let axApp = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(axApp, 0.06)
    if inDrawAXEnabledPID != pid {
        inDrawAXEnabledPID = pid
        _ = AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
    var hit: AXUIElement?
    let hitStatus = AXUIElementCopyElementAtPosition(axApp, Float(point.x), Float(point.y), &hit)
    var hitRole = ""
    var hitClasses = [String]()
    var matched = false
    var sawCloseBtn = false
    var matchedVia = "none"

    if hitStatus == .success, let hitElement = hit {
        hitRole = attribute(hitElement, kAXRoleAttribute) as? String ?? ""
        hitClasses = axDOMClasses(hitElement)
        var current: AXUIElement? = hitElement
        for _ in 0..<10 {
            guard let el = current else { break }
            AXUIElementSetMessagingTimeout(el, 0.03)
            let classes = axDOMClasses(el)
            if classes.contains("close-btn") || classes.contains("close-icon") {
                sawCloseBtn = true
            }
            if classes.contains("tab") {
                if classes.contains("home") {
                    matched = false; matchedVia = "home-tab"
                } else if classes.contains("active"), axElementMatchesTabTitle(el, expectedTitle: expectedTitle, expectedPath: expectedPath) {
                    matched = sawCloseBtn || inDrawTabCloseZoneContains(el, point)
                    matchedVia = sawCloseBtn ? "hit-close-btn" : (matched ? "hit-tab-zone" : "hit-tab-body")
                } else {
                    matchedVia = "other-tab"
                }
                break
            }
            if classes.isEmpty,
               (attribute(el, kAXRoleAttribute) as? String) == kAXGroupRole as String,
               let f = elementFrame(el), f.height >= 22, f.height <= 40, f.width >= 56,
               axElementMatchesTabTitle(el, expectedTitle: expectedTitle, expectedPath: expectedPath) {
                matched = inDrawTabCloseZoneContains(el, point)
                matchedVia = matched ? "group-zone" : "group-body"
                break
            }
            if let parentRaw = attribute(el, kAXParentAttribute),
               CFGetTypeID(parentRaw) == AXUIElementGetTypeID() {
                current = unsafeBitCast(parentRaw, to: AXUIElement.self)
            } else {
                break
            }
        }
    }

    if matchedVia == "none", let activeTab = findInDrawActiveTabInTopStrip(window, winFrame: winFrame, expectedTitle: expectedTitle, expectedPath: expectedPath) {
        matched = inDrawTabCloseZoneContains(activeTab, point)
        matchedVia = matched ? "strip-scan-zone" : "strip-scan-miss"
    }

    if ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" {
        let ms = Int((Date().timeIntervalSince(t0) * 1000).rounded())
        emit(["event": "indraw_tab_bar_click", "matched": matched, "via": matchedVia,
              "hitStatus": Int(hitStatus.rawValue), "hitRole": hitRole, "hitClasses": hitClasses,
              "sawCloseBtn": sawCloseBtn, "relX": Int((point.x - winFrame.minX).rounded()),
              "relY": Int((point.y - winFrame.minY).rounded()), "ms": ms])
    }
    return matched
}

func emit(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject:object) else { return }
    emitLock.lock(); defer { emitLock.unlock() }
    FileHandle.standardOutput.write(data + Data([10]))
}

// NativeBridge replaces the state atomically. Avoid decoding a potentially
// large embedded drawing for every keystroke in every foreground application.
private var cachedState: (inode:UInt64, modified:timespec, value:[String:Any])?
func state() -> [String: Any] {
    var info = stat()
    guard stat(statePath,&info) == 0 else { cachedState = nil; return [:] }
    if let cachedState, cachedState.inode == info.st_ino,
       cachedState.modified.tv_sec == info.st_mtimespec.tv_sec,
       cachedState.modified.tv_nsec == info.st_mtimespec.tv_nsec { return cachedState.value }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
          let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    cachedState = (info.st_ino,info.st_mtimespec,value)
    return value
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}

func managedWindow(_ app: NSRunningApplication, _ expected: String, isInDraw: Bool = false) -> AXUIElement? {
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    let raw = attribute(ax, kAXFocusedWindowAttribute) ?? attribute(ax, kAXMainWindowAttribute)
    guard let windowValue = raw,
          CFGetTypeID(windowValue) == AXUIElementGetTypeID() else { return nil }
    let window = unsafeBitCast(windowValue, to: AXUIElement.self)
    if isInDraw { return window }
    guard let title = attribute(window, kAXTitleAttribute) as? String,
          title == expected else { return nil }
    return window
}

func matchesSessionApplication(_ app: NSRunningApplication, _ current: [String: Any]) -> Bool {
    guard app.bundleIdentifier == current["chemBundle"] as? String else { return false }
    if let application = current["chemApplication"] as? [String: Any], let path = application["path"] as? String {
        return app.bundleURL?.resolvingSymlinksInPath().path == path
    }
    return true // Sessions retained by the previous release contain only a bundle ID.
}

func closeButtonContains(_ window: AXUIElement, _ point: CGPoint) -> Bool {
    guard let raw = attribute(window, kAXCloseButtonAttribute),
          CFGetTypeID(raw) == AXUIElementGetTypeID() else { return false }
    let button = unsafeBitCast(raw, to: AXUIElement.self)
    guard let positionValue = attribute(button, kAXPositionAttribute),
          let sizeValue = attribute(button, kAXSizeAttribute) else { return false }
    var origin = CGPoint.zero
    var size = CGSize.zero
    let position = unsafeBitCast(positionValue, to: AXValue.self)
    let dimensions = unsafeBitCast(sizeValue, to: AXValue.self)
    guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(dimensions, .cgSize, &size) else { return false }
    if ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" {
        emit(["event": "close_hit_test", "point": [point.x, point.y],
              "button": [origin.x, origin.y, size.width, size.height]])
    }
    return CGRect(origin: origin, size: size).contains(point)
}

func serviceCloseWindow(_ point: CGPoint, _ expected: String, isInDraw: Bool = false) -> AXUIElement? {
    let current = state()
    if let front = NSWorkspace.shared.frontmostApplication,
       matchesSessionApplication(front, current),
       let window = managedWindow(front, expected, isInDraw: isInDraw), closeButtonContains(window, point) { return window }
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
          let hit else { return nil }
    let role = attribute(hit, kAXRoleAttribute) as? String ?? ""
    let subrole = attribute(hit, kAXSubroleAttribute) as? String ?? ""
    var title = ""
    var window: AXUIElement?
    if let value = attribute(hit, kAXWindowAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() {
        window = unsafeBitCast(value, to: AXUIElement.self)
        title = attribute(window!, kAXTitleAttribute) as? String ?? ""
    }
    if ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" {
        emit(["event": "service_close_hit", "role": role, "subrole": subrole, "windowTitle": title])
    }
    guard subrole == kAXCloseButtonSubrole as String else { return nil }
    if isInDraw, let window {
        var owner: pid_t = 0
        if AXUIElementGetPid(window, &owner) == .success,
           let running = NSRunningApplication(processIdentifier: owner),
           matchesSessionApplication(running, current) { return window }
        return nil
    }
    guard title == expected else { return nil }
    return window
}

private func scriptLiteral(_ value:String) -> String {
    "\""+value.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"").replacingOccurrences(of:"\r",with:"\\r").replacingOccurrences(of:"\n",with:"\\n")+"\""
}
private var compiledSelectionScripts = [String: NSAppleScript]()
private func cachedSelectionScript(key: String, source: String) -> NSAppleScript? {
    if let existing = compiledSelectionScripts[key] { return existing }
    guard let script = NSAppleScript(source: source) else { return nil }
    var compileError: NSDictionary?
    if script.compileAndReturnError(&compileError) {
        compiledSelectionScripts[key] = script
    }
    return script
}
func selectedOfficeFigure(_ host: String) -> (tag:String,reference:String?)? {
    let excelName = host == "excel" ? selectedExcelDrawingName() : nil
    let source: String
    if host == "word" {
        source = """
        tell application id "com.microsoft.Word"
            if (count inline shapes of selection) is not 1 then return ""
            set pic to inline shape 1 of selection
            set tagText to alternative text of pic
            if tagText is missing value then set tagText to ""
            if inline shape type of pic is inline shape embedded oleobject then
                set uniqueMarker to false
                set markerLength to (length of "ChemOffice Drawing:") + 36
                if tagText starts with "ChemOffice Drawing:" and (length of tagText) >= markerLength then
                    -- Compare the drawing UUID, even when revision suffixes differ.
                    set markerPrefix to text 1 thru markerLength of tagText
                    set markerCount to 0
                    repeat with otherTag in (get alternative text of every inline shape of active document)
                        if otherTag is markerPrefix or otherTag starts with markerPrefix & ":" then set markerCount to markerCount + 1
                    end repeat
                    set uniqueMarker to markerCount is 1
                end if
                if not uniqueMarker then set tagText to "ChemOffice OLE Selection:" & (start of content of text object of pic as string)
            else if inline shape type of pic is inline shape picture then
                if tagText does not start with "ChemOffice Drawing:" and tagText does not start with "CFM1:" and tagText does not start with "CFM2:" then
                    set tagText to "ChemOffice PDF Selection:" & (start of content of text object of pic as string)
                end if
            end if
            set referenceText to name of active document
            try
                set referenceText to POSIX path of ((full name of active document) as alias)
            end try
            return {tagText, referenceText}
        end tell
        """
    } else if host == "excel" {
        let selected = excelName.map { "set selectedName to "+scriptLiteral($0) } ?? "set selectedName to name of (get selection)"
        source = """
        tell application id "com.microsoft.Excel"
            try
                \(selected)
                set pic to shape selectedName of active sheet
                set tagText to selectedName
                if shape type of pic is shape type embedded OLE control and tagText does not start with "ChemOffice Drawing:" then
                    set tagText to "ChemOffice OLE Selection:" & (name of active sheet) & ":" & selectedName
                end if
                set referenceText to full name of active workbook
                if referenceText does not start with "/" then set referenceText to name of active workbook
                return {tagText, referenceText}
            on error
                return ""
            end try
        end tell
        """
    } else {
        source = """
        tell application id "com.microsoft.Powerpoint"
            try
                set viewType to pane view type of active pane of active window
                if viewType is thumbnail view or viewType is outline view or viewType is slide sorter view or viewType is page view or viewType is print preview then return ""
                set selectedShapes to shape range of selection of active window
                if (count shapes of selectedShapes) is not 1 then return ""
                set pic to shape 1 of selectedShapes
                set tagText to name of pic
                set isGroup to shape type of pic is shape type group
                set p to active presentation
                if isGroup or shape type of pic is shape type embedded OLE control then
                    -- Preserve the clicked instance. Scanning every slide here can
                    -- time out the event tap, and a later paste can change uniqueness.
                    set locationTag to "ChemOffice OLE Selection:" & (slide ID of slide of view of active window as string) & ":at:" & (z order position of pic as string) & ":"
                    if isGroup then set locationTag to locationTag & "group:"
                    set tagText to locationTag & tagText
                else if shape type of pic is shape type picture then
                    if tagText does not start with "ChemOffice Drawing:" and tagText does not start with "CFM1_" then
                        set tagText to "ChemOffice PDF Selection:" & (slide ID of slide of view of active window as string) & ":at:" & (z order position of pic as string) & ":" & tagText
                    end if
                end if
                return {tagText, full name of p}
            on error
                return ""
            end try
        end tell
        """
    }
    var error: NSDictionary?
    let script: NSAppleScript?
    if host == "excel" && excelName != nil {
        script = NSAppleScript(source: source)
    } else {
        script = cachedSelectionScript(key: host, source: source)
    }
    guard let script else { return nil }
    let result = script.executeAndReturnError(&error)
    let reference = result.atIndex(2)?.stringValue
    guard let value = result.atIndex(1)?.stringValue,
          (value.hasPrefix("ChemOffice Drawing:") ||
           value.hasPrefix("ChemOffice OLE Selection:") ||
           value.hasPrefix("ChemOffice PDF Selection:") ||
           (host == "word" ? (value.hasPrefix("CFM1:") || value.hasPrefix("CFM2:")) : value.hasPrefix("CFM1_"))) else { return nil }
    return (value,reference)
}

struct PasteMenuTarget {
    let frame: CGRect
    let menu: AXUIElement
}
let pasteMenuQueue = DispatchQueue(label:"ChemDraw Add-in for Mac menu inspection")
let pasteMenuLock = NSLock()
var pasteMenuTargets = [PasteMenuTarget]()
var pasteMenuPID: pid_t = 0
var pasteMenuGeneration = 0
var pasteMenuChecked = Date.distantPast
var pasteMenuObserver: AXObserver?
func invalidatePasteMenu() {
    pasteMenuLock.lock(); defer { pasteMenuLock.unlock() }
    pasteMenuGeneration += 1; pasteMenuTargets = []
}
func observeMenuClose(_ pid:pid_t,_ menu:AXUIElement) {
    var observer: AXObserver?
    guard AXObserverCreate(pid,{ _,_,_,_ in invalidatePasteMenu() },&observer) == .success, let observer,
          AXObserverAddNotification(observer,menu,kAXMenuClosedNotification as CFString,nil) == .success else { return }
    pasteMenuLock.lock(); defer { pasteMenuLock.unlock() }
    if let old = pasteMenuObserver { CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(old),.commonModes) }
    pasteMenuObserver = observer
    CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
}

func elementFrame(_ element:AXUIElement) -> CGRect? {
    guard let position = attribute(element,kAXPositionAttribute), let size = attribute(element,kAXSizeAttribute),
          CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var origin = CGPoint.zero, dimensions = CGSize.zero
    guard AXValueGetValue(unsafeBitCast(position,to:AXValue.self),.cgPoint,&origin),
          AXValueGetValue(unsafeBitCast(size,to:AXValue.self),.cgSize,&dimensions), dimensions.width > 0, dimensions.height > 0 else { return nil }
    return CGRect(origin:origin,size:dimensions)
}
func inspectPasteMenus(_ pid:pid_t) -> [PasteMenuTarget] {
    let app = AXUIElementCreateApplication(pid)
    var roots = attribute(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
    if let focused = attribute(app,kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() {
        roots.insert(unsafeBitCast(focused,to:AXUIElement.self),at:0)
    }
    var pending = roots.map { ($0,0) }, index = 0, menuCount = 0
    while index < pending.count && index < 450 {
        let (element,depth) = pending[index]; index += 1
        let role = attribute(element,kAXRoleAttribute) as? String ?? ""
        if role == kAXMenuRole as String {
            menuCount += 1
            let items = attribute(element,kAXChildrenAttribute) as? [AXUIElement] ?? []
            let targets = items.compactMap { item -> PasteMenuTarget? in
                guard attribute(item,kAXEnabledAttribute) as? Bool != false,
                      isOfficePasteMenuItem(role:attribute(item,kAXRoleAttribute) as? String ?? "",
                        title:attribute(item,kAXTitleAttribute) as? String ?? "",
                        command:attribute(item,kAXMenuItemCmdCharAttribute) as? String,
                        modifiers:(attribute(item,kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue),
                      let frame = elementFrame(item) else { return nil }
                return PasteMenuTarget(frame:frame,menu:element)
            }
            if !targets.isEmpty { return targets }
            continue
        }
        // Bound the background walk; document text is not a menu container.
        if depth >= 12 || role == "AXTextArea" || role == "AXStaticText" { continue }
        for child in attribute(element,kAXChildrenAttribute) as? [AXUIElement] ?? [] { pending.append((child,depth+1)) }
    }
    if ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" { emit(["event":"paste_menu_scan","windows":roots.count,"elements":index,"menus":menuCount]) }
    return []
}
func inspectPasteMenuSoon(_ pid:pid_t) {
    pasteMenuLock.lock(); pasteMenuGeneration += 1; let generation = pasteMenuGeneration
    pasteMenuTargets = []; pasteMenuPID = pid; pasteMenuChecked = Date(); pasteMenuLock.unlock()
    pasteMenuQueue.asyncAfter(deadline:.now()+0.06) {
        let targets = inspectPasteMenus(pid)
        if let target = targets.first { observeMenuClose(pid,target.menu) }
        pasteMenuLock.lock(); defer { pasteMenuLock.unlock() }
        guard pasteMenuGeneration == generation else { return }
        pasteMenuTargets = targets; pasteMenuChecked = Date()
    }
}
func directPasteMenu(at point:CGPoint,pid:pid_t) -> PasteMenuTarget? {
    pasteMenuLock.lock(); let recent = pasteMenuPID == pid && Date().timeIntervalSince(pasteMenuChecked) < 10; pasteMenuLock.unlock()
    guard recent else { return nil }
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success else { return nil }
    for _ in 0..<2 {
        guard let item = hit else { return nil }
        var owner: pid_t = 0
        guard AXUIElementGetPid(item,&owner) == .success, owner == pid else { return nil }
        AXUIElementSetMessagingTimeout(item,0.04)
        let keys = [kAXRoleAttribute,kAXTitleAttribute,kAXMenuItemCmdCharAttribute,kAXMenuItemCmdModifiersAttribute,kAXEnabledAttribute,kAXParentAttribute,kAXPositionAttribute,kAXSizeAttribute]
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(item,keys as CFArray,[],&raw) == .success,
              let values = raw as? [Any], values.count == keys.count else { return nil }
        let parent = values[5] as CFTypeRef
        guard CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
        if values[0] as? String == kAXMenuItemRole as String {
            guard isOfficePasteMenuItem(role:kAXMenuItemRole as String,title:values[1] as? String ?? "",
                command:values[2] as? String,modifiers:(values[3] as? NSNumber)?.intValue), values[4] as? Bool != false,
                CFGetTypeID(values[6] as CFTypeRef) == AXValueGetTypeID(), CFGetTypeID(values[7] as CFTypeRef) == AXValueGetTypeID() else { return nil }
            var origin = CGPoint.zero, size = CGSize.zero
            guard AXValueGetValue(unsafeBitCast(values[6] as CFTypeRef,to:AXValue.self),.cgPoint,&origin),
                  AXValueGetValue(unsafeBitCast(values[7] as CFTypeRef,to:AXValue.self),.cgSize,&size) else { return nil }
            return PasteMenuTarget(frame:CGRect(origin:origin,size:size),menu:unsafeBitCast(parent,to:AXUIElement.self))
        }
        hit = unsafeBitCast(parent,to:AXUIElement.self)
    }
    return nil
}
func cachedPasteMenu(at point:CGPoint,pid:pid_t) -> PasteMenuTarget? {
    pasteMenuLock.lock(); defer { pasteMenuLock.unlock() }
    guard pasteMenuPID == pid, Date().timeIntervalSince(pasteMenuChecked) < 10 else { return nil }
    let target = pasteMenuTargets.first { $0.frame.contains(point) }
    if target != nil { pasteMenuTargets = [] }
    return target
}

func capturePaste(_ item:(String,Data,Int),host:String,menuPID:pid_t? = nil,menu:AXUIElement? = nil) {
    let directory = URL(fileURLWithPath:statePath).deletingLastPathComponent().appendingPathComponent("pastes/\(UUID().uuidString)")
    let result:[String:Any]
    do {
        try captureChemicalClipboard(directory,item)
        result = ["event":"paste","host":host,"snapshot":directory.path,"gesture":menuPID == nil ? "command-v" : "menu-paste"]
    } catch { result = ["event":"pasteCaptureFailed","host":host,"message":error.localizedDescription] }
    if let menuPID {
        // Dismiss the native menu before sending Office an insertion Apple event.
        // Suppress its click pair so it cannot also paste an ordinary picture.
        pasteMenuQueue.async {
            let cancelled = menu.map { AXUIElementPerformAction($0,kAXCancelAction as CFString) == .success } ?? false
            if !cancelled { for down in [true,false] { CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:down)?.postToPid(menuPID) } }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.1) { emit(result) }
        }
    } else { emit(result) }
}

// Query the frontmost layer-0 window under `point` directly from WindowServer (~0.2ms)
// without sending any synchronous AXUIElement IPC to the Office app's main thread.
// Sending AX IPC inside a CGEventTap during a title-bar double-click interferes
// with macOS Sequoia's window fill/zoom gesture (causing zoom-then-snap-back).
func frontWindowAtPoint(_ point: CGPoint) -> (pid: pid_t, frame: CGRect)? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return nil
    }
    for info in list {
        guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
              ((info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0) > 0,
              let dict = info[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: dict),
              rect.width > 50, rect.height > 50,
              rect.contains(point),
              let owner = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              owner > 0 else { continue }
        return (pid_t(owner), rect)
    }
    return nil
}

func officeFrontWindowBounds(pid: pid_t, containing point: CGPoint) -> CGRect? {
    guard let front = frontWindowAtPoint(point), front.pid == pid else { return nil }
    return front.frame
}

func isDoubleClickOnOfficeCanvas(at point: CGPoint, pid: pid_t, host: String) -> Bool {
    // Fast zero-IPC path: reject menu bar, non-window hits, macOS title bar / top
    // zoom-fill strip (56pt), and bottom status bar (24pt) without touching AX.
    if let winFrame = officeFrontWindowBounds(pid: pid, containing: point) {
        if point.y < winFrame.minY + 56 || point.y > winFrame.maxY - 24 { return false }
    } else {
        return false
    }

    let axApp = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(axApp, 0.12)

    var hit: AXUIElement?
    let hitStatus = AXUIElementCopyElementAtPosition(axApp, Float(point.x), Float(point.y), &hit)
    if hitStatus == .cannotComplete {
        // Freshly opened Office windows lazily initialize their AX tree on the first
        // hit-test, which can briefly exceed the timeout. Since WindowServer bounds
        // already excluded the title bar and status bar, fall through to Office's own
        // pane/selection check rather than silently dropping the first double-click.
        return true
    }
    guard hitStatus == .success, let hitElement = hit else { return false }

    var current: AXUIElement? = hitElement
    for depth in 0..<14 {
        guard let el = current else { break }
        AXUIElementSetMessagingTimeout(el, 0.03)
        let role = attribute(el, kAXRoleAttribute) as? String ?? ""
        if isOfficeChromeDoubleClickRole(role, depth: depth, host: host) {
            if ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" {
                emit(["event": "double_click_rejected", "host": host, "depth": depth, "role": role, "point": [point.x, point.y]])
            }
            return false
        }
        if let ident = attribute(el, kAXIdentifierAttribute) as? String, !ident.isEmpty, isOfficeChromeIdentifier(ident) {
            if ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" {
                emit(["event": "double_click_rejected", "host": host, "depth": depth, "identifier": ident, "point": [point.x, point.y]])
            }
            return false
        }
        if role == kAXWindowRole as String { break }
        if let parentRaw = attribute(el, kAXParentAttribute),
           CFGetTypeID(parentRaw) == AXUIElementGetTypeID() {
            current = unsafeBitCast(parentRaw, to: AXUIElement.self)
        } else {
            break
        }
    }
    return true
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    if tapTornDown || accessibilityRevoked { return Unmanaged.passUnretained(event) }
    if event.getIntegerValueField(.eventSourceUserData) == nativeOLEReplaySignature { return Unmanaged.passUnretained(event) }
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        interceptedClick.reset()
        if Date() >= accessibilitySettleUntil {
            probeTrustAsync(requireSystemSettingsFrontmost: false)
        }
        if !accessibilityRevoked && !tapTornDown, let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
            emit(["event": "tapResumed"])
        }
        return Unmanaged.passUnretained(event)
    }
    // A missing release, a disabled tap or an app switch must not leave a flag
    // that steals the release of the next ordinary ChemDraw canvas click.
    if type == .leftMouseDown { interceptedClick.reset() }
    if type == .keyDown {
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if key == 53 { interceptedClick.reset() }
        invalidatePasteMenu()
        // Record typing activity inside an active InDraw session (excluding close/quit shortcuts)
        // so closing without any edit skips Cmd+S and leaves no Office Undo entry.
        let activeState = state()
        if activeState["chemBundle"] as? String == ChemDrawApplication.inDrawBundle,
           let sid = activeState["id"] as? String,
           let frontApp = NSWorkspace.shared.frontmostApplication,
           matchesSessionApplication(frontApp, activeState) {
            let isCloseOrQuit = event.flags.contains(.maskCommand) && (key == 13 || key == 12)
            if !isCloseOrQuit { inDrawTouchedSessionID = sid }
        }
        // Only Command-V, Command-W, and Command-Q need a target or session lookup.
        guard (key == 9 || key == 13 || key == 12), event.flags.contains(.maskCommand) else {
            return Unmanaged.passUnretained(event)
        }
    }
    let targetPID = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
    var recipient = targetPID > 0 ? NSRunningApplication(processIdentifier: targetPID) : nil
    // Under cgSessionEventTap (tapPoint=1), eventTargetUnixProcessID is often 0.
    // On double-clicks, resolve the layer-0 window owner directly from WindowServer
    // so a freshly opened/activated Office window never lags behind NSWorkspace's cache.
    if recipient == nil && type == .leftMouseDown && event.getIntegerValueField(.mouseEventClickState) == 2,
       let windowOwner = frontWindowAtPoint(event.location)?.pid {
        recipient = NSRunningApplication(processIdentifier: windowOwner)
    }
    let target = recipient ?? NSWorkspace.shared.frontmostApplication
    if type == .leftMouseUp {
        let release = interceptedClick.release(targetPID:target?.processIdentifier ?? targetPID,
                                               eventNumber:event.getIntegerValueField(.mouseEventNumber))
        if let action = release.action { DispatchQueue.main.async(execute:action) }
        return release.suppress ? nil : Unmanaged.passUnretained(event)
    }
    guard let front = target,
          let bundle = front.bundleIdentifier else { return Unmanaged.passUnretained(event) }
    if type == .leftMouseDown && ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" {
        emit(["event":"paste_pointer","bundle":bundle,"front":NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "",
              "chemical":chemicalClipboard() != nil])
    }

    let current = state()
    if passOfficeTransactionInput(current,bundle:bundle) { return Unmanaged.passUnretained(event) }
    if type == .leftMouseDown || type == .rightMouseDown,
       OfficeHost(bundle:bundle) != nil, chemicalClipboard() != nil {
        if type == .leftMouseDown, let menu = cachedPasteMenu(at:event.location,pid:front.processIdentifier) ?? directPasteMenu(at:event.location,pid:front.processIdentifier), let item = chemicalClipboard() {
            let host = OfficeHost(bundle:bundle)!.rawValue, pid = front.processIdentifier
            interceptedClick.intercept(targetPID:pid,eventNumber:event.getIntegerValueField(.mouseEventNumber)) {
                capturePaste(item,host:host,menuPID:pid,menu:menu.menu)
            }
            return nil
        }
        if type == .leftMouseDown { invalidatePasteMenu() }
        if type == .rightMouseDown || (type == .leftMouseDown && (event.flags.contains(.maskControl) || event.location.y < 32)) {
            inspectPasteMenuSoon(front.processIdentifier)
        }
    }
    if type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 9,
       event.flags.contains(.maskCommand), !event.flags.contains(.maskShift),
       !event.flags.contains(.maskAlternate), !event.flags.contains(.maskControl),
       OfficeHost(bundle:bundle) != nil,
       let item = chemicalClipboard() {
        capturePaste(item,host:OfficeHost(bundle:bundle)!.rawValue)
        return nil
    }

    if type == .leftMouseDown && event.getIntegerValueField(.mouseEventClickState) == 2,
       OfficeHost(bundle:bundle) != nil {
        let host = OfficeHost(bundle:bundle)!.rawValue
        if isDoubleClickOnOfficeCanvas(at: event.location, pid: front.processIdentifier, host: host),
           let selected = selectedOfficeFigure(host) {
            var request: [String:Any] = ["event":"open","host":host,"tag":selected.tag]
            if let reference = selected.reference { request["reference"] = reference }
            if selected.tag.hasPrefix("ChemOffice OLE Selection:") || selected.tag.hasPrefix("ChemOffice PDF Selection:") {
                guard event.flags.intersection([.maskCommand,.maskControl,.maskAlternate,.maskShift]).isEmpty,
                      let data = event.data else { return Unmanaged.passUnretained(event) }
                request["nativeOLEEvent"] = (data as Data).base64EncodedString()
            }
            let captured = request
            interceptedClick.intercept(targetPID:front.processIdentifier,eventNumber:event.getIntegerValueField(.mouseEventNumber)) {
                emit(captured)
            }
            return nil
        }
    }

    if type == .leftMouseDown && current["windowTitle"] != nil && ProcessInfo.processInfo.environment["CFM_DIAGNOSTICS"] == "1" {
        emit(["event": "pointer_target", "recipient": bundle,
              "front": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none",
              "point": [event.location.x, event.location.y]])
    }
    let isInDrawSession = current["chemBundle"] as? String == ChemDrawApplication.inDrawBundle
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let plainCmd = type == .keyDown && event.flags.contains(.maskCommand) && !event.flags.contains(.maskShift)
        && !event.flags.contains(.maskAlternate) && !event.flags.contains(.maskControl)
    let closeKey = plainCmd && keyCode == 13
    let quitKey = isInDrawSession && plainCmd && keyCode == 12
    // Typing and native saves need no synchronous accessibility round trip.
    guard closeKey || quitKey || type == .leftMouseDown || type == .rightMouseDown,
          let title = current["windowTitle"] as? String else { return Unmanaged.passUnretained(event) }
    let candidateWindow: AXUIElement?
    var candidateAppPID = front.processIdentifier
    if matchesSessionApplication(front, current) {
        if isInDrawSession { ensureInDrawAccessibility(front.processIdentifier) }
        candidateWindow = managedWindow(front, title, isInDraw: isInDrawSession)
    } else if type == .leftMouseDown {
        // Under cgSessionEventTap (and macOS ThemeWidgetControlViewService traffic lights),
        // also catch direct clicks on an inactive ChemDraw/InDraw window's red close button
        // or InDraw's top tab-bar close button.
        if let win = serviceCloseWindow(event.location, title, isInDraw: isInDrawSession) {
            candidateWindow = win
        } else if isInDrawSession,
                  let ownerPID = frontWindowAtPoint(event.location)?.pid,
                  let ownerApp = NSRunningApplication(processIdentifier: ownerPID),
                  matchesSessionApplication(ownerApp, current),
                  let win = managedWindow(ownerApp, title, isInDraw: true) {
            candidateAppPID = ownerPID
            ensureInDrawAccessibility(ownerPID)
            candidateWindow = win
        } else {
            candidateWindow = nil
        }
    } else {
        candidateWindow = nil
    }
    guard let window = candidateWindow else { return Unmanaged.passUnretained(event) }
    // Preview export uses an independent saved file. Keep native typing and
    // dialogs responsive, and queue a close behind any in-flight save.
    let redButtonClick = type == .leftMouseDown && closeButtonContains(window, event.location)
    let tabCloseClick = isInDrawSession && type == .leftMouseDown && !redButtonClick
        && inDrawTabCloseContains(window, pid: candidateAppPID, event.location, expectedTitle: title, expectedPath: current["path"] as? String ?? "")
    let closeClick = redButtonClick || tabCloseClick
    let inTabBar = isInDrawSession && (type == .leftMouseDown || type == .rightMouseDown) && inDrawTabBarContains(window, event.location)
    if isInDrawSession && (type == .leftMouseDown || type == .rightMouseDown) && !closeClick && !inTabBar,
       matchesSessionApplication(front, current),
       let sid = current["id"] as? String {
        inDrawTouchedSessionID = sid
    }
    if closeKey || quitKey || closeClick {
        let gesture = quitKey ? "command-q" : ((closeKey || tabCloseClick) ? "command-w" : "red-button")
        let sid = current["id"] as? String ?? ""
        let skipSave = isInDrawSession && inDrawTouchedSessionID != sid
        if isInDrawSession { inDrawTouchedSessionID = nil }
        let request: [String:Any] = ["event": "close", "gesture": gesture,
                                   "id":sid,"path":current["path"] as? String ?? "","skipSave":skipSave]
        if closeClick {
            interceptedClick.intercept(targetPID:candidateAppPID,eventNumber:event.getIntegerValueField(.mouseEventNumber)) { emit(request) }
        } else if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            emit(request)
        }
        return nil
    }
    return Unmanaged.passUnretained(event)
}

guard CGPreflightPostEventAccess() else {
    emit(["event": "fatal", "message": L("native.005")])
    exit(2)
}
let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue) | (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.keyDown.rawValue)
// Use cgSessionEventTap (tapPoint=1, before WindowServer splits/annotates events
// between Dock window-fill gestures and AppKit windows). An active default tap on
// cgAnnotatedSessionEventTap breaks macOS 15 title-bar double-click Fill on Office
// windows (causing immediate expand-then-snap-back).
tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                        eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: nil)
guard let tap else {
    emit(["event": "fatal", "message": L("native.006")])
    exit(3)
}
let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
tapSource = source
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)
emit(["event": "ready"])
let parentPID = getppid()
_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)
let accessibilityObserver = DistributedNotificationCenter.default().addObserver(
    forName: NSNotification.Name("com.apple.accessibility.api"),
    object: nil,
    queue: .main
) { _ in
    // com.apple.accessibility.api fires ~5-20ms before TCCAccessSetInternal commits.
    // Wait 200ms and run our read-only child probe so we never call TCCAccessRequest.
    accessibilitySettleUntil = Date().addingTimeInterval(0.20)
    accessibilityCheckWorkItem?.cancel()
    let workItem = DispatchWorkItem {
        probeTrustAsync(requireSystemSettingsFrontmost: false)
    }
    accessibilityCheckWorkItem = workItem
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: workItem)
}
let focusObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didDeactivateApplicationNotification,object:nil,queue:.main) { _ in invalidatePasteMenu() }
let exitObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didTerminateApplicationNotification,object:nil,queue:.main) { note in
    guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          let bundle = app.bundleIdentifier,
          OfficeHost(bundle:bundle) != nil || bundle == state()["chemBundle"] as? String else { return }
    emit(["event":"applicationExited","bundle":bundle])
}
monitorLoop.run(
    parentIsAlive: {
        probeTrustAsync(requireSystemSettingsFrontmost: true)
        if state()["chemBundle"] as? String == ChemDrawApplication.inDrawBundle,
           let app = runningApplication(ChemDrawApplication.inDrawBundle) {
            ensureInDrawAccessibility(app.processIdentifier)
        }
        return getppid() == parentPID && kill(parentPID, 0) == 0
    },
    cleanup: { teardownTap() },
    interval: 0.5
)
accessibilityCheckWorkItem?.cancel()
DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
NSWorkspace.shared.notificationCenter.removeObserver(focusObserver)
NSWorkspace.shared.notificationCenter.removeObserver(exitObserver)
if accessibilityRevoked { exit(0) }
