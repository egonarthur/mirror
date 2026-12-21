# Modelo de dados

Tudo o que o Mirror guarda, onde e em que formato. Estado da versão 1.5.0. Campos marcados com uma
versão são opcionais e ausentes em arquivos gravados antes dela.

## Configuração — `~/Library/Application Support/Mirror/config.json`

Gravação atômica (arquivo temporário + `rename`). Versionado (`version`).

```json
{
  "version": 1,
  "destination": {
    "volumeUUID": "00000000-…",          // null se o formato não oferecer
    "token": "6F1C…",                    // aleatório, também gravado no volume
    "volumeName": "SSD Externo",                // só exibição
    "totalCapacity": 512110190592,
    "fileSystem": "apfs",
    "rootName": "Mirror",
    "defaultFolder": "Backup Mac"          // 1.0.5, opcional: pasta padrão das novas cópias ("" = raiz)
  },
  "folders": [{
    "id": "UUID", "sourcePath": "/Users/u/Documents", "sourceInode": 1234,
    "destinationName": "Documents", "exclusions": ["node_modules", "*.tmp"],
    "isPaused": false, "addedAt": "2026-12-09T…",
    "destinationPath": "Backup Mac/Documents", // 1.0.5, opcional: relativo à raiz do volume
    "destinationStamp": "1234:1765…",          // 1.0.5, opcional: inode:criação(ns) da pasta de destino
    "awaitingAuthorization": true,             // 1.0.6, opcional: ainda não autorizada no dispositivo atual
    "mirrorsVolumeRoot": true                  // 1.2.0, opcional: modo raiz direta (SECURITY §4)
  }],
  "massDeletion": { "enabled": true, "maxFiles": 1000, "maxFraction": 0.5, "minimumMirrorSize": 20 },
  "foldersUnderReview": ["UUID"]         // 1.0.2, opcional — ver abaixo
}
```

Cópia de segurança `config.json.bak` a cada gravação. Arquivo ilegível (1.0.2): é preservado como
`config.unreadable-<data>.json` (nunca apagado), a cópia de segurança é restaurada e todas as pastas
entram em `foldersUnderReview`: enquanto uma pasta estiver em revisão, **qualquer** exclusão nela espera
confirmação. A revisão termina sozinha após uma passada completa sem nada a excluir, ou quando o usuário
confirma as exclusões. Sem cópia de segurança, o app volta à configuração inicial (nada é apagado:
sem destino configurado não há sincronização).

## Marcador no volume — `<volume>/<rootName>/.mirror/volume.json`

```json
{ "app": "Mirror", "formatVersion": 1, "token": "6F1C…", "createdAt": "…",
  "folders": [{ "id": "UUID", "destinationName": "Documents", "sourcePath": "/Users/u/Documents" }] }
```
Permite reconhecer o espelho após reinstalação (oferece reutilizar, com consentimento). Lista só as
associações autorizadas neste dispositivo (1.0.6). Cada entrada pode ter `destinationPath`,
`destinationStamp` (1.0.5) e `mirrorsVolumeRoot` (1.2.0), com os mesmos significados da configuração, para
que um dispositivo usado de novo depois de outro reconheça os destinos escolhidos. Gravado de forma
atômica (`volume.json.partial` + `F_FULLFSYNC` + `rename`).

### Registro do modo raiz direta — `<volume>/<rootName>/.mirror/root-<id>.json` (1.2.0)

Cabeçalho `{ "version": 1, "folderID", "token", "sourcePath" }` e, em `root-<id>.json.items/`, um arquivo
por item de primeiro nível criado pelo Mirror: `{ "name", "current", "pending" }`, em que `current` é a
identidade instalada (inode + criação + tipo) e `pending` a identidade de uma instalação ainda não
confirmada. Qualquer divergência (outra associação, outro token, item inválido) bloqueia o trabalho; o
registro nunca amplia a autorização (SECURITY §4).

### Compatibilidade com a 1.0.4
Sem `destinationPath`, a pasta fica em `<rootName>/<destinationName>`, exatamente como antes. Uma pasta
criada um nível dentro de `Mirror` continua gravada nesse formato antigo. Nenhum arquivo é movido,
renomeado ou recopiado na atualização. Na primeira passada, a identidade da pasta existente é apenas
registrada.

## Preferências — UserDefaults

| Chave | Padrão |
|---|---|
| `reconcileIntervalMinutes` | 60 |
| `notificationsEnabled` | true |
| `activityRetentionDays` | 90 |
| `appearance` | `system` |
| `paused` | false |
| `weeklyIntegrityAudit` | true |
| `lastIntegrityAudit` | — (data da última verificação global, anterior à verificação por pasta) |

Domínio `local.mirror.Mirror` (`~/Library/Preferences/local.mirror.Mirror.plist`). Abertura no login: estado lido de `SMAppService.mainApp.status` (fonte da verdade é o sistema).

## SQLite — `~/Library/Application Support/Mirror/mirror.sqlite` (WAL)

```sql
activity(id INTEGER PK, ts REAL, kind TEXT, result TEXT, folder_id TEXT, folder_name TEXT,
         file_name TEXT, rel_path TEXT, src_path TEXT, dst_path TEXT, size INTEGER,
         message TEXT, attempts INTEGER, duration_ms INTEGER)
techlog(id INTEGER PK, ts REAL, level TEXT, category TEXT, message TEXT)
issues(folder_id TEXT, rel_path TEXT, kind TEXT, message TEXT, errno INTEGER, attempts INTEGER,
       first_seen REAL, last_attempt REAL, next_retry REAL, PRIMARY KEY(folder_id, rel_path))
folder_stats(folder_id TEXT PK, last_success REAL, file_count INTEGER, total_bytes INTEGER,
             initial_done INTEGER)
meta(key TEXT PK, value TEXT)
```

`activity.kind`: `copied, updated, deleted, moved, renamed, dirCreated, dirDeleted, metadata,
deviceConnected, deviceDisconnected, syncStarted, syncCompleted, syncResumed, waiting, failed,
issueResolved, deletionHeld, deletionConfirmed, integrity, info`.
`activity.result`: `started, completed, interrupted, failed, info`.

Retenção: atividade 90 dias (configurável) e teto de 500 mil linhas; log técnico 30 dias e teto de
200 mil. Aplicada na inicialização e a cada 24 h. Inserções em lote (transação a cada 0,5 s).

Integridade do banco: `PRAGMA quick_check` na abertura. Se o arquivo não abre ou falha na verificação,
ele (e `-wal`/`-shm`) é renomeado para `mirror.unreadable-<data>.sqlite` — nunca apagado — e um banco
novo é criado. Histórico e pendências recomeçam vazios; pendências reais reaparecem na primeira
reconciliação completa. Pastas já configuradas não voltam a "primeira cópia" (1.0.2). O que se perde
com o banco: histórico, log técnico, contagens de pendências e o progresso da verificação de integridade
— nada disso decide exclusões. Configuração, identidade do destino e associação origem→destino ficam
em `config.json` e no marcador do volume, não no banco. Consequência de encerramento abrupto: até 0,5 s de registros ainda não gravados
podem faltar (operações feitas sem registro; nunca registro de operação não feita).

### Tabela `meta` (chave → texto)

| Chave | Conteúdo |
|---|---|
| `schema` | versão do esquema (`1`) |
| `audit.progress.<pasta>` | 1.0.2: progresso da verificação de integridade em curso (último caminho concluído, contagens), gravado a cada 30 s |
| `audit.done.<pasta>` | 1.0.2: data da última verificação completa daquela pasta |
| `storage.estimate.<pasta>` | 1.0.5: tamanho estimado da origem, calculado ao adicionar |
| `storage.allocated.<pasta>` | 1.0.5: espaço estimado da cópia (tamanhos arredondados à unidade de alocação), da última passada completa sem falhas |
| `storage.copied.<pasta>` | 1.0.6: bytes já gravados por uma primeira cópia ainda não concluída; apagado quando `storage.allocated` passa a existir |

Nenhuma dessas chaves exige varredura extra.

## Estado só em memória

- Pedido de verificação manual e o sinal de "ceder vez" da verificação a eventos.
- Escopos sujos por pasta e o contador de eventos do `ChurnMonitor` (alteração contínua, D28): perdê-los
  num reinício só provoca a reconciliação completa da abertura.
- Contexto validado do destino inclui o token do marcador lido na validação, reconferido no dispositivo a
  cada trabalho.

### Consultas e exportação

O serviço reutiliza os dados da última leitura de estatísticas, estimativas de espaço e pendências.
A fila de acesso ao SQLite invalida esses dados quando a tabela correspondente muda. O progresso
da transferência, a disponibilidade do dispositivo e os prazos são calculados a cada atualização.

Ao reconciliar pendências, o motor usa os registros lidos no início do trabalho. A limpeza em lote
confere o instante e o número da última tentativa antes de excluir cada linha. Se a transação falhar,
nenhuma resolução daquele lote é anunciada.

A exportação pela interface usa uma conexão de leitura separada, preserva os filtros e a ordem
cronológica e escreve blocos de aproximadamente 64 KiB. O temporário fica ao lado do arquivo
escolhido e só o substitui quando a gravação termina. Não houve mudança de esquema.
