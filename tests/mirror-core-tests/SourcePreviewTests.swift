import Foundation
import Testing
@testable import MirrorCore

@Test("Prévia mostra caminhos da origem, respeita exclusões e não percorre links")
func sourcePreviewContents() throws {
    let s = try Sandbox()
    s.write("Fotos/01.jpg", "foto")
    s.write("Fotos/01.tmp", "ignorado")
    s.write("cache/privado.txt", "ignorado")
    s.write("fora.txt", "fora", in: s.volume)
    try FileManager.default.createSymbolicLink(atPath: s.source + "/Atalho", withDestinationPath: s.volume)
    let preview = try SourcePreview.load(path: s.source, exclusions: ["*.tmp", "cache/"])
    #expect(Set(preview.paths) == ["Fotos/01.jpg", "Atalho"])
    #expect(!preview.incomplete && !preview.limited)
}
