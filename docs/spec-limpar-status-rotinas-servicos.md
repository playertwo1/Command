# Command: retirar Modos de Ambiente, Rotinas e Serviços do Windows

**Tipo:** especificação para implementação. **Escopo:** simplificar a tela Status, sem mexer no seletor de apps, no card de energia ou nas configurações do Windows.

## Comportamento esperado

- Remover os blocos **Modos de Ambiente**, **Rotinas** e **Serviços do Windows** da experiência do Command (Android e outros clientes Flutter que usam a mesma tela). Remover atalhos, ações de criação/edição/execução, atualizações, títulos e espaços vazios correspondentes. Não trocar os blocos de lugar nem criar uma opção para mostrá-los.
- Não disparar listagem de rotinas ou de serviços pelo app ao abrir Status, trocar de PC, retomar o app ou atualizar a tela. Remover estado e callbacks que só atendiam aos blocos removidos.
- Preservar **Top Processos**, métricas/temperaturas, diagnóstico, histórico de tarefas existente, streaming, captura, transferência, Deck, Wake-on-LAN e demais controles de energia. As rotinas removidas não se confundem com multi-ações do Deck, perfis do Deck, Modo Dock ou macros independentes.
- O relatório de diagnóstico deve continuar exportando normalmente (JSON/Markdown e modo anonimizado), sem obter nem listar serviços do Windows. Se o formato JSON exigir compatibilidade, manter a chave vazia e testar; não emitir dados de serviço antigos em cache.
- Não apagar `routines.json`, backups ou configurações existentes. Nesta entrega, preservar endpoints para compatibilidade de versões antigas, sem introduzir chamadas novas. Se houver algum atalho ou automação que ainda referencie rotinas no app atualizado, impedir execução e mostrar “Recurso removido” onde o usuário já tinha um atalho; nunca executar a rotina silenciosamente nem reaproveitar seu identificador para outra ação. Não modificar, parar ou desinstalar serviços do sistema operacional.
- Antes de remover APIs/arquivos compartilhados, inventariar consumidores (app antigo, backups, relatórios, desktop, Deck); remoção de API/disco fica fora desta PR de implementação.

## Onde começar

- `app/lib/src/home/status_page.dart`: usos de `WorkspaceRoutinesCard`, `_routineExecutionTargets`, `_fetchServices`, `_buildWindowsServicesCard` e chamada de `HealthReportInput(services: ...)`. Preservar a renderização de Top Processos e não duplicar espaçamentos.
- `app/lib/src/routines/workspace_routines_card.dart` e `routine_builder_page.dart`: checar outros pontos de entrada antes de retirar as referências; o card consultava rotinas em mais de um PC.
- `app/lib/src/services/health_report_generator.dart`: retirar serviços do relatório que o app atualizado produz, mantendo sanitização e Top Processos.
- `CommandPC/Controllers/RoutinesController.cs`, `CommandPC/Services/RoutineService.cs`, `WindowsServiceMonitor.cs`: referências de legado; não fazer limpeza destrutiva.
- `app/test/sparkline_and_services_ui_test.dart`, `app/test/workspace_routines_test.dart`, `app/test/routine_builder_test.dart` e testes do relatório: separar regressões úteis de expectativas que exigiam os cartões antigos.

## Aceite e sequência

1. Status com PC conectado, desconectado e após trocar de PC: não mostra os três itens, não deixa buracos e ainda mostra Top Processos e Energia. Verificar PT-BR e EN, uma tela estreita e layout desktop.
2. Um cliente falso conta chamadas: zero chamadas a inventário de serviços ou rotinas ao entrar, atualizar e trocar de PC; os processos e o diagnóstico continuam funcionando. Exportações JSON e Markdown não expõem nomes ou estados de serviços (inclusive com fixture de dados antigos).
3. Abrir com backup/instalação legada: não apagar ou reescrever rotinas, não ativar scripts, manter perfis e multi-ações independentes e demais dados. Se existir referência legada acionável no app novo, cobrir o estado de indisponibilidade e zero execução.
4. Rodar análise Flutter, testes de widget e de relatório; no S25, conferir Status antes de concluir. Não é preciso esperar as outras PRs para preparar a mudança, mas se a de energia tocar na mesma tela, coordenar o merge para não perder o card nem as novas ações.

Esta PR é somente documentação. Nenhum APK, serviço, endpoint ou configuração foi alterado.
