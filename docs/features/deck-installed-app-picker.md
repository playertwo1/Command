# Deck: seletor com busca para “Abrir app” no Windows

**Pedido do Rafael:** ao criar ou editar um botão no Deck e escolher **Abrir app**, quero ver meus aplicativos instalados no PC e poder pesquisar pelo nome, sem digitar o caminho do executável. Base conferida por leitura da main em `61ee2f2`. Este rascunho não implementa a mudança.

## Diagnóstico

- Em [SystemProviders.cs](../../CommandPC/Actions/Providers/SystemProviders.cs#L107), **Abrir app** (`catalog_app`) usa `appId` e as opções de `/api/apps`. **Abrir programa** (`launch_app`) é outra ação, que aceita caminho e argumentos; deve continuar disponível no configurador local.
- [AppsController](../../CommandPC/Controllers/AppsController.cs#L34) devolve a lista autorizada de [AppCatalogService](../../CommandPC/Services/AppCatalogService.cs#L23), hoje inicializada com um conjunto fixo. [schema_action_form.dart](../../app/lib/src/stream_deck/actions/schema_action_form.dart#L212) usa um dropdown simples. O teste [DeckSelectorOptionsTests](../../tests/Command.Tests/DeckSelectorOptionsTests.cs#L48) registra o contrato existente.

## Comportamento pedido

1. No configurador do PC, **Deck → Novo/editar botão → Abrir app** mostra uma lista ordenada dos aplicativos iniciáveis que o Windows reconhece para o usuário atual no PC que executa o Command. Inclua aplicativos desktop tradicionais (instalados para o usuário e para todos os usuários) e Microsoft Store/MSIX. Use fontes de aplicativos registradas pelo Windows e atalhos de aplicativos do Menu Iniciar; não varra todo o disco e não transforme desinstaladores, scripts ou utilitários internos em opções automáticas. Se um app portátil não estiver registrado, mantenha o caminho manual da ação **Abrir programa**.
2. Inclua busca por nome, parcial e sem distinção de maiúsculas/minúsculas ou acentos. A lista mostra todos os resultados quando a busca está vazia; diferencie homônimos sem duplicar o mesmo destino. Mostre carregamento, “Nenhum aplicativo encontrado” e opção de atualizar após instalar ou remover um app, sem bloquear a interface. Ícones nativos quando disponíveis, com ícone padrão como fallback.
3. Selecionar só preenche o botão. Salvar e reabrir mantém a seleção; pressionar o botão no Deck pareado abre o app exato no PC. Abrir o seletor ou salvar não executa nada. Se o app sumir, mostre que está indisponível e permita escolher outro; não execute um homônimo. Preserve IDs e funcionamento dos botões já salvos. O inventário é do PC correspondente, não do celular nem de outro PC.
4. **Descoberta não é autorização.** Não acrescente todos os itens descobertos à allowlist exposta por `/api/apps`: `catalog_app` hoje aceita IDs do catálogo autorizado. Restrinja a descoberta e a escolha de novos destinos ao configurador local do PC e preserve a política existente para execução/edição a distância. O telefone pareado pode acionar o botão já autorizado e salvo, mas não deve poder cadastrar/executar à vontade um item descoberto ou enviar caminho/argumentos por esse seletor. Mantenha as regras de encerramento e a lista autorizada antiga; não exponha o inventário completo na LAN nem em logs.

## Testes de aceite

- Com catálogo fictício, testar Win32, Store/MSIX, homônimos, duplicatas, busca parcial sem acentos, vazio, atualização e app removido. Testar salvar/reabrir/acionar o botão com o executor falso e provar que não há execução na seleção.
- Cobrir no backend que descobrir um ID não o torna remotamente executável, que não há acesso remoto ao inventário, e que botões existentes com IDs autorizados continuam funcionando. Proteger a escolha local também na persistência, não só na UI.
- No Windows, testar o configurador com pelo menos um Win32 e um app Store fora da lista antiga. Se houver celular pareado de teste, acionar um botão já salvo nele. Anotar comandos e resultados dos testes .NET e Flutter; se não houver Windows/telefone de teste, deixar explícito. Não publicar release ou mesclar pelo rascunho.

## Identidade e cache (implementação da PR #2)

- O botão grava `installed:<id>`. O ID deriva da identidade de registro do Windows: nome da chave App Paths, caminho relativo do atalho do Menu Iniciar ou AUMID para MSIX/Store; não deriva do caminho versionado do executável. Reinstalação que renomeie/remova essa identidade de registro pode mudar o ID; o editor passa a mostrar “App não encontrado” e permite substituir o destino. IDs antigos do catálogo autorizado continuam sem prefixo e seguem no `AppCatalogService`.
- O catálogo é um snapshot em memória. A primeira leitura o inicializa; o worker atualiza em segundo plano a cada minuto e o botão “Atualizar aplicativos” solicita atualização imediata. Pressionar um botão só resolve o ID no snapshot e revalida arquivo Win32; não enumera Registro/COM/AppsFolder no caminho de acionamento. Apps Store ausentes saem do snapshot na próxima atualização.
- O provider de catálogo mantém a única ação “Abrir app”. A lista descoberta só é servida no loopback e IDs prefixados são privilegiados para edição remota; a lista antiga `/api/apps` permanece no schema remoto.
