import DiskArbitration
import Foundation

/// Asks Disk Arbitration to call us **before** any volume is unmounted or ejected, whoever asks for it
/// (Finder, Disk Utility, `diskutil`, another app). `NSWorkspace.willUnmountNotification` is posted only
/// by the Finder, and after the eject was already requested: a copy still holding the device open could
/// make the eject fail ("disk in use").
///
/// The handler runs on a private queue and may block for a bounded time to let go of the device. The
/// unmount is then always approved: Mirror never holds a device back. Forced unmounts and physical
/// removal do not go through here; they are handled as a disconnection.
public final class UnmountApproval: @unchecked Sendable {
    private let queue = DispatchQueue(label: "mirror.unmount-approval", qos: .userInitiated)
    private var session: DASession?
    private let handler: @Sendable (String) -> Void

    /// `handler` receives the mount path of the volume about to be unmounted.
    public init(handler: @escaping @Sendable (String) -> Void) {
        self.handler = handler
    }

    private static let callback: DADiskUnmountApprovalCallback = { disk, context in
        guard let context else { return nil }
        let me = Unmanaged<UnmountApproval>.fromOpaque(context).takeUnretainedValue()
        if let desc = DADiskCopyDescription(disk) as? [CFString: Any],
           let url = desc[kDADiskDescriptionVolumePathKey] as? URL {
            me.handler(url.standardizedFileURL.path)
        }
        return nil // approve
    }

    public func start() {
        guard session == nil, let s = DASessionCreate(kCFAllocatorDefault) else { return }
        DASessionSetDispatchQueue(s, queue)
        DARegisterDiskUnmountApprovalCallback(s, nil, Self.callback, Unmanaged.passUnretained(self).toOpaque())
        session = s
    }

    public func stop() {
        guard let s = session else { return }
        DAUnregisterCallback(s, unsafeBitCast(Self.callback, to: UnsafeMutableRawPointer.self),
                                     Unmanaged.passUnretained(self).toOpaque())
        DASessionSetDispatchQueue(s, nil)
        session = nil
        // The owner keeps this object alive after stop(), so a callback already running can finish safely.
    }
}
