import AppKit
import ServiceManagement

/// The menu bar item with the state of the rooms and the preferences.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate, NSApplicationDelegate {
    private static let isHiddenKey = "hidesMenuBarIcon"

    private let watcher: Watcher
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()

    init(_ watcher: Watcher) {
        self.watcher = watcher
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        watcher.onChange = { [weak self] in self?.show() }
        show()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        show()
    }

    func menuWillOpen(_ menu: NSMenu) {
        Task { await watcher.refresh() }
    }

    /// Opening the app is how the user gets a hidden icon back, also when it wasn't running. Only a start
    /// at login keeps the icon hidden.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        if reason != keyAELaunchedAsLogInItem { setHidden(false) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        setHidden(false)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard watcher.overview.reconnecting != nil else { return .terminateNow }
        watcher.afterReconnect = { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    private func show() {
        let overview = watcher.overview
        let isMissingPermission = overview.missingPermission != nil
        item.button?.image = MenuBarIcon.image(
            needsAttention: isMissingPermission, description: "Airfoil Reconnect, \(overview.headline)"
        )
        item.isVisible = overview.showsIcon(isHidden: UserDefaults.standard.bool(forKey: Self.isHiddenKey))
        item.button?.appearsDisabled = !overview.airfoilIsRunning || !overview.isOn

        menu.removeAllItems()
        addText(overview.headline, weight: .semibold)
        if isMissingPermission {
            add("Open Privacy Settings…", #selector(openPrivacySettings))
        } else if let fix = overview.fixText(now: Date()) {
            addText(fix, color: .secondaryLabelColor)
        }
        if !overview.rooms.isEmpty {
            menu.addItem(.separator())
            for room in overview.rooms { addText(room.name, detail: room.state) }
        }
        menu.addItem(.separator())
        add("Reconnect Stuck Rooms", #selector(toggleReconnecting), isChecked: overview.isOn)
        add("Retry Forever", #selector(toggleRetrying), isChecked: overview.retriesForever, isEnabled: overview.isOn)
        add("Open at Login", #selector(toggleLoginItem), isChecked: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add("Show Log", #selector(showLog))
        // While a permission is missing the icon stays, so hiding it would seem to do nothing.
        add("Hide Menu Bar Icon…", #selector(hideIcon), isEnabled: !isMissingPermission)
        add("Quit", #selector(quit))
    }

    private func add(_ title: String, _ action: Selector, isChecked: Bool = false, isEnabled: Bool = true) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = isChecked ? .on : .off
        item.isEnabled = isEnabled
        menu.addItem(item)
    }

    /// Adds a line that can't be clicked, with `detail` at the right. It is a view because macOS dims
    /// the text of a disabled item until it is hard to read.
    private func addText(
        _ text: String, detail: String = "", weight: NSFont.Weight = .regular, color: NSColor = .labelColor
    ) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: weight)
        label.textColor = color
        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.textColor = .secondaryLabelColor

        let line = NSStackView()
        line.addView(label, in: .leading)
        line.addView(detailLabel, in: .trailing)
        line.spacing = 24
        // Where macOS puts the titles of the other items.
        line.edgeInsets = NSEdgeInsets(top: 0, left: 28, bottom: 0, right: 16)
        line.frame.size = NSSize(width: line.fittingSize.width, height: 24)
        line.autoresizingMask = .width

        let item = NSMenuItem(title: detail.isEmpty ? text : "\(text), \(detail)", action: nil, keyEquivalent: "")
        item.view = line
        menu.addItem(item)
    }

    @objc private func toggleReconnecting() {
        watcher.setOn(!watcher.overview.isOn)
    }

    @objc private func toggleRetrying() {
        watcher.setRetriesForever(!watcher.overview.retriesForever)
    }

    @objc private func toggleLoginItem() {
        Self.setLoginItem(SMAppService.mainApp.status != .enabled)
    }

    static func setLoginItem(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log("could not turn Open at Login \(isOn ? "on" : "off"): \(error.localizedDescription)")
        }
        // The user turned the item off in System Settings, and only they can allow it again there.
        if isOn, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc private func openPrivacySettings() {
        // System Settings has no link to its Local Network list.
        let pane = watcher.overview.missingPermission == .automation ? "Privacy_Automation" : "Privacy"
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func hideIcon() {
        let alert = NSAlert()
        alert.messageText = "Hide the menu bar icon?"
        alert.informativeText = "Airfoil Reconnect keeps running. To bring the icon back, open Airfoil Reconnect "
            + "from your Applications folder. It also comes back when the app needs a permission."
        alert.addButton(withTitle: "Hide Icon")
        alert.addButton(withTitle: "Cancel")
        NSApplication.shared.activate()
        if alert.runModal() == .alertFirstButtonReturn { setHidden(true) }
    }

    private func setHidden(_ isHidden: Bool) {
        UserDefaults.standard.set(isHidden, forKey: Self.isHiddenKey)
        show()
    }

    @objc private func showLog() {
        NSWorkspace.shared.open(logFile)
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
