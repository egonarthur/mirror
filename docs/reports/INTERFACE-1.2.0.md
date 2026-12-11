# Mirror 1.2.0

A Visão geral lista os dispositivos conectados e orienta a escolha da origem após a confirmação do dispositivo. A terceira etapa oferece uma pasta exclusiva com nome escolhido ou o conteúdo diretamente na raiz. As opções anteriores continuam acessíveis em **Outro local**.

Pastas mantém destino e ações principais visíveis, com caminhos e exclusões nos detalhes. Atividade mantém período e busca à vista, com filtros adicionais expansíveis. Dispositivos e Ajustes agrupam opções menos frequentes.

O modo de raiz direta aceita uma associação por dispositivo. O Mirror registra a identidade dos itens de primeiro nível que instalou. Uma pasta criada pelo Mirror delimita a sua subárvore. Conflitos com itens preexistentes ou substituídos geram pendências. A barreira de exclusão em massa continua aplicável. Em exFAT, quando a renomeação exclusiva não está disponível, o fluxo reserva o nome antes de instalar a cópia. Um desligamento entre a reserva e o registro pode deixar uma reserva vazia que precisa ser resolvida como conflito. Não há garantia contra mudanças concorrentes entre a última verificação de identidade e a chamada de escrita.

A validação de raiz usa diretórios temporários e imagens APFS/exFAT. A validação visual usa dados fictícios. A operação em dispositivos físicos e o percurso de cliques completo não foram homologados nesta entrega.

Primeira etapa · Criar pasta · Raiz direta · [Desenho da proteção](ROOT-MIRROR-DESIGN.md)

A execução completa de `scripts/test.sh --disk` declarou 147 testes. Foram 143 aprovados e 4 opcionais pulados, sem testes com falha. A suíte registrou uma mensagem SQLite 10 durante gravação de log, sem atribuição a um caso específico. O reteste focado passou nos 10 testes da raiz, incluindo os cenários de integração em APFS e exFAT.

O pacote local é `dist/Mirror-1.2.0.dmg`. A assinatura ad hoc do app e a soma SHA-256 do DMG foram verificadas.

As capturas e os registros brutos ficam fora do repositório, guardados localmente pelo desenvolvedor.
