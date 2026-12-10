# Produto

## Propósito
Manter pastas escolhidas do Mac espelhadas, automaticamente e em tempo real, em um dispositivo de
armazenamento externo, com controle físico total sobre os arquivos.

**Princípio:** máxima confiabilidade, mínima complexidade, controle integral sobre os arquivos.
**Experiência:** conectar, escolher, esquecer. A simplicidade fica na interface; a robustez, no motor.

## O que o Mirror é
- Um espelho unidirecional Mac → dispositivo.
- Um utilitário de barra de menus que roda em segundo plano.
- Honesto: "Tudo sincronizado" só aparece quando é verdade.

## O que o Mirror não é
- Não é nuvem, nem sincronização bidirecional.
- Não é backup versionado: não guarda versões antigas, não tem lixeira, não restaura.
  Um arquivo apagado no Mac é apagado do espelho (com a barreira de exclusões em massa).
- Não clona o sistema, não formata nem particiona dispositivos.
- Não usa formatos proprietários, compressão ou criptografia própria.

## Usuário
Uma pessoa que usa um Mac (inicialmente Mac mini M2) e quer uma cópia física, sempre atual, de
pastas de trabalho em um SSD externo, sem depender de serviços online.

## Fluxo
1. Abrir o Mirror → escolher o dispositivo externo (o app cria só a pasta `Mirror` nele).
2. Adicionar pastas pelo seletor do Finder.
3. Primeira cópia → depois, alterações em segundos.
4. Fechar a janela; o ícone na barra de menus mostra o estado.
5. Desconectar/reconectar, dormir/acordar, reiniciar: retomada automática.

## Estados mostrados
Preparando · Realizando primeira cópia · Sincronizando · Tudo sincronizado · Aguardando dispositivo ·
Aguardando arquivo · Sincronização pausada · Sincronizado parcialmente · Atenção necessária.
