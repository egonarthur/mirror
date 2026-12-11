# Conteúdo diretamente na raiz — justificativa anterior à implementação

Solicitação: dispositivo → origem → criar pasta exclusiva ou espelhar os arquivos soltos na raiz, preservando todos os demais arquivos. Esta é uma extensão explícita do produto, não uma mudança cosmética. A proibição anterior de gerenciar a raiz inteira continua: a autorização nova será restrita aos itens criados pelo Mirror, nunca ao volume inteiro.

## Desenho e riscos

- Modo opt-in por associação, campos opcionais e compatíveis com configurações anteriores.
- Uma associação diretamente na raiz por dispositivo, sem outras associações ativas nesse destino nessa primeira implementação. Evita sobreposição de responsabilidades; destinos normais continuam suportando várias pastas.
- Registro de propriedade na área de controle existente, por nome de item de primeiro nível e identidade (inode + nascimento + tipo). Um diretório criado pelo Mirror delimita sua subárvore; um arquivo na raiz é gerenciado individualmente.
- Itens preexistentes, nomes reservados, links no caminho e itens substituídos são bloqueados e apresentados como pendências; nunca adotados automaticamente. Arquivos alheios ausentes na origem não entram no diff de exclusões.
- Antes de instalar um arquivo/diretório na raiz, registrar a identidade do temporário como operação pendente de forma atômica e durável. Após instalar, consolidar. Uma interrupção entre as etapas é reconhecida pela identidade, sem adotar arquivo alheio por nome ou conteúdo.
- Para um nome livre, instalação exclusiva (`RENAME_EXCL`) impede substituir um arquivo criado durante a cópia. Atualizações de itens já gerenciados reconferem a identidade imediatamente antes da operação, além do token do dispositivo.
- Corrupção/perda do registro bloqueia itens preexistentes; nunca amplia a autorização. Preferir pendência a exclusão indevida.
- Mantidos origem somente leitura, temporários no próprio volume, estabilidade/confirmacão de gravação, barreira de exclusão, cancelamento, ejeção, retry e reconciliação.

Riscos: recuperação do registro após interrupção; colisões e diferenças de maiúsculas/Unicode; troca de dispositivo; substituição de itens por terceiros; alteração de destino; contagem de exclusões. O registro acrescenta confirmação de gravação para itens de primeiro nível neste modo. Não modifica o caminho das associações normais. Não é proteção contra alterações adversariais simultâneas do sistema de arquivos entre duas chamadas nativas; esse limite deve ser explicitado, sem alegação de prova formal.

## Validação prevista

Diretórios temporários e imagens descartáveis APFS/exFAT: raiz plana real; pasta nova com nome escolhido; arquivos externos byte a byte preservados; colisão prévia e durante transferência; exclusão somente de itens gerenciados; item substituído; marcador/registro inválido; interrupção; reinício; troca de destino; integridade; conflitos entre associações; regressão completa. Nenhum dispositivo pessoal, instalação, commit ou push.
