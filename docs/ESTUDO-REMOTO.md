# Estudo de integração · 18/12/2026

[Plano de execução](../ROADMAP_UNIFICADO.md). Inspeção estática dirigida de documentação, código e testes. Resultados históricos dos projetos não foram reproduzidos. Nenhum código externo incorporado.

## Fontes fixadas

- [Command](https://github.com/playertwo1/Command/tree/05439db4f55a089f8c1a0d2d2b5ae5c762646bfc) · Apache-2.0 no checkout. CommandPC em .NET 8 Windows e Android Flutter.
- [TailRemote](https://github.com/LewisOrton/tailremote/tree/ad11d54aa2bdca07dc7a1bf3186b5a1128c199a8) · AGPL-3.0 segundo o GitHub. Referência de comportamento e arquitetura. Implementação independente. Não importar TailRTC, JS, C++, testes ou assets sem revisão de licença.
- [Notebook Bot](https://github.com/playertwo1/notebook-bot/tree/50cfa7160deb6b00c97b190a8fc5de9f882165da) · GitHub sem licença identificada. Base funcional para reconciliação. Conferir titularidade e dependências por módulo antes do porte.

## Desktop remoto · diferenças que orientam o plano

| Evidência | Consequência para Command |
|---|---|
| CommandPC/Controllers/ScreenStreamController.cs oferece desktop em /api/stream e /api/v1/stream com 10 FPS, qualidade 70 e escala 0,67 por padrão. Services/ScreenStreamService.cs limita a 1–20 FPS. | Medir antes de substituir. O limite de um cliente e o conflito STREAM_BUSY precisam de tratamento explícito. A existência de rotas distintas não comprova falha de autorização. |
| RemoteInputController.cs separa sessão e POSTs de movimento, clique, rolagem, tecla e texto. trackpad_page.dart usa BoxFit.contain, contador de ponteiros, duplo toque direito e painel lateral. | Testar correspondência entre quadro e toque antes de acrescentar zoom. Evitar que a sequência de movimento atrase o evento de soltar. Proteger a compatibilidade dos gestos já aprendidos. |
| TailRemote web/input-touch.js considera largura e deslocamento para ganho, cursor e controles sobrepostos. web/input-sender.js distingue canal confiável e movimento, com cadência variável durante arraste. | Avaliar ganho em tela pequena e externa. Para deslocamento relativo, descartar deltas isolados perde distância. Para posição absoluta basta a mais recente antes do clique. |
| windows/host/rtc/Input.cpp diferencia scan codes e Unicode. tests/input.test.mjs exercita teclas mortas do Chromium. Há também tests/input-sender.test.mjs, input-meta-focus.test.mjs e windows/tests/test_input.cpp. | Adaptar cenários ao IME Flutter e ao injetor Windows. Não transportar códigos do navegador diretamente. Comparar com KeyboardInputTests.cs, RemoteInputControllerTests.cs e trackpad_page_test.dart. |
| docs/i18n/README.pt.md descreve navegador, TailRTC, WebRTC P2P, H.264/HEVC, Opus e UDP dinâmico. | O cliente do Command já é nativo. Preservar pareamento, descoberta e fallback LAN/Tailscale. Conexão HTTP funcionando não demonstra que haverá mídia UDP. Comparar com ScreenStreamTests.cs e ScreenStreamSpikeTests.cs e medições físicas. |

## Notebook Bot · destino de cada camada

| Origem em src | Decisão e prova a transportar |
|---|---|
| NotebookBot.Service, Core/Ipc, Tray/Processos | Separar coleta em background de execução na sessão do usuário. Verificar privilégios, ciclo da bandeja e isolamento entre PCs. Preservar casos de CicloVidaProcessosBandejaTests e ConformidadeArquiteturalTests. |
| Core/Telegram, Telegram/Painel, Segurança e Painel | Descartar bot, polling, chat IDs, botões e vínculo por Telegram. Converter intenções em ações tipadas, navegação Flutter e estado consultável. Manter expiração e autorização local. Testar com AvaliadorExpiracaoComandosTests e casos de repetição. |
| Core/Telemetria e Service/Telemetria | Mapear isolamento de coleta e transições ao painel de Info. Conferir ajustes locais de N3 antes de decidir sensores disponíveis. |
| Core/Energia | Associar GuardaEstadoTampaETela e restauradores ao PowerController. Portar casos de N4EnergiaTampaPerfisTests e N4RestauracaoModoAutonomoTests. |
| Core/Aplicativos e Service/Aplicativos | Integrar ValidadorExecutavelAutorizado, recuperação e grupos a Apps/Library. Revalidar N5AppsEAgentesTests e correções de revisão. |
| Core/Automacoes | Separar interpretação de mensagens do agendador protegido. Reusar Routines, Actions e Jobs. Exercitar N6AgendamentosProtegidosTests e N6DetectorAtividadeTests. |
| Core/Historico, Service/Avisos | RepositorioHistoricoSqlite, CentralAvisos e exportadores orientam persistência, ciclo dos alertas e relatórios. Separar eventos do domínio das mensagens do antigo canal. |
| Tray/Painel, Themes e instalador | Manter funções de diagnóstico e recuperação no Windows e levar o fluxo diário ao Android. Não embutir uma segunda bandeja. N8 informa 511 testes históricos e N9 seguia em andamento no índice consultado. |

## Reconciliação antes do porte

O fetch encontrou 112 commits exclusivos de origin/main e 33 da main local c8d15f094f3ab567cc41b9fb73333038b7e05427. A comparação das pontas envolve 249 arquivos. Contagem por ancestralidade não implica 33 funcionalidades ausentes. Comparar patches equivalentes e testes antes de selecionar mudanças. Não mesclar árvores inteiras.

Reserva local fora do Git em C:/Users/notefael/projetos/reserva-notebook-20261218. Git bundle verify aprovou historico.bundle com as duas pontas, a árvore a7b25476904c0fb691785a28ba7510c3b5d77daf e a [PR #11](https://github.com/playertwo1/notebook-bot/pull/11) em a153aa5c1bdda1463fa8f596e1bafc31eb43e99d. PR aberta na coleta, sem merge. Avaliar separação de testes Core/Tray, estilo e CI Windows/Linux no Command. Não assumir suporte Linux do host.

principal.patch registra N3-SENSORES.md. testes.patch registra N4CorrecoesRevisaoCp4Tests e N8PainelIpcTests da outra árvore. generate_reference_boards.py foi copiado separadamente. Preservar originais. A reserva cobre Git e essas pendências, sem backup de bancos de usuários, segredos ou instalações. Arquivamento do GitHub não encerra processos já instalados.
