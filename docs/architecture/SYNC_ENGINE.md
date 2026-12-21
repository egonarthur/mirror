# Motor de sincronização

## Princípio

As pastas selecionadas no Mac definem o estado desejado no dispositivo. Uma exclusão no Mac se propaga ao espelho, sem guardar versões anteriores. Cada sincronização **lista a origem e o destino** dentro de um
escopo, compara metadados e executa o mínimo necessário. Eventos do FSEvents apenas dizem *onde*
olhar; nunca *o que* fazer. Por isso eventos perdidos, duplicados ou fora de ordem não causam
inconsistência: no pior caso, a reconciliação periódica corrige.

### Leitura incompleta

Se uma subpasta estiver ilegível, o Mirror preserva a última contagem completa e a estimativa de
espaço. Uma passagem parcial não encerra a revisão de uma pasta nem atualiza a hora da última
sincronização bem-sucedida. Quando uma tentativa incremental resolve uma pendência de leitura
após uma passagem incompleta, o serviço agenda uma nova varredura da pasta inteira.

O agendador seleciona as pastas disponíveis antes de limitar a consulta a 500 pendências.
Assim, itens de uma pasta pausada não impedem novas tentativas nas outras.

## Escopos

Um *job* = (pasta monitorada, conjunto de diretórios relativos, recursivo ou não, motivo).

| Origem do job | Escopo |
|---|---|
| Evento FSEvents em `dir` | `dir` não recursivo (recursivo se `MustScanSubDirs`, criação/renomeação de diretório ou evento na raiz) |
| Eventos descartados pelo kernel (`UserDropped`/`KernelDropped`) | pasta inteira |
| Inicialização, reconexão, despertar, mudança de configuração, reconciliação periódica, "Sincronizar agora" | pasta inteira |
| Nova tentativa de pendência | diretório pai do item pendente |

Escopos sujos por pasta são **coalescidos** (um ancestral recursivo absorve descendentes) e
disparados após uma janela de quietude de **2 s** (máximo **10 s** sob eventos contínuos). Uma pasta em
**alteração contínua** por vários minutos não é sincronizada enquanto muda: é conferida a cada 30 min e
sincronizada na conferência em que estiver parada há ≥ 5 min
([RELIABILITY.md](RELIABILITY.md#pasta-em-alteração-contínua-150-revista-na-162-d28)).

### Agrupamento de eventos

O índice de escopos guarda conjuntos de caminhos exatos e recursivos. Cada evento consulta seus
ancestrais até a raiz. Uma varredura não recursiva de uma pasta não cobre suas subpastas.
A ordenação final continua determinística. Acima de 5.000 escopos distintos, o serviço solicita
uma varredura completa. O agendador escolhe uma pasta por vez e prioriza varreduras completas,
eventos vencidos, novas tentativas e, por último, conferências de integridade.

## Pipeline por diretório

```
listar origem (lstat, sem seguir links) ──┐
listar destino (lstat)                    ├─► Planner.diff (função pura) ─► Executor
contexto: maiúsc./minúsc., formato, regras ┘
```

`Planner.diff` produz, para um diretório:
- `mkdir` para diretórios só na origem (e recursão);
- `copy` para arquivos/links só na origem; `update` quando tamanho ou mtime divergem;
- `fixMode` quando só as permissões divergem;
- `caseRename` quando o nome difere apenas em maiúsculas/normalização Unicode e o destino não diferencia;
- `replaceType` quando o tipo diverge (ex.: destino tem link onde a origem tem pasta);
- `renameDir` quando um diretório só-origem e um só-destino têm exatamente o mesmo conteúdo direto
  (renomeação de pasta → `rename` em vez de recópia);
- `delete` para itens só no destino (adiados, ver abaixo);
- `issue` para itens que não podem ser espelhados (nome incompatível, > 4 GiB em FAT32, colisão de nomes).

Itens **ignorados** (nunca copiados nem apagados no destino): padrões de exclusão do usuário,
itens de sistema de raiz de volume (`.Trashes`, `.fseventsd`, `.Spotlight-V100`,
`.DocumentRevisions-V100`, `.TemporaryItems`), arquivos AppleDouble `._*` no destino quando o formato
não tem xattrs nativos, e a pasta interna `.mirror`.

### Igualdade de arquivo

Iguais ⇔ mesmo tipo **e** mesmo tamanho **e** |mtime origem − mtime destino| < granularidade do destino:

| Formato | Granularidade |
|---|---|
| APFS | 1 µs (o app grava ns exatos) |
| HFS+ | 1 s |
| exFAT | 10 ms (medido) |
| FAT (msdos) | 2 s |
| outros | 2 s |

Hash não é usado no caminho quente. A auditoria de integridade (SHA-256) compara conteúdo sob demanda
e semanalmente, em baixa prioridade.

**Detecção dirigida por `ctime` (1.0.2).** Quando origem e destino são APFS ou HFS+, um arquivo "igual"
cujo `ctime` na origem é **posterior** ao `ctime` da cópia no destino é suspeito: algo tocou o arquivo
depois da cópia (programas podem restaurar `mtime`, mas não `ctime`). Suspeitos são comparados por
SHA-256 depois das cópias do job (limite de 2000 arquivos / 4 GiB por job; o resto fica para a próxima
reconciliação). Conteúdo igual → a data da cópia é regravada com o mesmo valor (atualiza o `ctime` do
destino e o suspeito deixa de ser suspeito); conteúdo diferente → recópia pelo caminho seguro. Arquivos
inalterados não são lidos. Em exFAT/FAT32 (sem `ctime` confiável) a detecção fica desligada e a
verificação semanal é a proteção.

## Cópia segura de um arquivo

1. `open` origem `O_RDONLY`; `fstat` → tamanho/mtime/inode de referência.
2. Se mtime < 2 s atrás → **adiar** ("aguardando o arquivo terminar de ser salvo"). Não há mais cópia
   "sem estabilidade" (1.0.2): um arquivo alterado o tempo todo continua pendente e a cópia anterior no
   destino permanece intacta. A nova tentativa é marcada para quando o arquivo completar 2 s sem mudar
   (1.0.3); o intervalo crescente (3 s … 30 min) vale só para arquivos que mudaram durante a cópia. Após 6 h a pendência passa a
   pedir atenção. Arquivos grandes (≥ 8 MiB) nessa situação só são relidos quando a tentativa vence,
   para não bloquear os demais.
3. Se o arquivo é *dataless* (iCloud/Dropbox não baixado) → **pendência**, sem materializar e sem apagar a cópia existente.
4. Criar `<raiz>/.mirror/tmp/<uuid>` com `O_EXCL`; `fcopyfile(DATA|XATTR)` com *callback* de progresso
   (cancelável). Falha de xattr não suportado → repete só com dados e registra aviso.
5. `fchmod` (modo da origem), `futimens` (mtime da origem, ns), confirmação de gravação:
   `F_BARRIERFSYNC` em APFS/HFS+; `F_FULLFSYNC` em exFAT/FAT32 (sem *journaling*, a barreira não ordena
   dados e `rename`). **Se a confirmação falhar, nada é instalado** (pendência `ioError`).
6. `fstat` origem de novo: se tamanho/mtime/**ctime** mudaram → descarta temporário, adia. Durante a
   transferência a origem é reconferida a cada 64 MiB; mudança interrompe a cópia na hora.
7. `lstat` do caminho da origem: se o inode mudou (renomeado/substituído) → descarta, re-planeja.
8. Verifica tamanho do temporário == tamanho de referência.
9. `DestinationGuard` (volume certo, caminho contido na área da associação, identidade do marcador) →
   `rename(tmp, final)` **atômico**. Onde o destino não pode existir ainda (modo raiz direta, clone de
   destino) a instalação usa `renameatx_np(RENAME_EXCL)`, que nunca substitui um item surgido no meio.
10. Falha em qualquer passo → temporário removido; cópia antiga intacta.

Ao fim de cada *job*: `F_FULLFSYNC` no volume (esvazia o cache do dispositivo).

## Exclusões adiadas e movimentações

Exclusões não são executadas durante a varredura. São acumuladas e, ao fim do escopo:
1. Arquivos grandes (≥ 8 MiB) a copiar são comparados com arquivos que serão excluídos
   (mesmo tamanho + mtime, correspondência única **e conteúdo idêntico por SHA-256**) → viram
   **`rename` no destino** (movimentação entre pastas sem recópia). Ler os dois arquivos custa menos que
   regravar; tamanho e data iguais sozinhos não provam que é o mesmo arquivo.
2. O restante é contado (arquivos, recursivamente) e passa pela **barreira de exclusão em massa**.
3. Exclusões aprovadas são executadas por remoção relativa a descritor (`openat`/`unlinkat`,
   `O_NOFOLLOW`), com cancelamento e sinal de progresso a cada item. Item já ausente = excluído.

## Ordem dentro de um job

1. Validar destino: montagem, `st_dev` e **token do marcador relido do dispositivo** (o número do
   dispositivo e o ponto de montagem podem ser herdados por outro disco). Em passadas completas,
   remover temporários órfãos.
2. Para cada diretório do escopo: listar, diff, executar cópias/mkdirs/renames; recursão.
3. Executar movimentações de arquivos grandes.
4. Identidade conferida de novo → barreira de exclusão em massa → exclusões.
5. Ajustar mtime dos diretórios alterados (pós-ordem).
6. `F_FULLFSYNC`; gravar estatísticas e logs.

Toda operação é **idempotente**: reexecutar após interrupção apenas encontra menos diferenças.

## Limitações conhecidas

- ACLs e flags BSD (ex.: `uchg`) **não** são copiados — garantem que o espelho continue gerenciável.
- Diretórios recebem `u+rwx` no destino para que o app possa mantê-los.
- Movimentação de arquivos pequenos entre pastas = cópia + exclusão (custo baixo).
- Hard links da origem viram arquivos independentes no destino.
- Itens excluídos por padrão do usuário **não** são apagados do destino se já existirem lá. O motor
  ignora qualquer escopo dentro de uma área excluída, venha de onde vier.
- Outro volume montado dentro de uma pasta de origem não é espelhado (não se atravessa `st_dev`).
- Igualdade por tamanho + data: em APFS/HFS+ um conteúdo alterado que preserve ambos é achado pela
  detecção por `ctime` na reconciliação seguinte; em exFAT/FAT32, só pela verificação de integridade
  (semanal, por pasta, retomável).
- Gravação por `mmap` pode atrasar a atualização de `mtime`/`ctime` até o sistema descarregar a página.
- FAT32 guarda hora local: diferença de exatamente 1 h com mesmo tamanho é tratada como igual
  (mudança de horário de verão).
