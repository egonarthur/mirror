import Foundation
import MirrorCore

/// Guidance when the device's format wastes a lot of space on small files (1.6.1). The Mirror never formats a
/// device (ARCHITECTURE §1, out of scope): it explains, estimates and points to Disk Utility.
public struct SpaceAdvice: Sendable, Hashable {
    /// Size of the copied files (logical).
    public var filesBytes: Int64
    /// Space they take on the device, rounded to its allocation unit (estimate).
    public var occupiedBytes: Int64
    /// Space the same files would take with 4 KB blocks, as in APFS (estimate).
    public var compactBytes: Int64
    public var formatName: String
    public var allocationUnit: Int64

    public var savingsBytes: Int64 { max(0, occupiedBytes - compactBytes) }

    public var title: String { "O formato do dispositivo desperdiça espaço" }

    public var message: String {
        "Os arquivos copiados somam \(SpaceAdvice.bytes(filesBytes)), mas ocupam cerca de \(SpaceAdvice.bytes(occupiedBytes)) "
            + "no dispositivo: no formato \(formatName) dele, cada arquivo ocupa pelo menos \(SpaceAdvice.block(allocationUnit)), "
            + "por menor que seja. Em APFS, o mesmo conteúdo ocuparia cerca de \(SpaceAdvice.rounded(compactBytes))."
    }

    /// What to do, step by step. Reformatting erases the device, so the steps start with what must be kept.
    public static let steps: [String] = [
        "Reformatar apaga tudo no dispositivo. Antes, guarde em outro lugar o que houver nele além das cópias do Mirror.",
        "Pause a sincronização no Mirror. Sem a pausa, o Mirror não libera o dispositivo para o Utilitário de Disco.",
        "No Utilitário de Disco, selecione o dispositivo, clique em Apagar e escolha APFS. Escolha ExFAT só se também for usá-lo no Windows.",
        "Retome a sincronização e escolha o dispositivo de novo em Trocar dispositivo. Autorize as pastas: a cópia é refeita a partir do Mac.",
    ]

    /// Blocks this large or larger make small files take noticeably more space than their size.
    static let largeUnit: Int64 = 32 * 1024
    /// Below this, the waste is not worth a reformat.
    static let minimumSavings: Int64 = 1_000_000_000
    static let compactUnit: Int64 = 4096

    static func bytes(_ n: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: n)
    }

    /// An estimate: whole gigabytes from 10 GB up, so it does not look more precise than it is.
    static func rounded(_ n: Int64) -> String {
        n >= 10_000_000_000 ? bytes((n + 500_000_000) / 1_000_000_000 * 1_000_000_000) : bytes(n)
    }

    /// Block sizes are powers of two: 131 072 bytes is shown as "128 KB", as Disk Utility does.
    static func block(_ n: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .memory
        return f.string(fromByteCount: n)
    }
}

extension Presentation {
    /// Advice for the connected device, from the last complete passes (no scan). Nil when the waste is small.
    public static func spaceAdvice(_ device: DeviceSnapshot?, folders: [FolderSnapshot]) -> SpaceAdvice? {
        guard let device, device.isConnected, let volume = device.volume,
              volume.allocationUnit >= SpaceAdvice.largeUnit else { return nil }
        var files: Int64 = 0, occupied: Int64 = 0, count: Int64 = 0
        for f in folders where f.status != .awaitingAuthorization {
            guard let estimate = f.destinationEstimate, f.totalBytes > 0 else { continue }
            files += f.totalBytes
            occupied += estimate
            count += Int64(f.fileCount)
        }
        guard occupied > 0 else { return nil }
        // With 4 KB blocks each file wastes half a block on average.
        let compact = files + count * SpaceAdvice.compactUnit / 2
        let advice = SpaceAdvice(filesBytes: files, occupiedBytes: occupied, compactBytes: compact,
                                 formatName: volume.fileSystemDescription, allocationUnit: volume.allocationUnit)
        guard advice.savingsBytes >= SpaceAdvice.minimumSavings,
              Double(occupied) >= 1.25 * Double(compact) else { return nil }
        return advice
    }

    /// Note shown before choosing a device whose format uses large blocks (no copy made yet, so no figures).
    public static func allocationNote(_ volume: VolumeInfo) -> String? {
        guard volume.allocationUnit >= SpaceAdvice.largeUnit else { return nil }
        return "No formato \(volume.fileSystemDescription) deste dispositivo, cada arquivo ocupa pelo menos "
            + "\(SpaceAdvice.block(volume.allocationUnit)), por menor que seja. Com muitos arquivos pequenos, a cópia "
            + "pode ocupar bem mais espaço que no Mac. Se o dispositivo for usado só em Mac, formatá-lo em APFS "
            + "no Utilitário de Disco antes de começar aproveita melhor o espaço."
    }
}
