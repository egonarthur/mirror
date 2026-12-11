# Segurança e integridade

Ordem de prioridade: **integridade da origem > integridade do destino fora da raiz > integridade do
espelho > disponibilidade > velocidade**.

## 1. Origem é somente leitura

- A origem só é aberta com `O_RDONLY`, listada e lida com `lstat`. Nenhuma chamada de escrita,
  `chmod`, `rename`, `unlink` ou `setxattr` recebe um caminho de origem.
- As operações de `DestinationOps` recebem caminhos do destino e os validam com `DestinationGuard`
  contra o contexto da associação (`managedPath`) e a área interna autorizada. A API usa caminhos
  absolutos; a proteção vem dessas guardas, e não de uma restrição de tipos a caminhos relativos.
- Testes verificam por hash e `stat` que a origem fica idêntica após todos os cenários.

## 2. Destino confinado

- O app só escreve na pasta de cada associação e na área de controle `Mirror/.mirror` (1.0.5).
  Por padrão as pastas ficam em `Mirror/<nome>`; o usuário pode escolher a raiz do dispositivo ou
  outra pasta. Cada trabalho usa um contexto restrito à sua própria pasta (`managedPath`): mesmo um
  erro de planejamento não alcança outra associação nem arquivos do usuário.
- Destinos recusados: a raiz inteira, a pasta `Mirror` em si, `.mirror`, pastas ocultas ou de sistema,
  destino igual, dentro ou contendo o de outra associação (comparação sem maiúsculas e com
  normalização Unicode), caminho que passe por link, nome que o formato não aceita. Conferido ao
  configurar e de novo no início de cada trabalho (`ManagedFolder.locate`, `verifyManagedArea`).
- Dispositivo novo (1.0.6): escolher um dispositivo não copia nenhuma pasta para ele. Cada pasta
  espera autorização ali (destino escolhido pelo usuário). Dispositivos conectados para outras
  finalidades nunca são lidos para escrita nem alterados.
- Pasta de destino com arquivos: nunca adotada sem consentimento. Por padrão sugere-se uma subpasta
  exclusiva. Com consentimento, a associação entra em revisão: **toda** exclusão nela espera
  confirmação.
- Pasta de destino substituída fora do app (identidade `inode:criação` diferente, com conteúdo): nada é
  feito nela até o usuário decidir.
- `DestinationGuard`, **antes de cada operação**:
  - `lstat` do diretório pai → `st_dev` == dispositivo validado no momento da montagem
    (impede escrever no disco interno caso `/Volumes/SSD` deixe de ser um ponto de montagem);
  - `realpath` do pai começa com `realpath` da pasta da associação (impede escapes por links
    simbólicos criados manualmente no destino); a própria pasta da associação nunca é apagada nem
    movida;
  - nunca cria a raiz do volume nem o ponto de montagem; diretórios são criados com `mkdir` simples,
    um nível por vez, sob pai já verificado.
- Links simbólicos são copiados como links (não seguidos). No destino, um link encontrado onde
  deveria haver pasta é removido (o link, não o alvo) e substituído.
- A raiz gerenciada só é adotada se contiver `.mirror/volume.json` com o token deste app. Uma pasta
  `Mirror` alheia nunca é adotada; o app usa outro nome (`Mirror 2`).
- Pasta de espelho existente e não registrada **nunca** é adotada sem consentimento explícito.
- Remover uma pasta da lista **não** apaga sua cópia. Mudar o destino **não** move nem apaga a cópia
  anterior.

## 3. Identidade do dispositivo

Aceito automaticamente apenas se:
1. UUID do volume == UUID salvo **e** token em `.mirror/volume.json` == token salvo; ou
2. volume sem UUID: token igual **e** capacidade total igual.

Depois de aceito, a identidade é **reconferida no próprio dispositivo** (token do marcador) no início
de cada trabalho, antes da fase de exclusões e antes de cada reparo da verificação de integridade:
`st_dev` e o ponto de montagem podem ser herdados por outro disco conectado em seguida com o mesmo nome.

Casos de não-aceitação (sem nenhuma operação destrutiva):
| Situação | Comportamento |
|---|---|
| Mesmo nome, UUID diferente | Ignorado como destino. |
| UUID igual, marcador ausente | "Atenção": pede confirmação para recriar o espelho (não destrutivo). |
| UUID igual, token diferente | Crítico: "Este dispositivo contém um espelho de outra instalação". Nada é feito. |
| Somente leitura | "Atenção": dispositivo protegido contra gravação. |

## 4. Validação de pastas de origem

Rejeitadas: `/`, raiz de qualquer volume, pastas de sistema (`/System`, `/Library`, `/usr`, `/bin`,
`/sbin`, `/private`, `/Applications`), pastas no próprio volume de destino, pastas que contenham ou
estejam contidas em outra pasta monitorada, links simbólicos como raiz. Pastas com o mesmo nome
recebem nomes distintos no destino (`Projetos`, `Projetos (2)`).

## 5. Exclusões nunca vêm de falha

| Situação na origem | Comportamento |
|---|---|
| Raiz ausente ou ilegível | Pasta fica "origem indisponível"; **zero** operações. |
| Subdiretório ilegível (EACCES/EPERM/EIO) | Subárvore marcada como desconhecida; nada abaixo dela é apagado; pendência registrada. |
| Raiz substituída (inode diferente) | Tratada como indisponível até confirmação. |
| Arquivo *dataless* (não baixado) | Pendência; cópia existente preservada; nunca força download. |
| Arquivo some durante cópia | Re-planejado; nada apagado nesse momento. |
| Volume de origem desmontado | Pasta indisponível. |

## 6. Barreira de exclusão em massa

Exclusões de um job são retidas e exigem confirmação se **qualquer** condição valer:
- mais de **1.000** arquivos, ou
- mais de **50%** dos arquivos do espelho da pasta, quando o espelho tem ≥ **20** arquivos.

Limiar configurável (Ajustes). Ao reter: estado "Atenção", notificação com a quantidade e a pasta,
botões **Confirmar exclusões** e **Manter cópias** (pausa a pasta). Exclusões cotidianas não passam
por confirmação.

## 7. Transferências

Ver [SYNC_ENGINE.md](SYNC_ENGINE.md#cópia-segura-de-um-arquivo): temporário no mesmo volume,
verificação de estabilidade da origem, tamanho, `F_BARRIERFSYNC`, `rename(2)` atômico. Uma cópia
íntegra nunca é substituída por uma incompleta. Temporários órfãos são removidos na inicialização
(somente dentro de `.mirror/tmp`).

## 8. Permissões e privacidade

- App **não** sandbox, **não** pede privilégio de administrador nem Acesso Total ao Disco.
- Pastas escolhidas no seletor nativo. Pastas protegidas pelo TCC (Mesa, Documentos, Transferências)
  e volumes removíveis geram o aviso padrão do macOS na primeira vez.
- Assinatura *ad-hoc*: o TCC associa a permissão à assinatura; **cada recompilação** pode pedir a
  permissão de novo. Documentado em `BUILD.md`.
- Nenhum conteúdo de arquivo é registrado em log. Nenhuma rede.
- O executável distribuído não carrega caminhos da máquina de compilação: `build-app.sh` remove o mapa
  de depuração (`strip -S`) antes de assinar (1.0.6). Os DMGs 1.0.4 e 1.0.5 foram gerados antes disso e
  contêm esses caminhos; não devem ser distribuídos.
- O repositório não versiona dados reais nem segredos (`.gitignore`): configuração, banco, logs,
  preferências, certificados e chaves.
