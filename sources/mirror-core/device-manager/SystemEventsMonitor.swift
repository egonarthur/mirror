import AppKit

public enum SystemEvent: Sendable {
    case volumeMounted(String)
    case volumeWillUnmount(String)
    case volumeUnmounted(String)
    case willSleep
    case didWake
}

/// Observes NSWorkspace notifications (mount, unmount, sleep, wake) and forwards them.
public final class SystemEventsMonitor: @unchecked Sendable {
    private var tokens: [NSObjectProtocol] = []
    private let handler: @Sendable (SystemEvent) -> Void

    public init(handler: @escaping @Sendable (SystemEvent) -> Void) {
        self.handler = handler
    }

    public func start() {
        let nc = NSWorkspace.shared.notificationCenter
        @Sendable func path(_ n: Notification) -> String? {
            (n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path ?? (n.userInfo?["NSDevicePath"] as? String)
        }
        let h = handler
        tokens.append(nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: nil) { n in
            if let p = path(n) { h(.volumeMounted(p)) }
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: nil) { n in
            if let p = path(n) { h(.volumeWillUnmount(p)) }
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: nil) { n in
            if let p = path(n) { h(.volumeUnmounted(p)) }
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { _ in h(.willSleep) })
        tokens.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in h(.didWake) })
    }

    public func stop() {
        let nc = NSWorkspace.shared.notificationCenter
        tokens.forEach { nc.removeObserver($0) }
        tokens.removeAll()
    }
}
