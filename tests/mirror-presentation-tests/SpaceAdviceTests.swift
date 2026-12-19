import Foundation
import Testing
import MirrorCore
import MirrorPresentation

@Suite("Aviso de espaço desperdiçado pelo formato")
struct SpaceAdviceTests {
    func volume(unit: Int64, format: String = "ExFAT") -> VolumeInfo {
        var v = VolumeInfo(path: "/Volumes/Teste", name: "Teste", uuid: "UUID", totalCapacity: 512_000_000_000,
                           availableCapacity: 277_000_000_000, fileSystemType: format.lowercased(), fileSystemDescription: format,
                           isReadOnly: false, isInternal: false, isRemovable: true, isCaseSensitive: false, deviceID: 1)
        v.allocationUnit = unit
        return v
    }

    func folder(files: Int, bytes: Int64, occupied: Int64?, status: FolderStatus = .synced) -> FolderSnapshot {
        var f = FolderSnapshot(id: UUID(), name: "Projetos", sourcePath: "/fixture/Projetos", destinationPath: "/Volumes/Teste/Projetos",
                               exclusions: [], status: status, statusDetail: nil, fileCount: files, totalBytes: bytes,
                               lastSuccess: nil, initialDone: true, isPaused: false, issueCount: 0, heldDeletion: nil, sourceReplaced: false)
        f.destinationEstimate = occupied
        return f
    }

    func device(_ v: VolumeInfo, connected: Bool = true) -> DeviceSnapshot {
        DeviceSnapshot(name: v.name, isConnected: connected, volume: v, problem: nil, rootPath: nil)
    }

    @Test("Muitos arquivos pequenos em blocos de 128 KB geram o aviso, com a economia estimada")
    func manySmallFiles() throws {
        // Measured on a real 512 GB ExFAT SSD: 1.19 million files, 77 GB, about 231 GB occupied.
        let f = folder(files: 1_188_541, bytes: 77_100_000_000, occupied: 231_500_000_000)
        let advice = try #require(Presentation.spaceAdvice(device(volume(unit: 131_072)), folders: [f]))
        #expect(advice.compactBytes == 77_100_000_000 + 1_188_541 * 2048)
        #expect(advice.savingsBytes > 140_000_000_000)
        #expect(advice.message.contains("ExFAT"))
        #expect(advice.message.contains("128 KB"))
        #expect(!advice.message.contains("79,53") && !advice.message.contains("79.53"))
        #expect(!SpaceAdvice.steps.isEmpty)
        #expect(SpaceAdvice.steps[0].contains("apaga tudo"))
    }

    @Test("Sem aviso em formato de blocos pequenos, com pouco desperdício, desconectado ou sem passada completa")
    func noAdvice() {
        let wasteful = folder(files: 1_188_541, bytes: 77_100_000_000, occupied: 231_500_000_000)
        #expect(Presentation.spaceAdvice(device(volume(unit: 4096, format: "APFS")), folders: [wasteful]) == nil)
        #expect(Presentation.spaceAdvice(device(volume(unit: 131_072), connected: false), folders: [wasteful]) == nil)
        #expect(Presentation.spaceAdvice(nil, folders: [wasteful]) == nil)
        // Large files: the rounding is negligible.
        let videos = folder(files: 2_000, bytes: 400_000_000_000, occupied: 400_130_000_000)
        #expect(Presentation.spaceAdvice(device(volume(unit: 131_072)), folders: [videos]) == nil)
        // A few small files: proportionally large, but under 1 GB in absolute terms.
        let few = folder(files: 5_000, bytes: 10_000_000, occupied: 655_360_000)
        #expect(Presentation.spaceAdvice(device(volume(unit: 131_072)), folders: [few]) == nil)
        // No complete pass yet, or not authorized on this device.
        #expect(Presentation.spaceAdvice(device(volume(unit: 131_072)), folders: [folder(files: 1_188_541, bytes: 77_100_000_000, occupied: nil)]) == nil)
        let unauthorized = folder(files: 1_188_541, bytes: 77_100_000_000, occupied: 231_500_000_000, status: .awaitingAuthorization)
        #expect(Presentation.spaceAdvice(device(volume(unit: 131_072)), folders: [unauthorized]) == nil)
    }

    @Test("Nota ao escolher um dispositivo com blocos grandes")
    func setupNote() {
        #expect(Presentation.allocationNote(volume(unit: 131_072))?.contains("APFS") == true)
        #expect(Presentation.allocationNote(volume(unit: 4096, format: "APFS")) == nil)
    }
}
