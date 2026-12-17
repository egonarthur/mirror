import SwiftUI
import MirrorCore

struct SourceFilesView: View {
    @Environment(AppModel.self) private var model
    let folder: FolderSnapshot
    @State private var preview: SourcePreview?
    @State private var failed = false
    @State private var refresh = 0

    private struct Request: Hashable, Sendable {
        let path: String
        let exclusions: [String]
        let refresh: Int
    }

    var body: some View {
        let request = Request(path: folder.sourcePath, exclusions: folder.exclusions, refresh: refresh)
        VStack(alignment: .leading, spacing: 8) {
            Text("Arquivos no Mac, considerando os itens ignorados. Confira o estado da cópia acima.")
                .foregroundStyle(.secondary)
            if let preview {
                if preview.paths.isEmpty { Text("Nenhum arquivo encontrado na origem.") }
                else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            ForEach(preview.paths, id: \.self) { path in
                                Label(path, systemImage: "doc")
                                    .lineLimit(2).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(8)
                    }
                    .frame(height: min(160, CGFloat(preview.paths.count * 24 + 12)))
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                }
                if preview.limited { Text("Prévia limitada a até 250 itens. Abra a origem para ver a lista completa.") }
                if preview.incomplete { Text("Alguns itens da origem não puderam ser listados.") }
            } else if failed {
                Text("Não foi possível listar a pasta de origem.")
            } else {
                ProgressView("Carregando arquivos…").controlSize(.small)
            }
            HStack {
                Button("Atualizar lista") { refresh += 1 }
                Button("Abrir origem no Finder") { Finder.open(folder.sourcePath) }
            }.buttonStyle(.link)
        }
        .font(.caption)
        .padding(.vertical, 6)
        .task(id: request) { await load(request) }
    }

    private func load(_ request: Request) async {
        preview = nil
        failed = false
        guard model.service != nil else { failed = true; return }
        let worker = Task.detached(priority: .utility) {
            try SourcePreview.load(path: request.path, exclusions: request.exclusions)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            preview = result
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
