# Mirror

Mantém uma cópia sempre atualizada de pastas do Mac em um SSD, HD ou pen-drive.
Funciona 100% offline: sem conta, sem nuvem, sem servidor, sem telemetria.

Os arquivos ficam no disco externo como arquivos comuns, na mesma estrutura de pastas, e abrem pelo
Finder em qualquer computador, mesmo sem o Mirror.

## Download

Baixe o arquivo `Mirror-<versão>.dmg` na página de
[versões publicadas](https://github.com/egonarthur/mirror/releases/latest).

**Requisitos:** macOS 14 (Sonoma) ou posterior, em Mac com Apple Silicon (M1 ou mais novo).

### Instalação

1. Abra o DMG e arraste o **Mirror** para **Aplicativos**.
2. Abra o Mirror. Na primeira vez o macOS avisa que não pode verificar o app, porque ele não é assinado
   por um desenvolvedor registrado na Apple. Feche o aviso e libere em
   **Ajustes do Sistema › Privacidade e Segurança › Abrir Mesmo Assim**. Isso só é preciso uma vez.
3. Siga a configuração: escolha o disco externo, a pasta do Mac e onde a cópia fica no disco.

Para atualizar, arraste a versão nova e escolha **Substituir**. Configurações, histórico e cópias são
mantidos.

**Conferir o download (opcional).** Cada versão publica o arquivo `.dmg.sha256`. No Terminal:

```sh
shasum -a 256 Mirror-<versão>.dmg   # deve ser igual ao conteúdo do .sha256
```

## Como funciona

1. **Dispositivo:** escolha o disco externo que vai receber as cópias. Conectar um disco não basta:
   o Mirror só usa o que você escolher.
2. **Origem:** escolha uma pasta do Mac (depois, adicione outras em **Pastas**).
3. **Destino:** decida onde a cópia fica no disco: numa pasta nova (recomendado), numa pasta
   existente, dentro da pasta `Mirror` ou direto na raiz. Nada é copiado antes da sua confirmação.

A partir daí, o Mirror copia cada criação, alteração, renomeação e exclusão em poucos segundos. Ele fica
na barra de menus, retoma sozinho depois de desconexões e do repouso e, se você quiser, abre ao iniciar a
sessão.

### A interface

| Área | O que mostra |
|---|---|
| **Visão geral** | Estado geral, fluxo Mac → dispositivo com progresso, velocidade e tempo restante, e o que precisa da sua decisão |
| **Pastas** | Uma linha por pasta. Clique para ver um resumo (origem, destino, última sincronização) e as ações |
| **Dispositivo** | O disco escolhido: conexão, espaço usado pelas cópias e pelos demais arquivos, pasta padrão |
| **Atividade** | Histórico por dia, com busca, filtros e exportação |
| **Ajustes** | Início com a sessão, notificações, tema, proteção contra exclusões em massa, verificação semanal |

Cores discretas indicam o estado: verde para concluído, amarelo para algo que pede atenção, vermelho
para erro. Tema claro e escuro, ou automático.

### Pastas em alteração contínua

Quando uma pasta recebe muitas alterações seguidas por vários minutos (um build, uma exportação de
vídeo, um app regravando muitos arquivos), o Mirror deixa de copiar a cada poucos segundos. Ele espera as
alterações pararem e, enquanto isso, sincroniza a pasta no máximo uma vez por hora. Tudo é automático, e
**Sincronizar** continua copiando na hora quando você pedir.

## Garantias

- **O Mac só é lido.** Nada é alterado, movido ou apagado nele. A cópia vai sempre do Mac para o
  dispositivo, nunca o contrário.
- **Só as pastas autorizadas são tocadas.** O restante do dispositivo fica intacto. Conectar um disco não
  autoriza nada, e um outro disco com o mesmo nome nunca é usado.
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

## Privacidade

O Mirror não acessa a internet. Não há conta, servidor, atualização automática nem coleta de dados.
Configuração, histórico e registros ficam só no seu Mac, em `~/Library/Application Support/Mirror`.
O app usa apenas bibliotecas do macOS, sem dependências externas.

## Compilar a partir do código

Não precisa de Xcode, só das Command Line Tools (`xcode-select --install`).

```sh
swift build                    # compila
scripts/test.sh                # testes
scripts/test.sh --disk         # + testes com imagens de disco APFS e exFAT descartáveis
scripts/build-app.sh           # gera build/Mirror.app
scripts/make-dmg.sh --rebuild  # gera build/Mirror.app e dist/Mirror-<versão>.dmg (+ .sha256), verificados
```

Os testes nunca tocam dados reais: cada um usa pastas temporárias e imagens de disco próprias.
O código fica em três partes: `sources/mirror-core` (motor de sincronização, sem interface),
`sources/mirror-presentation` (regras de exibição) e `sources/mirror` (app SwiftUI). Organização e
regras de código: [DEVELOPMENT](docs/development/DEVELOPMENT.md); regras do projeto: [CLAUDE.md](CLAUDE.md).

## Documentação

| Para quem | Documento | Conteúdo |
|---|---|---|
| Quem usa | [GUIA](docs/GUIA.md) | Instalar, configurar, ejetar, atualizar e desinstalar |
| Todos | [CHANGELOG](CHANGELOG.md) | O que mudou em cada versão |
| Quem quer entender | [ARCHITECTURE](docs/architecture/ARCHITECTURE.md) | O produto, a estrutura e as decisões de projeto, com os motivos |
| | [SECURITY](docs/architecture/SECURITY.md) | Modelo de ameaças, proteção da origem e do dispositivo, identidade, privacidade |
| | [SYNC_ENGINE](docs/architecture/SYNC_ENGINE.md) | Como a sincronização funciona |
| | [RELIABILITY](docs/architecture/RELIABILITY.md) | Falhas, novas tentativas, desconexão e recuperação |
| | [DATA_MODEL](docs/architecture/DATA_MODEL.md) | Configuração, marcador do dispositivo, preferências e banco local |
| | [REQUIREMENTS](docs/architecture/REQUIREMENTS.md) | Cada requisito, onde é atendido e como é verificado |
| Quem desenvolve | [DEVELOPMENT](docs/development/DEVELOPMENT.md) · [BUILD](docs/development/BUILD.md) | Organização do código, compilação, assinatura e DMG |
| | [TESTING](docs/development/TESTING.md) · [HOMOLOGACAO](docs/development/HOMOLOGACAO.md) | Testes automáticos e roteiro com hardware real |
| | [PERFORMANCE](docs/development/PERFORMANCE.md) | Medições de desempenho |

## Licença

Código aberto sob a [licença MIT](LICENSE): pode usar, copiar, modificar e distribuir, inclusive para fins
comerciais, mantendo o aviso de copyright. O software é fornecido sem garantia.
