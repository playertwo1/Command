# Command: mostrar os apps do PC em Deck › Abrir app

## Pedido
Ao criar ou editar um botão pelo celular, abrir uma lista pesquisável dos aplicativos instalados **no PC pareado selecionado**. Escolher pela interface, sem digitar caminho e sem abrir o programa durante a edição. Salvar e, só ao tocar no botão do Deck, abrir o aplicativo específico naquele PC.

## Evidência e diagnóstico
- O [PR #2](https://github.com/playertwo1/Command/pull/2) já introduziu um seletor. Não reimplementar a janela nem assumir que o aparelho está na mesma versão da `main`.
- `CommandPC/Controllers/ActionsController.cs` só anuncia `/api/installed-apps` no schema de `catalog_app` quando `ActionPolicy.IsLocal` aceita a origem; GET e refresh repetem a mesma condição. No Flutter, `app/lib/src/stream_deck/actions/schema_action_form.dart` só monta o seletor especializado para esse campo e essa URL. Assim, uma origem não reconhecida ou uma versão cliente/servidor incompatível pode ocultar o seletor. A causa no celular de Rafael não está confirmada.
- Confirmar versão do APK e do companion, modo de conexão (LAN e, se suportado, Tailscale), origem vista pelo backend, schema retornado para o PC escolhido e status HTTP. Capturar apenas status e versões, sem credenciais ou inventário pessoal no relatório.

## Implementação esperada
1. Manter o fluxo no mesmo editor mobile e desktop: Deck → editar/criar botão → Abrir app → **Escolher app do PC**. Reusar `installed_app_picker_dialog.dart` e `installed_app_picker_logic.dart`. Busca, ícone, atualização manual e nome sugerido. Se houver dois apps de mesmo nome, diferenciar por origem/tipo, sem divulgar caminhos ou argumentos.
2. Tratar estados separadamente: conectar ao PC, recurso indisponível nessa versão (instrução para atualizar o componente certo), acesso não autorizado (parear novamente conforme política), catálogo vazio e falha recuperável. Não apresentar uma lista falsa nem transformar 403 em “nenhum app instalado”. Ao trocar de PC/conta, invalidar catálogo, favoritos locais por host e seleção vinculada ao outro PC.
3. Usar a descoberta e os IDs opacos do `InstalledAppDiscoveryService.cs` (Win32/atalhos do Menu Iniciar e apps empacotados que o host reconhecer). Não renomear/remapear silenciosamente botões antigos. Um app desinstalado aparece como indisponível, com opção de reescolher.
4. Preservar pareamento, autorização por host, allowlist e restrições de execução existentes. Se o transporte esperado não passa na política atual, documentar a matriz e usar a autorização explícita do Command somente para transportes aprovados; não trocar por acesso anônimo, não confiar em IP encaminhado de cliente, não aceitar caminho, shell ou argumentos livres, e não relaxar a política de execução. No host bloqueado ou sem sessão interativa, indicar indisponibilidade.

## Aceite
- Testes Windows/controller: com sessão autorizada, schema/catálogo especiais; sem autorização, sem inventário ou lançamento; GET/refresh coerentes; app removido não lança e dois nomes iguais mantêm IDs distintos.
- Flutter: adicionar/editar pelo celular, pesquisa, falha/403, host antigo, troca de host e repetição da abertura do diálogo; preservar botões existentes. Estender `app/test/installed_app_picker_test.dart` e `app/test/stream_deck_mobile_edit_test.dart`.
- Teste físico Android → Windows usando dois apps instalados (Win32 e empacotado, quando disponível), gravação do botão, reabrir o editor, disparar apenas no PC selecionado. Cobrir LAN; validar Tailscale se for usado. Registrar versões e se teste físico foi realmente executado.

PR de especificação; nenhum binário ou configuração atual alterado. Ler `AGENTS.md`, `STATE.md`, `ROADMAP_V1.5.md` e `DESIGN.md` antes de implementar e atualizar estado/roadmap na entrega do agente.
