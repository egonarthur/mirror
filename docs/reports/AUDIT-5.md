# AUDIT-5 — Destinos personalizados (1.0.5)

Princípio da versão: **o Mirror gerencia exclusivamente aquilo que o usuário autorizar, exatamente onde
ele determinar; todo o restante do dispositivo permanece intocado.**

## Diagnóstico (antes da mudança)

- **O que existia.**
  - Toda cópia ficava em `<volume>/Mirror/<nome>`.
  - A guarda (`DestinationGuard`) aceitava qualquer caminho dentro de `Mirror/`, e não só a pasta da
    tarefa em execução.
  - O marcador de identidade e os temporários ficavam em `Mirror/.mirror`.
- **O que muda.**
  - O destino passa a ser escolhido por associação e guardado relativo à raiz do volume.
  - A guarda passa a aceitar só a pasta da associação em execução (mais a área de controle).
- **Riscos identificados.**
  - Espelhar sobre a raiz inteira ou sobre arquivos do usuário.
  - Duas associações na mesma pasta ou uma dentro da outra (uma apagaria a outra).
  - Chegar à pasta por um link.
  - Pasta apagada e recriada fora do app, ou substituída por outra com arquivos.
  - Pasta-mãe ausente, que levaria a criar caminhos intermediários.
  - Nomes que o formato não aceita.
  - Mudança de destino apagando ou mexendo na cópia antiga.
  - Configuração da 1.0.4 interpretada de outro jeito.
- **Estratégia de isolamento.**
  - Contexto restrito por trabalho (`managedPath`).
  - Regras puras em `DestinationLayout`.
  - Localização sem seguir links e sem criar pastas intermediárias (`ManagedFolder`).
  - Identidade da pasta de destino (`destinationStamp`).
- **Compatibilidade.**
  - Os campos novos são opcionais.
  - Sem `destinationPath`, a pasta continua exatamente em `Mirror/<nome>`.

## Mecanismos

| Risco | Proteção | Teste |
|---|---|---|
| Raiz inteira, `Mirror`, `.mirror`, ocultas, sistema | `DestinationLayout.reservedProblem`, `verifyManagedArea` | `reservedPlaces`, `managedAreaGuard`, `occupiedAndConflicts` |
| Mesmo destino, sobreposição, maiúsculas, NFC/NFD | `DestinationLayout.conflict` + base dentro de cópia recusada | `conflicts`, `occupiedAndConflicts` |
| Escrita fora da pasta da associação | guarda com área = `managedPath` (só `.mirror` e `.mirror/tmp` além dela); pasta da associação nunca é item | `managedAreaGuard`, `rootDestination` (impressão digital do volume) |
| Link no caminho ou no destino | `ManagedFolder.locate` (`lstat`, `realpath` do pai igual ao caminho; `O_NOFOLLOW`, `mkdirat`) | `symlinkEscapes`, `rootCustomAndMultiple` |
| Pasta com arquivos alheios | nunca adotada sem consentimento; subpasta sugerida; consentimento ⇒ revisão (todas as exclusões retidas) | `neverAdoptsSilently`, `occupiedAndConflicts` |
| Pasta substituída fora do app | `destinationStamp` diferente + conteúdo ⇒ trabalho bloqueado, nada alterado | `replacedDestination`, `replacedAndFull` |
| Pasta-mãe ausente | nada é criado; aviso na pasta | `parentMissing` |
| Mudança de destino | antiga suspensa, nova validada, cópia antiga preservada; clone APFS opcional | `changeDestination`, `cloneKeepsOldCopy` |
| Desconexão, outro ponto de montagem, dispositivo errado | destino relativo ao volume; identidade (UUID + token) inalterada | `disconnectRemountAndImpostor` |
| Atualização da 1.0.4 | campos opcionais; registro da identidade na 1ª passada, sem regravar arquivos | `legacyConfiguration`, `upgradeFrom104` |

Proteções anteriores mantidas sem alteração:
- identidade do dispositivo antes de cada operação destrutiva;
- barreira de exclusões em massa;
- escrita segura (temporário + `rename`);
- indisponibilidade nunca vira exclusão;
- ejeção sempre aprovada.

## Limitações restantes

- **Pastas-mães do destino.**
  - Criar a pasta da associação acrescenta uma entrada à pasta-mãe, o que muda a data de modificação
    dela. Nada mais nela é alterado.
  - Pastas intermediárias nunca são criadas.
- **Identidade da pasta de destino.**
  - Ela usa inode + data de criação. Uma ferramenta que reescreva a pasta por inteiro, como uma
    restauração de backup, faz o Mirror pedir confirmação ("Usar esta pasta mesmo assim").
  - Isso é intencional: diante da dúvida, nada é alterado.
- **Reaproveitamento sem nova cópia** só em APFS (clone). Em exFAT/FAT, a nova cópia vem do Mac.
- **Estimativas de espaço.**
  - O espaço das cópias é estimado pelas passadas completas: tamanhos arredondados à unidade de
    alocação, mais uma unidade por pasta.
  - Durante a primeira cópia, a parte já gravada aparece em "outros".
- **Dispositivo usado com outro destino.** Escolher outro dispositivo faz as associações com destino
  personalizado voltarem para `Mirror/<nome>` nele, a menos que o marcador dele já registre outro
  destino para elas.
- **Homologação física.** Os roteiros M15 e M16 ainda não foram executados.
