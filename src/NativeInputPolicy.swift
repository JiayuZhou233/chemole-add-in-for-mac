// SPDX-License-Identifier: Apache-2.0
import Foundation

// Consume only the release belonging to an intercepted press. In particular,
// an Office click must never consume a ChemDraw release after focus changes.
// Defer application activation until that press/release pair is complete.
struct InterceptedMouseClick<Action> {
    private struct Pending {
        let targetPID: Int32
        let eventNumber: Int64
        let action: Action
    }
    private var pending: Pending?

    mutating func reset() { pending = nil }
    mutating func intercept(targetPID: Int32, eventNumber: Int64, action: Action) {
        pending = Pending(targetPID:targetPID,eventNumber:eventNumber,action:action)
    }
    mutating func release(targetPID: Int32, eventNumber: Int64) -> (suppress:Bool, action:Action?) {
        defer { pending = nil }
        guard let pending, pending.targetPID == targetPID, pending.eventNumber == eventNumber else { return (false,nil) }
        return (true,pending.action)
    }
}

func isOfficePasteMenuItem(role:String,title:String,command:String?,modifiers:Int?) -> Bool {
    guard role == "AXMenuItem" else { return false }
    if command?.lowercased() == "v", modifiers == 0 { return true }
    guard command == nil || command == "", modifiers == nil || modifiers == 0 || modifiers == 8 else { return false }
    let name = title.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    return ["paste","粘贴","貼上","ペースト","붙여넣기"].contains(name)
}

// A synchronous Office Apple event may be waiting for a modal file/permission
// dialog. Stop interpreting helper gestures during the transaction, but pass
// every click and key through so the user can complete or cancel that dialog.
func passOfficeTransactionInput(_ current: [String:Any], bundle: String) -> Bool {
    if current["saveDialogBundle"] as? String == bundle || current["pasteBusyBundle"] as? String == bundle { return true }
    // Office must handle its own dialogs without another selection Apple event.
    let host = current["host"] as? String
    return current["busy"] as? Bool == true &&
        host.flatMap { OfficeHost(rawValue:$0)?.bundle } == bundle
}

// Reject double-clicks landing on Office window chrome (title bar, toolbar, ribbon,
// tabs, scroll bars, menus, sidebars, thumbnails, notes/formula fields) so actions
// such as double-clicking PowerPoint's title bar to zoom/fill the screen never open
// the structure editor while a chemical structure happens to remain selected.
func isOfficeChromeDoubleClickRole(_ role: String, depth: Int, host: String) -> Bool {
    let directReject: Set<String> = [
        "AXWindow", "AXTitleBar", "AXToolbar", "AXButton", "AXMenuButton", "AXPopUpButton",
        "AXCheckBox", "AXRadioButton", "AXTab", "AXTabGroup", "AXScrollBar", "AXValueIndicator",
        "AXSplitter", "AXSplitGroup", "AXMenuBar", "AXMenuBarItem", "AXMenu", "AXMenuItem",
        "AXTextField", "AXSearchField", "AXComboBox", "AXSlider", "AXIncrementor", "AXColorWell",
        "AXDisclosureTriangle", "AXStaticText", "AXLink", "AXRuler", "AXRulerMarker",
        "AXSheet", "AXDrawer", "AXPopover", "AXOutline", "AXList",
    ]
    let ancestorReject: Set<String> = [
        "AXTitleBar", "AXToolbar", "AXTabGroup", "AXMenuBar", "AXMenu", "AXScrollBar",
        "AXSheet", "AXDrawer", "AXPopover", "AXRuler",
    ]
    if depth == 0 {
        if directReject.contains(role) { return true }
        if host == "powerpoint" && ["AXTextArea", "AXRow", "AXColumn", "AXTable", "AXCell"].contains(role) { return true }
        if host == "excel" && ["AXTextArea", "AXCell"].contains(role) { return true }
        return false
    }
    if ancestorReject.contains(role) { return true }
    // PowerPoint's slide thumbnail / outline sidebar lives inside AXOutline / AXList / AXTable.
    // Word inline structures can legitimately live inside Word table cells, so do not reject AXTable in Word.
    if host == "powerpoint" && ["AXOutline", "AXList", "AXTable"].contains(role) { return true }
    return false
}

func isOfficeChromeIdentifier(_ identifier: String) -> Bool {
    let lower = identifier.lowercased()
    return ["ribbon", "titlebar", "toolbar", "statusbar", "taskpane", "inspector", "thumbnail"]
        .contains { lower.contains($0) }
}
