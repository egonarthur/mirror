# Desempenho — resultados medidos

A [refatoração de 21/12/2026](REFATORACAO-2026-12-21.md) compara duas compilações locais em release. O relatório cobre agrupamento de eventos, SQLite, custo da interface e cópia de arquivos em imagens APFS.

Somente números medidos de fato; o que foi estimado está marcado como tal. As seções seguem a ordem em
que as medições foram feitas (1.0.0 → 1.5.1). Os benchmarks completos foram refeitos pela última vez na
1.5.1.

**Referência atual (1.5.1, imagem APFS):** 100 mil arquivos pequenos — primeira cópia ≈21 min, varredura
sem mudanças ≈4 s, 1% alterado ≈15 s; 10 mil arquivos ≈100–120 s; arquivo de 3 GiB a 283 MB/s com memória
constante; app em segundo plano ≈1% de CPU sob carga contínua com a janela fechada.

**Não medido:** dispositivo USB real (só imagens de disco) e a janela visível na tela.

**Ambiente:** Mac Apple Silicon, macOS 26 (Darwin 25.4), build release (`-c release`).
Origem: diretório temporário no SSD interno. Destino: **imagem de disco APFS** (`hdiutil`) montada
localmente — não um dispositivo USB real. Como reproduzir:
`MIRROR_BENCH=1 MIRROR_BENCH_OUT=resultado.txt scripts/test.sh -c release --filter Benchmarks`.

## Muitos arquivos pequenos (~25–230 bytes cada, em 100 × 7 subpastas)

| Arquivos | Primeira cópia | Taxa | CPU | Varredura sem mudanças | Incremental (1% alterado) | Memória (RSS) |
|---:|---:|---:|---:|---:|---:|---:|
| 1.000 | 9,60 s | 104 arq/s | 0,85 s | 0,05 s | 0,56 s | 17–18 MB |
| 10.000 | 126,10 s | 79 arq/s | 6,39 s | 0,34 s | 1,30 s | 14–18 MB |
| 100.000 | 1.376,44 s (~23 min) | 73 arq/s | 69,09 s | 5,86 s | 22,90 s | 10–26 MB |

Uma execução anterior (mesmo ambiente) deu 10,12 s para 1.000 e 112,55 s para 10.000 arquivos — a
variação entre execuções é de ~10%.

## Arquivo grande

| Tamanho | Tempo | Vazão | Memória (RSS antes → pico) |
|---:|---:|---:|---:|
| 3,0 GiB | 19,0 s | 162 MB/s | 32 → 35 MB |

## Interpretação

- **Memória** fica entre 10 e 35 MB no motor em todos os cenários, inclusive com 100 mil arquivos —
  a varredura é por diretório e não mantém a árvore inteira na memória.
- **CPU** é baixa: a primeira cópia de 100 mil arquivos usou 69 s de CPU em 23 min (~5%).
- **A primeira cópia de muitos arquivos pequenos é limitada pela durabilidade por arquivo**, não pela CPU.
  Cada arquivo recebe `F_BARRIERFSYNC` antes do `rename` atômico. Medição isolada com 500 arquivos
  pequenos:

  | Destino | Sem barreira | Com `F_BARRIERFSYNC` por arquivo |
  |---|---:|---:|
  | Imagem de disco APFS | 0,44 s | 4,82 s (~9 ms/arquivo) |
  | SSD interno (APFS) | 0,18 s | 0,52 s (~0,7 ms/arquivo) |

  A imagem de disco amplifica muito esse custo; num dispositivo externo real o resultado deve ficar
  entre os dois, mas **isso não foi medido** (não havia dispositivo de teste disponível; o SSD com
  dados do usuário não foi usado).
- A barreira foi mantida deliberadamente: sem ela, uma queda de energia ou remoção física poderia
  deixar um arquivo com nome, tamanho e data corretos e conteúdo não gravado, que a comparação por
  tamanho+data nunca recopiaria.
- **Operação contínua** (após a primeira cópia) é rápida: verificar 100 mil arquivos sem mudanças levou
  5,9 s; atualizar 1% deles (1.000 arquivos) levou 22,9 s.
- Arquivos grandes: 162 MB/s para a imagem de disco, com memória constante (cópia em blocos pelo
  `fcopyfile`).

## Aplicativo em repouso

`build/Mirror.app` aberto, sem atividade: ~41 MB de memória, 0,0% de CPU, 3 threads. Tamanho do
pacote: 3,4 MB.

## Estabilidade em uso contínuo (1.0.1)

Teste de resistência `SoakTests` (`MIRROR_SOAK=<min> scripts/test.sh --disk --filter Soak`): serviço real,
destino em imagem APFS, ~10 alterações/s num conjunto limitado de 300 arquivos, repouso simulado a cada
2 min e desconexão/reconexão a cada 3 min. Medido no processo de teste (serviço completo, sem interface).

**Execução de 20 min (≈11 mil alterações, 6 desconexões, 9 repousos):**

| Medida | Início | Fim | Observação |
|---|---|---|---|
| Memória (RSS) | 19,4 MB | 15,7 MB | oscilou entre 13,5 e 19,4 MB, sem tendência de alta |
| Threads | 6 | 5 | entre 5 e 6 |
| Descritores abertos | 22 | 36 | **+2 por reconexão**: vazamento no código auxiliar *do teste* (`DiskImage.run`), não no app — ver abaixo |
| Banco local (arquivo + WAL) | 0,45 MB | 6,3 MB | oscila com os *checkpoints*; cresce com o histórico (limitado por retenção e teto de linhas) |
| Conteúdo ao final | — | idêntico (SHA-256) | |

Diagnóstico do crescimento de descritores: uma sonda isolada mediu +1 descritor por execução do
`hdiutil` pelo auxiliar de testes (o lado de escrita do `Pipe` não era fechado) e **0** para enumeração
de volumes, leitura do marcador e limpeza de temporários do app. Corrigido o auxiliar, a sonda passou a
medir 0. Nova execução de 10 min após a correção (≈5.500 alterações, 3 desconexões, 5 repousos):

| Medida | Início | Fim | Observação |
|---|---|---|---|
| Memória (RSS) | 22,5 MB | 15,1 MB | entre 12,8 e 22,5 MB, sem tendência de alta |
| Threads | 9 (início da cópia) | 6 | 5–6 em regime |
| Descritores abertos | 20 | 20 | **constante** em todas as amostras |
| Banco local | 0,3 MB | 3,3 MB | oscila com os *checkpoints* |
| Conteúdo ao final | — | idêntico (SHA-256) | |

Limite desta medição: 30 minutos somados não substituem os 7 dias do procedimento M9.

Sob alterações contínuas o estado passa a maior parte do tempo em "Preparando sincronização": é o estado
verdadeiro (há trabalho pendente a cada poucos segundos), não um travamento.

Os benchmarks de cópia (tabelas acima) **não foram medidos novamente** para a 1.0.1. Mudanças que podem
afetá-los: movimentação de arquivo grande agora lê origem e cópia (SHA-256) antes de mover; exFAT/FAT32
usam descarga completa por arquivo (mais lenta que a barreira). APFS/HFS+ não mudaram.

## Custos introduzidos na 1.0.2 (estimados, não medidos em benchmark)

Os benchmarks de cópia acima **não** foram refeitos na 1.0.2. Mudanças com custo:

- **Reconferência da origem a cada 64 MiB** durante a cópia: um `fstat` por 64 MiB — desprezível.
- **Detecção por `ctime`**: zero leitura para arquivos inalterados (só compara metadados já obtidos na
  listagem). Só suspeitos (arquivo tocado após a cópia sem mudar tamanho/data) são lidos por SHA-256 nos
  dois lados; limite de 2000 arquivos / 4 GiB por job. Caso comum: zero suspeitos.
- **Verificação de integridade por pasta**: mesma leitura completa de antes (uma vez por semana por pasta),
  agora interrompível a qualquer momento e retomada pelo caminho; grava o progresso a cada 30 s
  (uma linha no banco).
- **Portão de dispositivo**: uma troca de fila por consulta de volume/marcador — desprezível.

## 1.0.3 — medições (2026-12-10)

### Benchmarks de cópia (mesmos cenários, `-c release`, imagem APFS)

| Cenário | Antes (1.0.0) | 1.0.3 |
|---|---:|---:|
| 1.000 arquivos — primeira cópia | 9,60 s | 10,65 s |
| 10.000 arquivos — primeira cópia | 126,10 s | 126,42 s |
| 100.000 arquivos — primeira cópia | 1.376,44 s | 1.261,26 s (CPU 68,7 s) |
| 100.000 — varredura sem mudanças | 5,86 s | 4,81 s |
| 100.000 — incremental 1% | 22,90 s | 15,59 s |
| Arquivo de 3,0 GiB | 162 MB/s | 276 MB/s |

Diferenças dentro da variação entre execuções já registrada (~10%), exceto o arquivo grande; o caminho de
cópia não mudou, então a diferença é atribuída à imagem de disco, não ao código.

### Uso contínuo, 20 min (mesmo cenário da 1.0.1)

≈11 mil alterações, desconexões a cada 3 min, repouso a cada 2 min: memória 21,6 → 14,9 MB (entre 12,3 e
21,6, sem tendência de alta), descritores 20 (constante; 21–22 momentaneamente durante cópias), threads 5–8,
banco 0,35–7,3 MB oscilando com os *checkpoints*; conteúdo final idêntico (SHA-256).

### Aplicativo real em segundo plano

`build/Mirror.app` aberto com pasta pessoal isolada (`CFFIXED_USER_HOME`), origem temporária e destino
em imagem APFS — sem tocar na configuração real. Carga: ~10 alterações/s por 120 s em 300 arquivos.

| Situação | 1.0.2 | 1.0.3 |
|---|---|---|
| Em repouso (sem alterações), qualquer estado da janela | 0,00–0,4% CPU | 0,00–0,2% CPU |
| Memória (RSS) | 22–87 MB | 15–77 MB |
| Threads | 6–7 | 6–8 |
| CPU da thread de interface sob carga, janela fechada/ocultada | 0,4–18 s em 120 s (muito variável) | **0,10–0,15 s** (4 execuções) |
| CPU total do app sob carga, janela fechada/ocultada | 1,2–20 s em 120 s | **1,06–1,23 s** (≈0,9%) |
| Convergência após a carga | **não convergiu** em 4 de 5 execuções com espera longa (300–450 s; até 134 arquivos desatualizados) | **≤ 15 s** em todas as 10 execuções finais |

A variação da 1.0.2 vinha principalmente do ícone da barra de menus, redesenhado a cada troca entre
"Sincronizando" e "Tudo sincronizado" (várias por segundo sob carga) e da interface oculta recalculada a
cada mudança de estado. Na 1.0.3, sem janela visível, só o ícone é atualizado, no máximo a cada 2 s.

**Não medido:** janela aberta e efetivamente visível na tela. O macOS não deixa outro processo trazer uma
janela para a frente enquanto o usuário usa o Mac; nas execuções "aberta" a janela ficou coberta (o
próprio app registrou "interface not visible"). Ver M11 em HOMOLOGACAO.md. Minimizada: não medida
(exige permissão de Acessibilidade); usa o mesmo caminho de ocultada/coberta.

Serviço isolado (`interfaceCost`, 4.000 arquivos + 400 MB): 70 atualizações de estado com interface
visível contra 19 sem interface; custo de montar um estado: 0,04 ms.

## 1.0.4 — custo da conferência de identidade (D21)

A identidade do dispositivo passou a ser conferida antes de cada substituição, movimento e exclusão:
- o que a conferência faz: 4 `lstat`, a leitura de `volume.json` e a decodificação JSON;
- medido: ≈20 µs por operação (10 mil repetições, SSD interno, marcador no cache do sistema);
- impacto estimado: ≈2 s numa primeira cópia de 100 mil arquivos (≈1.261 s medidos na 1.0.3),
  abaixo de 0,2%.

Os benchmarks completos não foram repetidos.


## 1.3.1 — atualizações com a janela fechada

Em imagens APFS descartáveis, `MIRROR_BENCH=1 scripts/test.sh --disk --filter interfaceCost`
mediu 1,9 estados publicados por segundo com a interface visível e 0,5 com a janela fechada.
O teste passou no limite de menos de uma atualização por segundo com a janela fechada.
A medição é do serviço em teste durante uma primeira cópia, sem a interface SwiftUI em execução.

## 1.5.1 — uso contínuo com alteração contínua (2026-12-17)

`MIRROR_SOAK=20`, mesmo cenário da 1.0.1, com os limites de alteração contínua dez vezes menores
(reconhecimento em ~1 min, calma de 12 s, conferência a cada 2 min): ≈11 mil alterações, desconexões a cada
3 min, repouso a cada 2 min.

| Medida | Resultado |
|---|---|
| Alteração contínua | reconhecida em < 30 s e mantida até o fim da carga |
| Sincronizações durante a retenção | 10 (uma a cada 2 min, como previsto) |
| Memória (RSS) | 15,1–19,3 MB em regime (24,4 MB na primeira cópia), sem tendência de alta |
| Threads | 4–6 |
| Descritores abertos | 20, constante em todas as amostras |
| Banco local | 1,0–5,1 MB, oscilando com os *checkpoints* |
| Conteúdo ao final | idêntico (SHA-256) |

Uma execução anterior, com os limites reais, mediu 8,8–11,8 MB: nela a pasta ficou segurada sem
sincronizar dos 4,5 min até o fim, então a memória menor não é comparável.

## 1.5.1 — benchmarks completos (2026-12-17)

`MIRROR_BENCH=1 scripts/test.sh --disk -c release --filter Benchmarks`, mesmo ambiente das medições
anteriores (destino em imagem APFS).

| Cenário | 1.0.3 | 1.5.1 |
|---|---:|---:|
| 1.000 arquivos — primeira cópia | 10,65 s | 9,33 s (8,92 s ao repetir) |
| 10.000 arquivos — primeira cópia | 126,42 s | 98,9–122,1 s em 4 repetições (ver abaixo) |
| 100.000 arquivos — primeira cópia | 1.261,26 s (CPU 68,7 s) | 1.270,34 s (CPU 52,9 s) |
| 100.000 — varredura sem mudanças | 4,81 s | 4,28 s |
| 100.000 — incremental 1% | 15,59 s | 14,94 s |
| Arquivo de 3,0 GiB | 276 MB/s | 283 MB/s (memória +2 MB durante a cópia) |
| Estados publicados, janela visível / fechada | 1,9 / 0,5 por s (1.3.1) | 1,9 / 0,5 por s; 0,11 / 0,07 ms cada |

**10 mil arquivos.** Na bateria completa a primeira cópia levou 171,30 s (58 arquivos/s, ≈17 ms por arquivo),
fora da variação de ~10% e mais lenta que 1 mil e 100 mil arquivos com o mesmo código. Repetido sozinho
(`MIRROR_BENCH_FILES=10000`, 3 vezes: 108,34 s, 117,79 s, 122,14 s) e na mesma ordem da bateria
(`MIRROR_BENCH_FILES=1000,10000`: 98,94 s), não se reproduziu. Como o custo é dominado pela confirmação de
gravação por arquivo, a hipótese é disco do Mac mais ocupado naquele momento; a causa não foi identificada.
Valor registrado: o intervalo das repetições.

**Memória.** Nestas linhas o RSS é do processo de teste inteiro, acumulado entre os casos, e não só do motor:
não é comparável às tabelas de memória anteriores.
