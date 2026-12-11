# Mirror

Mantém uma cópia sempre atualizada de pastas do Mac em um SSD, HD ou pen-drive.
Funciona 100% offline: sem conta, sem nuvem, sem servidor, sem telemetria.

## Para que serve

Para ter, num disco externo, um espelho fiel das pastas importantes. Os arquivos ficam como arquivos
comuns, na mesma estrutura de pastas, e abrem pelo Finder em qualquer computador, mesmo sem o Mirror.

## Como funciona

1. **Dispositivo:** escolha o disco externo que vai receber as cópias.
2. **Origem:** adicione as pastas do Mac.
3. **Destino:** decida onde cada cópia fica no disco: numa pasta nova (recomendado), numa pasta
   existente ou direto na raiz.

A partir daí, o Mirror copia cada criação, alteração, renomeação e exclusão em segundos. Ele roda na
barra de menus, retoma sozinho depois de desconexões e repouso e, se você quiser, abre ao iniciar a sessão.

## Garantias

- **O Mac só é lido.** Nada é alterado, movido ou apagado nele. A cópia vai sempre do Mac para o
  dispositivo, nunca o contrário.
- **Só as pastas autorizadas são tocadas.** O restante do dispositivo fica intacto. Conectar um disco não
  autoriza nada.
- **Indisponível não é apagado.** Disco desconectado, pasta sem permissão ou arquivo ainda na nuvem
  nunca viram exclusão na cópia.
- **Exclusões em grande quantidade esperam a sua confirmação** (ativado por padrão).
- **Cópia segura.** Cada arquivo é gravado num temporário e só depois substitui o anterior, de modo que
  uma cópia íntegra nunca é trocada por uma incompleta.
- **Ejeção sem susto.** Pause o Mirror e ejete pelo Finder. Se o disco for removido no meio de uma cópia,
  nada se perde: ela continua quando o disco voltar.

## O que ele não faz

- **Não é backup com histórico.** Ele não guarda versões antigas nem tem lixeira: o que for apagado no Mac
  também sai da cópia. Para recuperar versões antigas, use também o Time Machine.
- Não sincroniza nos dois sentidos.
- Usa um dispositivo de destino por vez.

## Instalação

Requer macOS 14 ou posterior em Mac com Apple Silicon.

1. Gere o instalador (veja abaixo) e abra `dist/Mirror-<versão>.dmg`.
2. Arraste o Mirror para **Aplicativos**. Para atualizar, escolha **Substituir**: configurações, histórico
   e cópias são mantidos.
3. Na primeira abertura o macOS bloqueia o app, que não é assinado por um desenvolvedor registrado na
   Apple. Libere em **Ajustes do Sistema › Privacidade e Segurança › Abrir Mesmo Assim**.

Passo a passo completo, uso diário e desinstalação: [docs/GUIA.md](docs/GUIA.md).

## Desenvolvimento

Não precisa de Xcode, só das Command Line Tools.

```sh
swift build                    # compila
scripts/test.sh                # testes
scripts/test.sh --disk         # + testes com imagens de disco APFS e exFAT descartáveis
scripts/make-dmg.sh --rebuild  # gera build/Mirror.app e dist/Mirror-<versão>.dmg, já verificados
```

Os testes nunca tocam dados reais: cada um usa pastas temporárias e imagens de disco próprias.
Regras do projeto: [CLAUDE.md](CLAUDE.md).

## Documentação

| Documento | Conteúdo |
|---|---|
| [GUIA](docs/GUIA.md) | Instalar, configurar, ejetar, atualizar e desinstalar |
| [ARCHITECTURE](docs/architecture/ARCHITECTURE.md) | Decisões de projeto e seus motivos |
| [SYNC_ENGINE](docs/architecture/SYNC_ENGINE.md) | Como a sincronização funciona |
| [SECURITY](docs/architecture/SECURITY.md) | Proteções da origem e do destino |
| [RELIABILITY](docs/architecture/RELIABILITY.md) | Falhas, novas tentativas e recuperação |
| [DATA_MODEL](docs/architecture/DATA_MODEL.md) | Configuração, marcador do dispositivo e banco local |
| [PRODUCT](docs/architecture/PRODUCT.md) · [REQUIREMENTS](docs/architecture/REQUIREMENTS.md) | Objetivo e requisitos |
| [DEVELOPMENT](docs/development/DEVELOPMENT.md) · [BUILD](docs/development/BUILD.md) | Organização do código, compilação e assinatura |
| [TESTING](docs/development/TESTING.md) · [HOMOLOGACAO](docs/development/HOMOLOGACAO.md) | Testes automáticos e roteiro de testes com hardware real |
| [PERFORMANCE](docs/development/PERFORMANCE.md) | Desempenho medido |
| [CHANGELOG](docs/changes/CHANGELOG.md) | Histórico de versões |
