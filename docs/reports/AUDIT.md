# Auditoria (Etapa 8)

Revisão completa do código após as etapas 2–7, com foco em: segurança dos dados, estados
verdadeiros, recuperação automática, concorrência e limites de recursos. Cada defeito encontrado foi
corrigido e, quando testável sem hardware, coberto por um teste automatizado.

## Verificações de política

| Regra | Como foi verificada | Resultado |
|---|---|---|
| 100% offline | `grep` por `URLSession`, `Network`, `NWConnection`, `CFSocket`, `http`, `socket(` em `sources/` | Nenhum uso de rede |
| Nunca escrever na origem | Toda escrita passa por `DestinationOps`, que só recebe `DestinationContext`; a origem só é aberta com `O_RDONLY`; teste "origem idêntica byte a byte após clonagem" (hash + metadados + flags) | OK |
| Destino confinado | `DestinationGuard` (mesmo `st_dev` + `realpath` dentro da raiz) antes de toda operação; remoção relativa a descritor com `O_NOFOLLOW`; teste com link no destino apontando para fora | OK |
| Ilegível ≠ apagado | `DirListing.complete == false` nunca gera exclusões; teste reproduzindo a falha do openrsync (subpasta `chmod 000`) | OK |
| Exclusões em massa | `MassDeletionGuard` antes de qualquer exclusão; testes de retenção, liberação e não-interferência | OK |
| Identidade do destino | UUID + token do marcador; teste de impostor com o mesmo nome em imagem de disco | OK |
| Cópia atômica | temporário em `.mirror/tmp` + `F_BARRIERFSYNC` + `rename(2)`; teste de cancelamento no meio de 80 MB | OK |
| UI sem E/S | `sources/mirror` só chama `MirrorService` (fila `control`) e `MirrorStore` | OK |
| Avisos de compilação | Swift 6, concorrência estrita | Zero avisos (app e testes) |

## Defeitos encontrados e corrigidos

| # | Defeito | Impacto | Correção | Teste |
|---|---|---|---|---|
| A1 | Se o sistema dormisse e a notificação de "acordou" não chegasse, o serviço ficava preso em "repouso" | Espelho parado indefinidamente | `sleepingSince`; o monitor de saúde sai do repouso se o relógio avançou sem evento de acordar | sem teste automatizado (depende de repouso real) — procedimento M3 |
| A2 | Item estranho (arquivo/link) ocupando o nome da pasta no dispositivo era tratado como perda do dispositivo | Estado falso "dispositivo indisponível" e todas as pastas paradas | `Abort.folderBlocked` → pendência só daquela pasta | "Item estranho ocupando o nome da pasta…" |
| A3 | Estatísticas de "varredura completa" só eram gravadas quando a passada terminava sem pendências | Contadores desatualizados na interface | `fullScan` sempre marcado em passadas completas | coberto indiretamente pelos testes funcionais |
| A4 | Consultas de pendências sem limite | Memória e tempo da interface com dezenas de milhares de pendências | `issues(limit:)`, `issueCounts()`, `dueIssues(limit:)`, índice `issues_retry` | "Consultas de pendências limitadas…" |
| A5 | Pendência dentro de pasta que deixou de existir era repetida para sempre | Laço de novas tentativas consumindo CPU | `vanishedScopes` resolve pendências cujo escopo sumiu | "Pendência dentro de pasta que deixou de existir…" |
| A6 | Pendência que continuava vencida após nova tentativa podia ser reescolhida imediatamente | Laço quente de repetição | `postponeIssue` garante progresso (avança tentativa e próxima data) | "Pendência adiada avança tentativa…" |
| A7 | Escolha da próxima pasta suja favorecia sempre a primeira da lista | Pastas no fim da lista podiam esperar indefinidamente sob escrita contínua | escolhe a pasta suja há mais tempo | sem teste automatizado dedicado (revisão de código) |

## Riscos residuais (aceitos e documentados)

- **Custo da durabilidade por arquivo.** Cada cópia faz `F_BARRIERFSYNC` antes do `rename`. Medido
  (ver PERFORMANCE.md): ~0,7 ms/arquivo no SSD interno e ~9 ms/arquivo em imagem de disco. Remover a
  barreira aumentaria muito a velocidade com milhares de arquivos pequenos, mas, numa queda de energia
  ou remoção física, um arquivo poderia ficar com nome e tamanho corretos e conteúdo não gravado — e a
  comparação por tamanho+data não o recopiaria. Decisão: manter a barreira (segurança > velocidade).
- **Cópias em imagens de disco** são mais lentas que em dispositivos reais por causa da camada extra;
  os números de desempenho deixam isso explícito.
- **Hardware físico** (remoção de cabo, ejeção pelo Finder, repouso real, login) não foi testado
  automaticamente; ver procedimentos M1–M9 e VALIDATION.md.
- **Assinatura ad hoc.** Sem Developer ID/notarização, o Gatekeeper pede confirmação na primeira
  abertura (ver README).
