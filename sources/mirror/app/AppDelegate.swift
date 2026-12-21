import AppKit
@preconcurrency import UserNotifications
import MirrorCore

/// Keeps the app alive in the menu bar when the window closes; asks before quitting for real.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set when the app is created (not when a window appears): an app started hidden at login and quit
    /// without ever opening its menu must still stop the service in order.
    @MainActor static var sharedModel: AppModel?
    @MainActor var model: AppModel? { Self.sharedModel }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose(_:)), name: NSWindow.willCloseNotification, object: nil)
        // O-1: tell the service whether any interface is on screen (closed, minimized, hidden or fully covered
        // windows are not). Occlusion covers all of these cases; the others are listed so no change is missed.
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification,
                     NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(visibilityMayHaveChanged), name: name, object: nil)
        }
        if Self.launchedAtLogin {
            // Started with the session: stay in the background, menu bar only.
            DispatchQueue.main.async {
                NSApp.windows.filter { $0.identifier?.rawValue.hasPrefix("main") == true }.forEach { $0.close() }
                NSApp.setActivationPolicy(.accessory)
            }
        } else {
            NSApp.setActivationPolicy(.regular)
        }
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    @MainActor @objc private func windowWillClose(_ note: Notification) {
        guard let w = note.object as? NSWindow, w.identifier?.rawValue.hasPrefix("main") == true else { return }
        // Window closed: keep running in the menu bar only (no Dock icon).
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
        visibilityMayHaveChanged()
    }

    @MainActor @objc private func visibilityMayHaveChanged() {
        // Evaluated after the current event, when closing/ordering out has taken effect.
        DispatchQueue.main.async {
            Self.sharedModel?.mainWindowVisible = !NSApp.isHidden && NSApp.windows.contains {
                $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible &&
                    !$0.isMiniaturized && $0.occlusionState.contains(.visible)
            }
            Self.sharedModel?.setInterfaceVisible(Self.anyInterfaceVisible())
        }
    }

    /// A window of the app that the user can actually see: main window or the menu bar panel. The status
    /// item's own button window is always "visible" and does not count.
    @MainActor static func anyInterfaceVisible() -> Bool {
        guard !NSApp.isHidden else { return false }
        return NSApp.windows.contains { w in
            w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
                && !String(describing: type(of: w)).contains("StatusBar")
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WindowOpener.openMain() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let event = NSAppleEventManager.shared().currentAppleEvent {
            // Logout, restart and shutdown never ask.
            if event.attributeDescriptor(forKeyword: kAEQuitReason) != nil { return .terminateNow }
            // A quit request from another process (Activity Monitor, Dock, a script) is an explicit decision:
            // honored at once. In menu-bar mode a confirmation could stay hidden and look like a refusal.
            if event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication { return .terminateNow }
        }
        guard let model, !model.snapshot.folders.isEmpty else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Encerrar o Mirror?"
        alert.informativeText = "O espelhamento automático vai parar até você abrir o Mirror novamente.\n\nPara mantê-lo funcionando em segundo plano, apenas feche a janela."
        alert.addButton(withTitle: "Encerrar")
        alert.addButton(withTitle: "Cancelar")
        alert.alertStyle = .warning
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.service?.stop()
    }

    /// Set in `applicationWillFinishLaunching` when the system says it opened the app as a login item.
    nonisolated(unsafe) static var openedAsLoginItem = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == kAEOpenApplication,
           event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            Self.openedAsLoginItem = true
        }
    }

    /// Launched with the session ⇒ start hidden. The system's own flag when present; otherwise launch
    /// at login enabled and the app started within 3 minutes of the boot **or of this user's login**
    /// (logging out and in again does not reboot the Mac).
    static var launchedAtLogin: Bool {
        if ProcessInfo.processInfo.arguments.contains("--background") || openedAsLoginItem { return true }
        guard LoginItem.isEnabled else { return false }
        let now = Date().timeIntervalSince1970
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var mib = [CTL_KERN, KERN_BOOTTIME]
        if sysctl(&mib, 2, &boot, &size, nil, 0) == 0, now - Double(boot.tv_sec) < 180 { return true }
        if let login = sessionLoginTime(), now - login < 180 { return true }
        return false
    }

    /// Time of this user's most recent console login (utmpx).
    static func sessionLoginTime() -> TimeInterval? {
        let user = NSUserName()
        var latest: TimeInterval?
        setutxent()
        defer { endutxent() }
        while let entry = getutxent() {
            guard entry.pointee.ut_type == USER_PROCESS else { continue }
            let name = withUnsafeBytes(of: entry.pointee.ut_user) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            let line = withUnsafeBytes(of: entry.pointee.ut_line) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            guard name == user, line == "console" else { continue }
            let t = TimeInterval(entry.pointee.ut_tv.tv_sec)
            latest = max(latest ?? t, t)
        }
        return latest
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { WindowOpener.openMain() }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}

/// Opens the main window from places without SwiftUI's environment (AppKit callbacks).
@MainActor
enum WindowOpener {
    static var open: (() -> Void)?

    static func openMain() {
        NSApp.setActivationPolicy(.regular)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            open?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// User notifications for situations that need attention. Rate limiting is done by the service.
final class UserNotifier: MirrorNotifier, @unchecked Sendable {
    func notify(id: String, title: String, body: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let center = UNUserNotificationCenter.current()
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.threadIdentifier = "mirror-attention"
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
