import Testing
import MirrorCore
@testable import MirrorPresentation

@Suite("Escolha do local da cópia")
struct DestinationOptionTests {
    @Test("Cada opção da interface vira exatamente o destino que o serviço planeja")
    func choiceMapping() {
        #expect(DestinationOption.newFolder("  Projetos ").choice(rootName: "Mirror", direct: false)
                == DestinationChoice(base: "Projetos", direct: true, createFolder: true))
        #expect(DestinationOption.flatRoot.choice(rootName: "Mirror", direct: true)
                == DestinationChoice(base: "", contentsAtVolumeRoot: true))
        #expect(DestinationOption.mirror.choice(rootName: "Mirror", direct: false) == DestinationChoice(base: "Mirror"))
        #expect(DestinationOption.root.choice(rootName: "Mirror", direct: false) == DestinationChoice(base: ""))
        #expect(DestinationOption.custom("Backups/Mac").choice(rootName: "Mirror", direct: false) == DestinationChoice(base: "Backups/Mac"))
        #expect(DestinationOption.custom("Backups/Mac").choice(rootName: "Mirror", direct: true) == DestinationChoice(base: "Backups/Mac", direct: true))
    }

    @Test("Gravar direto na pasta só vale para uma pasta existente escolhida pelo usuário")
    func directOnlyForCustom() {
        #expect(DestinationOption.mirror.choice(rootName: "Mirror", direct: true).direct == false)
        #expect(DestinationOption.root.choice(rootName: "Mirror", direct: true).direct == false)
        #expect(DestinationOption.root.choice(rootName: "Mirror", direct: true).contentsAtVolumeRoot == false,
                "a folder per source at the root never becomes loose files at the root")
    }

    @Test("Opção inicial segue a pasta padrão do dispositivo")
    func initialOption() {
        #expect(DestinationOption.initial(defaultFolder: "Mirror", rootName: "Mirror", sourceName: "Fotos") == .newFolder("Fotos"))
        #expect(DestinationOption.initial(defaultFolder: "Mirror", rootName: "Mirror", sourceName: nil) == .mirror)
        #expect(DestinationOption.initial(defaultFolder: "", rootName: "Mirror", sourceName: "Fotos") == .root)
        #expect(DestinationOption.initial(defaultFolder: "Cópias", rootName: "Mirror", sourceName: "Fotos") == .custom("Cópias"))
        #expect(DestinationOption.initial(defaultFolder: nil, rootName: "Mirror", sourceName: nil) == .mirror)
        #expect(DestinationOption(base: "Mirror", rootName: "Mirror") == .mirror)
    }
}
