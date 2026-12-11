# Mirror

Espelhamento local, contínuo e unidirecional de pastas do Mac para um dispositivo externo
(SSD, HD, pen-drive). 100% offline, sem contas, sem nuvem, sem formatos proprietários.

Adicione as pastas de origem, escolha o destino e autorize a cópia: o Mirror copia cada alteração em segundos,
retoma sozinho depois de desconexões, repouso ou reinicialização, e só pede sua atenção quando
algo realmente precisa de uma decisão sua.

## O que ele faz

- Copia as pastas escolhidas para `<dispositivo>/Mirror/<pasta>`, preservando a estrutura.
- Replica criações, alterações, exclusões, renomeações e movimentações (Mac → dispositivo, nunca o contrário).
- Os arquivos no dispositivo são arquivos comuns, abertos pelo Finder com ou sem o app instalado.
- Nunca escreve, move ou apaga nada no Mac.
- Só gerencia as pastas autorizadas e a área de controle `Mirror/.mirror`, inclusive com destinos personalizados.
- Retém exclusões em massa fora do comum até você confirmar.
- Nunca interpreta indisponibilidade como exclusão: pasta inacessível, permissão negada, arquivo não
  baixado da nuvem, dispositivo ejetado, desconectado ou sem resposta.
- Pode ejetar, desconectar ou usar o SSD em outro computador a qualquer momento: o Mirror libera o
  dispositivo e retoma sozinho quando ele volta.

## Instalação

Requer macOS 14 ou posterior, Apple Silicon.

Abra `dist/Mirror-<versão>.dmg` e arraste o Mirror para **Aplicativos**. Para atualizar, faça o mesmo
e escolha **Substituir**: pastas, dispositivo, preferências, histórico e arquivos espelhados são
mantidos. Passo a passo: [docs/GUIA.md](docs/GUIA.md).

Gerar o app e o instalador (desenvolvimento):
```sh
scripts/build-app.sh               # → build/Mirror.app
scripts/make-dmg.sh                # → dist/Mirror-<versão>.dmg, verificado
```
Detalhes, assinatura estável e desinstalação: [docs/development/BUILD.md](docs/development/BUILD.md).

## Interface 1.2.0

A Visão geral lista os dispositivos conectados. Após selecionar um deles, escolha a origem e decida entre criar uma pasta exclusiva ou espelhar o conteúdo diretamente na raiz.

Sidebar nativa com Visão geral, Dispositivos, Pastas, Atividade e Ajustes. Conexão e autorização são apresentadas separadamente; origem e destino ficam legíveis sem caminhos longos.

Auditoria: [AUDIT-6](docs/reports/AUDIT-6.md). Validação da reformulação: [INTERFACE-1.1.0](docs/reports/INTERFACE-1.1.0.md). Ajuste inicial e ícone: [INTERFACE-1.1.1](docs/reports/INTERFACE-1.1.1.md).

## Desenvolvimento

```sh
swift build                         # compila (não precisa de Xcode)
scripts/test.sh                     # testes unitários e de segurança
scripts/test.sh --disk              # + integração com imagens de disco APFS/exFAT
```

## Documentação

| Documento | Conteúdo |
|---|---|
| [GUIA](docs/GUIA.md) | **Comece aqui:** instalar pelo DMG, configurar, ejetar e reconectar, atualizar, desinstalar |
| [ARCHITECTURE](docs/architecture/ARCHITECTURE.md) | Decisões, stack, por que não rsync |
| [SYNC_ENGINE](docs/architecture/SYNC_ENGINE.md) | Como a sincronização funciona |
| [SECURITY](docs/architecture/SECURITY.md) | Proteções da origem e do destino |
| [RELIABILITY](docs/architecture/RELIABILITY.md) | Falhas, retry, recuperação, watchdog |
| [DATA_MODEL](docs/architecture/DATA_MODEL.md) | Configuração, marcador, banco local |
| [TESTING](docs/development/TESTING.md) | Estratégia e procedimentos manuais |
| [VALIDATION](docs/reports/VALIDATION.md) | Relatório final de validação |
| [HOMOLOGACAO](docs/development/HOMOLOGACAO.md) | Roteiro de testes físicos para executar com um dispositivo de teste |
| [AUDIT-2](docs/reports/AUDIT-2.md) | Auditoria independente da versão 1.0.1 |
| [AUDIT-3](docs/reports/AUDIT-3.md) | Homologação da versão 1.0.2 (ciclo de vida, disco que não responde, integridade) |
| [AUDIT-4](docs/reports/AUDIT-4.md) | 1.0.4: ejeção, desconexão, desligamento, energia, reconexão; matriz de requisitos e corridas |
| [BUILD](docs/development/BUILD.md) | Compilação, DMG, atualização, assinatura estável |
| [CLAUDE.md](CLAUDE.md) | Regras para futuras sessões de desenvolvimento |
