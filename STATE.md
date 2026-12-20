# STATE — ponto de retomada

**20/12/2026 · Execução contínua do [Roadmap unificado](ROADMAP_UNIFICADO.md) — U1 a U9 concluídas (escopo automatizado)** — **U9 implementada** (`NotebookBotMigrationPlanner` com dry-run, exclusão de Telegram/segredos, prevenção de executor duplicado, backup e rollback; [AUDITORIA-FINAL-ROADMAP.md](docs/AUDITORIA-FINAL-ROADMAP.md)). Evidência final: `dotnet test` **862/862 PASS**, `flutter test test/unified_contracts_test.dart test/viewport_coordinate_mapper_test.dart` **7/7 PASS**, `python scripts/check.py . --strict` **PASS (0 falhas/avisos)**. Pendências físicas (S25 Ultra, WebRTC, Whisper/Parakeet, tampa/bateria, shader `material_ui` pré-existente no Flutter) permanecem explicitamente como `NOT_RUN`.

- **U8 implementada** (commit `099c1ff6`): `AlertLifecycleService`, `AlertsController`, CSV seguro. `dotnet test` **861/861 PASS**.

- **T3 e T4 implementadas** (commit `f2098d74`): `MultiStepTaskRunner` e `VisualAssistanceGuard` (desabilitada por padrão). `dotnet test` **859/859 PASS**.

- **U7 implementada** (commit `9164215c`): `ProtectedScheduleService`, `ProtectedScheduleU7Tests`. `dotnet test` **856/856 PASS**.

- **U6 implementada** (commit `f55486d5`): `PowerPolicyGuardService`, preservação de override manual e `Unknown` sem retry. `dotnet test` **853/853 PASS**.

- **U5 implementada** (commit `2d05e0f0`): `NotebookTelemetryService` via `IsolatedCollectorRunner`, `GET /api/v1/telemetry/notebook`. `dotnet test` **850/850 PASS**.

- **U4 implementada** (commit `cde60542`): perfis MJPEG (`Economia`/`Equilíbrio`/`Nitidez`), `GET /api/v1/stream/profiles`, fallback seguro de WebRTC. `dotnet test` **848/848 PASS**.

- **T2 implementada** (commit `9921e960`): `DictationSessionService`, `DictationController`, descarte imediato de áudio, foco e vocabulário. `dotnet test` **846/846 PASS**.

- **T1 implementada** (commit `bdc08342`): `LocalTaskIntentParser`, `AssistantController`, `/api/v1/assistant/plan` e `/catalog`. `dotnet test` **843/843 PASS**.

- **U3 implementada** (commit `a857b28c`): `ViewportCoordinateMapper`, `MonitorInfoDto`, `GET /api/v1/stream/monitors`. `dotnet test` **836/836 PASS**, `flutter test` **5/5 PASS**.

- **U2 implementada** (commit `e7266444`): `[Authorize]` em `/api/stream` e `/api/v1/stream`, `expiresAtUtc`/`timeoutSeconds`, `EndSession` 403 para não-dono, `POST /api/v1/pairing/devices/{id}/role` com revogação imediata no downgrade. `dotnet test` **834/834 PASS**.

- **U1 implementada** (commit `b30c88f0`): contratos `UnifiedContracts`, `OperationIdempotencyStore`, `IsolatedCollectorRunner`, `GET /api/v1/capabilities`, espelho Dart `unified_contracts.dart`, [CONTRATOS-U1.md](docs/CONTRATOS-U1.md). `dotnet test` **830/830 PASS**, `flutter test test/unified_contracts_test.dart` **2/2 PASS**, `check.py --strict` **PASS**. Baseline Flutter completo: 781 PASS / 49 FAIL pré-existentes (`packages/material_ui/shaders/ink_sparkle.frag`).

**18/12/2026 · [Roadmap unificado](ROADMAP_UNIFICADO.md)** — próxima fase U1, contratos e medições. [Estudo e preservação](docs/ESTUDO-REMOTO.md). Planejamento registrado. Implementação, migração e homologação física NOT_RUN. H0 e pendências anteriores permanecem abertas. As indicações de próxima fase abaixo são históricas.

[Galeria de referência](docs/roadmap/unificado/galeria.html) · 13 fases detalhadas, 92 telas e estados, 13 pranchas de fluxo. Revisão visual 02 com Roboto Flex, JetBrains Mono e ícones Lucide ([licença](docs/roadmap/unificado/LICENCA-LUCIDE.txt)). Referências baseadas no Status Amethyst e no trackpad Flutter. Propostas estáticas com dados fictícios. Aceite visual e testes físicos NOT_RUN. Próximo checkpoint [CP-U1](docs/roadmap/unificado/U1.md).

[Estudo de tarefas por texto e ditado](docs/ESTUDO-TEXTO-VOZ.md) integrado ao planejamento em 18/12/2026. U1 inclui contratos de execução, confirmação e voz. T1–T4 propostas, sem implementação. Testes dos upstreams, modelos e aparelhos NOT_RUN.

GitHub confirmou notebook-bot arquivado em 18/12/2026 após reserva local verificada. PR #11 preservada sem merge. Instalações existentes e Telegram não foram alterados.

[Prompt de início no Claude](docs/PROMPT-CLAUDE-U1.md) · Revalidar os estudos contra a main integrada até 6d1c79c antes de implementar.

**Registro anterior:** 2026-12-12 · **Marco ativo:** Onda v1.6 (release 1.16.0) · **Estado:** IN_PROGRESS

## Textos em inglês e erros legíveis no app (2026-12-12)

- 127 textos fixos em português (Energia, Rotinas, Status, Transferências, Capturas, Trackpad, Dock, Backup) passam por `tr()`, e 270 chaves de `tr()` que não tinham tradução ganharam inglês em `app/lib/core/i18n/en/screens.dart`. Cinco chaves com interpolação (`Colunas: ${...}` e similares) nunca casavam com a tradução e agora usam `{n}`. Os presets de qualidade do vídeo também são traduzidos.
- Oito avisos que mostravam a exceção crua (`$e`) usam `friendlyPcError`, movido para `app/lib/src/home/friendly_pc_error.dart` (reexportado por `status_page.dart`).
- Novo `test/i18n_coverage_test.dart`: falha se alguma chave literal de `tr()` em `lib/` ficar sem inglês ou tiver interpolação.
- Revisão: traduzidos também os textos que ainda ficavam em português nessas telas (mensagens de estado, confirmações, SnackBars, rótulos montados por variável) e `friendlyPcError` deixou de devolver a exceção crua para erros que não são do Dio.
- Evidência: `flutter test --no-pub` 363/363 PASS; `flutter analyze --no-pub --no-fatal-infos` 0 erros, 0 avisos, 81 infos. Revisão visual em inglês no aparelho: NOT_RUN.

## Feed de atualização do Windows nas releases locais (2026-12-12)

- Causa: `scripts/build-command-installer.ps1` copiava só o `Command-Setup.exe` para a saída e apagava a pasta temporária com `releases.win.json`, `assets.win.json`, `RELEASES` e o `.nupkg`. As releases `command-v1.12.1` a `command-v1.15.0` saíram sem esses arquivos, e o `AppUpdater` (Velopack `GithubSource`) não encontra versão nova nelas; os PCs instalados provavelmente ficam na 1.12.0 (hipótese, não conferida em PC real).
- Agora o script copia o feed para `update-feed/` ao lado do Setup, falha se faltar `releases.win.json`, `RELEASES` ou o `-full.nupkg`, grava o SHA-256 de cada arquivo no manifesto e lista o que anexar à release.
- Evidência: build real com `vpk` 1.2.161 no Windows (`-Version 1.16.0`) gerou `Command-Setup.exe` e os quatro arquivos em `update-feed/`; um cliente Velopack de teste lendo essa pasta achou 1.16.0 a partir de 1.12.0 (com download verificado) e de 1.15.0, e nada a partir de 1.16.0. Atualização de um PC real pela release do GitHub: NOT_RUN.
- Pendente com aprovação do proprietário: anexar o feed à release atual (ou publicar a próxima com ele) para os PCs voltarem a atualizar.

## Verificação de atualização do Android (2026-12-12)

- Causa: `app/lib/src/config/app_update_checker.dart` só aceitava um anexo chamado `Command.apk`; as releases desde a 1.12.1 publicam `Command-vX.Y.Z.apk`, então "Procurar atualização" em Configurações falhava com "Command APK is missing from the release." (achado da spec da PR #29).
- Agora procura `Command-v<versão da tag>.apk` e, se não houver, `Command.apk`; a URL precisa ser exatamente `github.com/playertwo1/Command/releases/download/<tag>/<nome>`. A leitura da resposta virou `parseAppUpdate`, coberta por `test/app_update_checker_test.dart` (7 testes).
- Atenção na próxima release: o app 1.15.0 já instalado só procura `Command.apk`; anexar o APK com os dois nomes (`Command.apk` e `Command-vX.Y.Z.apk`) para o botão de atualização dele funcionar.
- Evidência: `flutter test --no-pub test/app_update_checker_test.dart` 6/6 PASS; `flutter analyze --no-pub --no-fatal-infos` 0 erros, 0 avisos, 79 infos. Teste no aparelho contra a release real: NOT_RUN.

## versionCode Android no workflow de release (2026-12-12)

- Causa: `release.yml` gerava `1000 + GITHUB_RUN_NUMBER`, abaixo do 1017 publicado na 1.15.0; o Android recusa atualizar para um versionCode menor, por isso a 1.14.0 e a 1.15.0 saíram por publicação local.
- Agora o versionCode vem da versão: `MAJOR*1000000 + MINOR*1000 + PATCH` (1.16.0 → 1016000), calculado por `scripts/android_version_code.py`, que recusa versão inválida, MINOR/PATCH ≥ 1000 e código ≤ 1017. Sem versão nova, o APK de ensaio usa `0.0.0+1` e nada é publicado.
- Build local de release deve usar o mesmo código: `flutter build apk --release --build-name=X.Y.Z --build-number=$(python scripts/android_version_code.py X.Y.Z)`. O `+1017` do `pubspec.yaml` não serve mais para releases depois da próxima publicada pelo CI.
- Evidência: `python scripts/test_android_version_code.py` 5/5 PASS; `actionlint` 1.7.7 sem achados em `release.yml`; `python scripts/check.py . --strict` PASS. Execução real do `Command Release` e atualização do APK 1.15.0 no S25: NOT_RUN.
- Achado fora do escopo: as releases desde a `command-v1.12.1` não têm `releases.win.json`, `assets.win.json`, `RELEASES` nem o `.nupkg`; o `AppUpdater` (Velopack `GithubSource`) não encontra feed nessas releases. Os nomes `Command.apk` e `Command-win-x64.zip` do workflow também diferem dos assets publicados localmente (ver PR #29).

## Release 1.16.0 (2026-12-18)

- Versão decidida pelo semantic-release a partir dos commits desde `command-v1.15.1`: 28 `feat`, sem `BREAKING`, logo minor 1.15.1 -> 1.16.0. Inclui as PRs já em `main` (rotinas na aba Ações com atalho Android e PIN de 4 dígitos, PIN guard, conexão pareada por HTTPS fixado, troubleshooter, backup v2 cifrado, Now Playing, unificação i18n Flutter/Android, migração para `material_ui`).
- Android `1.16.0+1016000` (fórmula de `scripts/android_version_code.py`, 1.16.0 -> 1016000); `CommandPC.csproj` segue com `<Version>` próprio e é sobrescrito pelo `-p:Version` do workflow.
- Commit de bump em branch local `release/1.16.0`, sem push e sem tag. Publicação pelo `Command Release` (workflow_dispatch) quando aprovado.
- Evidência: `python scripts/test_android_version_code.py` 5/5 PASS; `flutter analyze --no-fatal-infos` 0 erros, 0 avisos ("No issues found").
- NOT_RUN: execução real do `Command Release` e atualização do APK 1.15.1 no aparelho.

## Release 1.15.1 (2026-12-14)

- Patch com correções já em `main` desde a 1.15.0: versionCode derivado da versão (#30), feed Velopack na saída do build local (#31), textos em inglês faltantes e erros sem exceção crua (#32), verificação de atualização acha `Command-vX.Y.Z.apk` (#33), nomes reais dos arquivos nos guias (#34, #29).
- Android `1.15.1+1015001` (fórmula de `scripts/android_version_code.py`), mesma chave das versões anteriores; Windows `Command-Setup.exe` 1.15.1 com feed de atualização. Publicação local.
- Gate em `main` limpa: `dotnet test` 702/702 PASS; `flutter test` 370/370 PASS; `flutter analyze` 0 erros e 0 warnings (81 infos); `python scripts/check.py . --strict` PASS.
- NOT_RUN: teste em hardware real.

## Release 1.15.0 (2026-12-09)

- Publica a PR #8 (Tuya / Smart Life: cômodos, comandos tipados e validados, revogação local, correções da auditoria), integrada em `main` durante o build da 1.14.0.
- Android `1.15.0+1017` com a mesma chave da 1.13.1; Windows `Command-Setup.exe` 1.15.0. Publicação local, como na 1.14.0.
- Gate no código mesclado: `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"` 702/702 PASS; `flutter test --no-pub` 361/361 PASS; `flutter analyze` sem erros nem warnings; `python scripts/check.py . --strict` PASS; CI de `main` PASS.
- NOT_RUN: aceite físico Tuya (pareamento QR real, conta e aparelho autorizados, revogação real, Galaxy S25).
- GitHub Pages ativado (origem GitHub Actions) em 2026-12-09; o site responde em `https://playertwo1.github.io/Command/`. `me.gf2.in/Command/` segue 404: o domínio é servido pelo GitHub Pages de outra conta, fora deste repositório.

## Release 1.14.0 (2026-12-09)

- Inclui a landing na identidade Amethyst, o visualizador de capturas e o backup no tema do app (alterações de 2026-12-07), os testes sem portas UDP e a atualização de nomes no roadmap.
- Android `1.14.0+1016`, assinado com a mesma chave da 1.13.1. Windows `Command-Setup.exe` 1.14.0 gerado por `scripts/build-command-installer.ps1`. Publicação local (o workflow `Command Release` geraria versionCode 1000+run, abaixo do 1015 já instalado).
- Gate: `flutter test --no-pub` 354/354 PASS; `flutter analyze --no-pub --no-fatal-infos` sem erros nem warnings (78 infos); `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"` 607/607 PASS; `python scripts/check.py . --strict` PASS.

## Landing page na identidade Amethyst (2026-12-09)

- `website/landing/index.html` e `logo.svg` passam a usar os tokens e fontes do DESIGN.md (Roboto Flex, JetBrains Mono). O hero foi reformulado para "Seu PC no bolso" e os 9 cards viraram 3 faixas: controle do PC (com trackpad, energia e Wake-on-LAN), calls e lives, e casa/arquivos/dois PCs. Saíram os rótulos acima dos títulos, o brilho e as revelações ao rolar. O demo do celular usa botões acessíveis (`aria-pressed`) e uma entrada de conexão escalonada com caminho de movimento reduzido.
- Corrigido: os links de download apontavam para `Command-win-x64.zip` e `Command.apk`, ausentes na release `command-v1.13.1` (404). Agora o Windows usa `releases/latest/download/Command-Setup.exe` e o APK, o tamanho, a versão e o SHA256SUMS vêm da API do GitHub, com fallback para a página da release. O passo 1 e as notas de instalação seguem o guia (SmartScreen, fontes desconhecidas).
- Evidência: detector sem achados renderizados em 1440 e 390 px, EN e PT; detector de arquivo só com 12 diferenças esperadas de escala (fonte/raio) em relação aos tokens do app; Chrome headless confirma o demo conectado e os dados da v1.13.1. NOT_RUN: o flash dos botões de toque único (a ferramenta não captura animações iniciadas por timer), a escala `:active` e o aceite visual do proprietário. Sem publicação no GitHub Pages.
- Corrigido em 2026-12-12 (spec da PR #29): o guia de instalação e a página de build, em PT e EN, citam `Command-vX.Y.Z.apk`, `SHA256SUMS-vX.Y.Z.txt` e `Command-Setup.exe`, e dizem que o zip não é publicado. `mkdocs build --strict` PASS. `README.pt-BR.md` ainda cita os nomes antigos (fora do escopo da spec).

## Testes sem pedido de firewall (2026-12-09)

- Os testes com `WebApplicationFactory<Command.Program>` subiam a descoberta UDP e o mDNS (UDP 5353 em todas as interfaces). Cada cópia do repositório (worktree T3, `%TEMP%`, scratchpad) gerava um `testhost.exe` num caminho novo e o Firewall do Windows pedia acesso de novo. `tests/Command.Tests/TestEnvironment.cs` agora define `EnableDiscovery=false` e `EnableMdns=false` no inicializador do módulo. O app instalado não muda.
- Evidência: `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"` 607/607 PASS (SDK do sistema 10.0.405 com runtime 8.0.34; a pasta `research/upstream/.tools` não existe mais neste PC). Ausência do aviso numa cópia nova: NOT_RUN.

## Release 1.13.0 (2026-12-07)

- Consolida as PRs integradas em `main` após a `command-v1.12.1`:
  - **PR #23 (envio imediato):** início imediato da transferência e verificação SHA-256 na finalização para arquivos grandes.
  - **PR #25 (limpeza Status):** remoção de Modos de Ambiente, Rotinas e Serviços do Windows da página Status.
  - **PR #26 (energia tela/tampa):** apagar a tela e manter o notebook ativo com a tampa fechada.
  - **PR #28 (remoção gh-aw):** remoção do workflow piloto `gh-aw` (`.github/workflows/ci-doctor-piloto.*`).
- Versão Android atualizada para `1.13.0+1014` com release `command-v1.13.0` (`Command-v1.13.0.apk`).

## Tuya / Smart Life — agrupamento por cômodo, política segura e revogação (spec PR #8, 2026-12-09)

- Implementação restringe categorias verificadas `dj`, `dd`, `dc` (luzes), `cz`, `pc` (tomadas) e `kg` (interruptor); interruptores/tomadas só aceitam `Boolean`, enquanto luzes também aceitam DPs tipados seguros. A validação no bridge exige tipo compatível e valores dentro de min/max/step ou enum declarado; brilho sem suporte é recusado antes do envio. Câmeras, fechaduras e categorias desconhecidas são rejeitadas sem consulta de especificações. Cômodos aceitam o envelope `rooms` e grupos distinguem casas homônimas.
- Correções da auditoria da PR #8 (head `ac8ceba`, 2026-12-09): (1) valor ou spec malformados (JSON de outro tipo, limites/`step` como texto ou nulos, faixa invertida, estouro do decimal, componente de cor não numérico) agora voltam como recusa com mensagem (`400` no endpoint de teste), sem `InvalidOperationException`; o brilho em % não gera valor fora do `long` e a leitura de lares, cômodos, aparelhos, status e specs ignora entradas malformadas em vez de derrubar a enumeração. (2) Textos EN que faltavam no app (desvincular conta, cômodo, cor HSV, avisos do editor, "Sem cômodo") e no bridge (mensagens da política e da revogação). (3) A revogação respondia sempre `403` no Android porque exigia loopback; agora passa o configurador local ou o celular pareado com `FullControl` (chave de API autenticada também); `ViewerOnly` e requisição sem autenticação seguem recusados. (4) Corrida na revogação: a sessão em memória e o `tuya.json` são invalidados sob um lock com época; pareamento em andamento e renovação de token de conexão antiga não regravam a sessão revogada, e a reenumeração manual passa a usar o mesmo lock da conexão/revogação.
- Revogação continua limpando a configuração somente no path configurado, retorna erro se a limpeza falhar e não despareia apps OEM. Os testes usam arquivo sintético no diretório temporário.
- Evidência atual (Windows, 2026-12-09, após o merge com `origin/main` 6cb17ff): `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"` **702/702 PASS** (Tuya 136/136, incluindo as regressões novas); `flutter test --no-pub` **361/361 PASS**; `flutter analyze --no-pub --no-fatal-infos` PASS (0 erros, 0 avisos, 75 infos); `python scripts/check.py . --strict` PASS; `git diff --check` PASS.
- **NOT_RUN / gate pendente:** pareamento QR real com Smart Life/Tuya Smart, Galaxy S25 e equipamento físico autorizado, revogação em conta real (inclusive a partir do Android) e qualquer comando físico. Não marcar a fatia como concluída nem mesclar até validar no S25 e em aparelho autorizado conforme a spec; a PR permanece em rascunho.

## Seletor de apps no celular (spec da PR #24, 2026-12-06)

- Causa provada pelo código: o Kestrel escuta em `0.0.0.0` sem cabeçalhos encaminhados, então o celular chega com IP de LAN/Tailscale; `ActionPolicy.IsLocal` só aceita loopback. O schema não anunciava `/api/installed-apps`, GET/refresh respondiam 403 e a gravação de `installed:` era recusada.
- Agora a chave do pareamento (autenticação com `PairedDevice` ou `ApiKey` em `ActionsController` e `StreamDeckController`, exigindo `FullControl` para listar/atualizar inventário e editar/transferir) libera schema, inventário, refresh e movimentação/duplicação de botões `catalog_app` `installed:` válidos. O celular grava somente `catalog_app` com um único `appId` `installed:` existente no inventário e aceito por `InstalledAppLaunchPolicy`. `/execute` remoto, importação, `launch_app`, HTTP e janelas seguem restritos. Homônimos não expõem mais caminho nem argumentos.
- Mensagens distintas para não autorizado, PC sem o recurso, sem conexão e catálogo vazio; favoritos e recentes separados por endereço de PC no celular.
- Evidência: `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"` 593/593 PASS, `flutter test --no-pub` 343/343 PASS, `flutter analyze --no-pub --no-fatal-infos` PASS sem erros nem warnings (74 infos), `python scripts/check.py . --strict` PASS. Versão Android preparada em `1.12.1+1013`.
- NOT_RUN: teste físico Android → Windows (LAN e Tailscale), host bloqueado ou sem sessão interativa. Sem publicação.

## Piloto de CI com gh-aw (removido em 2026-12-07)

- Os arquivos `.github/workflows/ci-doctor-piloto.md` e `.github/workflows/ci-doctor-piloto.lock.yml` foram removidos na implementação da spec [2026-12-07-remover-workflow-gh-aw](docs/specs/2026-12-07-remover-workflow-gh-aw.md).
- O `playertwo1/Command` é público e não chama o workflow reutilizável privado de `playertwo1/gh-aw-ci-lab`; a execução do piloto sintético, quando houver, ocorre apenas no laboratório.
- Conferido em `playertwo1/Command`: a variável `GH_AW_CI_PILOT` e os segredos exclusivos do piloto (`COPILOT_*`, `GH_AW_*`) estão ausentes; os quatro segredos Android (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, `ANDROID_STORE_PASSWORD`) permanecem intactos. Execução no Command permanece **NOT_RUN**.

## Transferência de arquivos por fluxo

- O seletor e Compartilhar no Android usam fontes reabríveis por URI. A mesma folha confirma o destino, mostra apenas o progresso confirmado pelo Windows e permite retomar ou cancelar. Provedores sem tamanho conhecido ou leitura por posição recebem uma orientação para escolher uma cópia local.
- O Windows negocia a sessão por metadados, grava blocos de até 4 MiB, verifica espaço e SHA-256 e publica o resultado no destino autorizado. O limite de 100 MiB permanece nos endpoints legados. A limpeza usa o registro privado da sessão e preserva arquivos avulsos em pastas do usuário.
- A fixture sintética de 300 MiB mede o crescimento amostrado do heap gerenciado no serviço .NET e do RSS no cliente Flutter. No S25 com o Windows pareado, a matriz de 100 MiB, acima de 100 MiB, 2 GiB e acima de 4 GiB, a retomada após queda do Wi-Fi e reinício do Windows, a troca de PC e a validação visual seguem como NOT_RUN.

## Trabalho nesta branch (PR #2)
- O seletor agora substitui o campo de `catalog_app` apenas no configurador local, sem criar outra ação “Abrir app”; `/api/apps` e IDs antigos continuam ativos para clientes remotos. Descoberta lê App Paths, atalhos Start Menu e AppsFolder; snapshot é atualizado manualmente ou a cada minuto em worker, e botão valida o destino no cache. IDs usam identidade de registro/AUMID, não caminho versionado; IDs removidos exibem feedback de troca ao editar e ao pressionar no Deck.
- Shells, scripts e utilitários internos não entram no catálogo. `InstalledAppLaunchPolicy` recusa o executável, a extensão ou os argumentos antes de gravar o snapshot, e o mesmo critério vale no `Find`, no `Press` do celular e no lançador. Ficam de fora cmd/git-cmd, PowerShell/pwsh (incluindo o pacote `Microsoft.PowerShell` do AppsFolder), wscript/cscript/mshta, wsl/bash, .bat/.cmd/.vbs/.ps1/.hta e equivalentes, control.exe/rundll32, .chm, IEDIAGCMD, mmc/.msc, msiexec, regedit e desinstaladores. Apps Win32 comuns e os demais AppsFolder, como Configurações, continuam.
- Evidência desta correção (2026-11-30): `dotnet test tests/Command.Tests/Command.Tests.csproj -c Release` 475/475 PASS, com o build Release do `CommandPC` no mesmo comando; `flutter test --no-pub` 269/269 PASS; `flutter analyze --no-pub --no-fatal-infos` PASS com 72 infos. Leitura do inventário neste PC, sem executar apps: catálogo deduplicado 234 (Win32 175, Store 59). Nas fontes, a política recusou 54 de 371 candidatos: cmd.exe 8, pwsh.exe 7, powershell.exe 5, wsl.exe 4, iediagcmd.exe 4, .chm 3, desinstaladores 3, powershell_ise.exe 2, msiexec.exe 2, .msc 9, e 1 de cada entre conhost.exe, control.exe, git-cmd.exe, mmc.exe, regedit.exe, wscript.exe e o pacote PowerShell. A pasta `Start Menu\Programas` negou acesso e foi ignorada.
- Decisão conservadora Command#2 (2026-11-30): Windows Terminal (`wt`/`wt.exe`), Git Bash (`git-bash.exe`), launchers WSL (`wsl`, bash, executáveis de distro e AUMIDs de Ubuntu/Debian/Kali/openSUSE), e runtimes interativos (`python`/`python.exe` e `node`/`node.exe`) ficam fora do picker por serem acionáveis remotamente pelo telefone pareado. A mesma política case-insensitive filtra caminhos, nomes sem extensão, argumentos inclusive quoted e AUMIDs no catálogo, no `Find`/seleção e na rota `/api/streamdeck/press`; a guarda do launcher permanece como última barreira. Apps comuns (incluindo Calculadora, Spotify e WhatsApp) e AUMIDs Store sem marcador de shell permanecem permitidos. Evidência deste checkout: `dotnet build CommandPC/CommandPC.csproj -c Release` PASS (0 avisos/erros); `dotnet test tests/Command.Tests/Command.Tests.csproj -c Release` PASS (499/499; aviso anulável preexistente em `DeckSelectorOptionsTests.cs`). Flutter não foi alterado nem reexecutado; permanece como evidência do head anterior: analyze PASS com 72 infos e testes 269/269 PASS. Nenhum app real foi iniciado.
- Refinamento do seletor, ícones nativos e navegação (2026-11-30): `InstalledAppDiscoveryService` agora prioriza atalhos do Menu Iniciar antes de `App Paths` (preservando nomes amigáveis como "Google Chrome"), bloqueia `.dll` (ex.: `dfshim.dll`), libera objetos COM e extrai ícones nativos em cache (`ExtractAssociatedIcon` para Win32 e `IShellItemImageFactory` para `shell:AppsFolder` Store/MSIX, com fallback `null` → ícone padrão `Icons.apps`). No Flutter, `InstalledAppPickerDialog`/`InstalledAppPickerLogic` agrupam `Favoritos`, `Recentes` (em ordem de recência) e `Todos os apps` sem duplicação apenas com busca vazia, preservam o ranqueamento exato/prefixo/contido sobre o nome principal (sem o sufixo ` — Kind`) quando há texto, suportam setas/Enter/Esc diretamente no foco de busca com scroll automático e atualização local, e `ActionPicker` trava `catalog_app` com prefixo `installed:` em clientes remotos. `SchemaActionForm` evita falso "App não encontrado" durante carregamento e sugere rótulo/ícone ao selecionar sem iniciar apps. Evidência atual: `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"` PASS (498/498); `flutter analyze --no-pub --no-fatal-infos` PASS (72 infos preexistentes, 0 erros/warnings); `flutter test --no-pub` PASS (274/274, incluindo 10 testes em `installed_app_picker_test.dart`); `flutter build web --release --no-pub` PASS; `python scripts/check.py . --strict` PASS; leitura real do inventário neste Windows sem iniciar apps: 187 apps (131 Win32 com 131 ícones, 56 Microsoft Store com 56 ícones; ~3,6s frio / ~1,6s em cache).
- Validação manual visual do configurador no navegador, abertura real de Win32 e Store pelo botão salvo, e acionamento pelo telefone: NOT_RUN. Os testes automatizados usam fixtures/fakes e não iniciam processos reais.

## Deck no celular e no configurador (PR #18)

- Implementa a proposta #4. Duplicar cria um novo ID. Mover mantém o ID e as referências por identidade. As revisões recusam edições concorrentes e a gravação dos perfis envolvidos ocorre em uma única troca de arquivo.
- O modo de edição do celular oferece menu e arraste para célula livre. O configurador usa a mesma operação tipada. Homologação S25/configurador com dois PCs e perfis fictícios: NOT_RUN.

## CI
- 2026-12-04: `Command Release #10` falhou em `assembleRelease` (Gradle 8.14.0 abaixo do mínimo 9.3.1 da versão de Flutter usada naquele runner). A PR #3 fixou Flutter 3.47.8; CI #60 passou após o merge, mas não compilava APK. Esta branch roda `flutter build apk --release` no CI, com JDK 17 e assinatura de desenvolvimento, sem secrets ou publicação. Validação do novo job: `NOT_RUN` até a primeira execução. Release oficial não reexecutada.
- O push da 1.6.1 falhou no analyzer (`223e2e1`). O CI seguinte passou no analyzer e falhou em `screenshot_editor_test`: o arrasto no centro do canvas não acertava o detector. O canvas de anotação agora preenche a área e recebe o gesto.

## O que funciona hoje (confirmado no código)
- **Ambientes & Rotinas Customizáveis (Fase R4):** Exclusão e customização desbloqueadas para qualquer rotina (incluindo os 3 presets de fábrica); persistência automática das rotinas no PC em `%AppData%\Command\routines.json`; construtor de rotinas expandido com catálogo dinâmico de aplicativos autorizados, atalhos do teclado (`system.shortcut`), controle multimídia (`media.control`), energia (`power.action`) e pausas configuráveis (`delay`); menu de contexto no app móvel com opções de Editar, Duplicar e Excluir (com confirmação explícita).
- **Desktop Remoto Integrado (Fase R3):** Captura Full-DPI nativa sem cortes via Win32 `GetDeviceCaps` (`DESKTOPHORZRES`/`DESKTOPVERTRES`), vídeo MJPEG ao vivo embutido no fundo do Trackpad e Teclado remoto no celular, com modo híbrido (`Trackpad Relativo` vs `Toque Direto` com coordenadas normalizadas e ripple visual), pausa de vídeo para economia de banda/bateria e atalhos rápidos de teclado.
- **Identidade Visual Android Oficial (Release v1.6.0):** Nome e rotulagem "Command" em 100% dos manifests, strings e packaging; ícone adaptativo Amethyst (`#13101B`, `#1E1829`, `#A78BFA`) gerado para todas as densidades de tela (mdpi, hdpi, xhdpi, xxhdpi, xxxhdpi) a partir do `logo.png` oficial; instalador Windows `Command-Setup.exe` v1.6.0 e APK release sincronizados.
- **Multi-PC Simultâneo:** Monitoramento paralelo, alternância transparente e execução de rotinas e ações direcionadas para até dois PCs salvos.
- **Dashboard (Fase C0):** A StatusPage não mostra mais o card "Ações Autorizadas" e não busca o catálogo de apps ao abrir. O catálogo continua no Stream Deck e nas rotinas. Encerrar um app pelo comando rápido ainda pede confirmação.
- **Controle de Energia (Fase W2):** Bloquear, suspender, desligar e reiniciar no card do app, com confirmação explícita. Desligar e reiniciar usam `ExitWindowsEx` e `SeShutdownPrivilege`. Wake-on-LAN e Modo Dock continuam no mesmo card. Rotinas seguem limitadas a bloquear e suspender.
- **Temperatura (Fase T1):** A leitura tenta LibreHardwareMonitor e, se faltar CPU ou GPU, usa a zona ACPI (WMI) e o driver da placa (NVAPI ou ADL), sem pedir admin. Amostra a cada 3 s. O card "Meus 2 PCs" mostra CPU e GPU com verde até 60°C, âmbar até 80°C e vermelho acima. Acima de 85°C o card avisa e o banner de saúde continua crítico. O botão de temperatura do deck usa o mesmo valor.
- **Stream Deck (Fase K0):** Cor HEX com opacidade, ícones por categoria, PNG/SVG/GIF, rótulo de 8–18 px com alinhamento e opção de ocultar, cantos, borda e vibração. Grade fixa 2–8 × 2–6, espaço 4–24, margem, fundo em cor, gradiente ou imagem. Widgets de CPU, RAM, GPU, temperatura, relógio e faixa em reprodução com play/pausa e faixa. No celular dá para gravar atalho da allowlist (`Ctrl+C`, `Win+D`) e app do catálogo. Caminho livre de programa, janela e HTTP continuam só no configurador do PC.
- **Stream Deck:** Grades dinâmicas de botões com ações do sistema, controle de volume de áudio por dispositivo, lançamento de aplicativos autorizados e telemetria básica.
- **Transferência Segura de Arquivos:** Envio e recebimento restritos a pastas autorizadas, validação de integridade por hash SHA-256 e suporte a transferências retomáveis.

## Última atividade
- **Abas do backup criptografado (2026-11-08):** abas Exportar/Restaurar ampliadas para 88 dp, ícones para 24 dp e texto usando o estilo `titleMedium`. `dart format` e `git diff --check` PASS; testes Flutter e validação visual no dispositivo `NOT_RUN`.
- **Editor de capturas (2026-11-08):** `ScreenshotViewerPage` explicita o fluxo de edição com ferramentas segmentadas, seletor de cor acessível e canvas enquadrado nas superfícies Command; desenho, zoom/movimento, desfazer, limpar e compartilhar permanecem no mesmo fluxo. `dart format`, `git diff --check` e detector Impeccable PASS. Testes Flutter e revisão visual em dispositivo `NOT_RUN` (emuladores disponíveis estavam desconectados).
- **Release 1.8.0 (2026-11-07):** publicada em [GitHub](https://github.com/playertwo1/Command/releases/tag/command-v1.8.0), incluindo consulta manual de atualização Android em Configurações e os pacotes Windows. Workflow #5 PASS: .NET 412/412, Flutter 264/264, builds Windows e APK assinado. `flutter analyze --no-fatal-infos` PASS (73 infos preexistentes); build Android de release PASS. APK `br.com.guimaraesdona.companion`, versionName `1.8.0`, versionCode `1005` (`1000 + GITHUB_RUN_NUMBER`), SHA-256 `a3ab5a93bad61a317a7e944c2fab1e39b676ec2c467758f23accd6fdfd3ef508`, certificado SHA-256 `41ac07a5b272d0e96473b19d8faddbe7353349f69e8d732a4c8e532e6901e757`. Instalação no aparelho: `NOT_RUN` com segurança — o app instalado é `1.6.2+17`, assinado como Android Debug (`8d790199900940a2cae1f2071f121cfa3badf5e4d72b26c29a3002a272eabeaa`); o instalador oficial tem assinatura diferente e substituir exige desinstalar, o que pode apagar dados locais. Validação visual no celular: `NOT_RUN`.
- **Release 1.7.1 (2026-11-07):** publicada em [GitHub](https://github.com/playertwo1/Command/releases/tag/command-v1.7.1) com APK Android, instalador/ZIP Windows e feed Velopack. Release pipeline: .NET 412/412 e Flutter 264/264; build Windows e APK Android assinado PASS. APK confirmado com versionName 1.7.1, versionCode 4 (1.7.0 era 3), mesmo applicationId e certificado de assinatura. APK SHA-256 `8d10347a1c2214ac3710276fb013ebeb9e316d748be4833b590c577a597fe906`; Setup SHA-256 `c8a4d1f950baddad0ae8729607381f78c0833695c7800c6fb36df0f3ff8be296`; assinatura Authenticode do Setup: `NotSigned`. Instalação real do APK e atualização automática do PC: NOT_RUN. GitHub Pages após o push da renomeação: deploy falhou com HTTP 404 ao criar o deployment; habilitação/configuração do GitHub Pages pendente; build estrito da documentação passou.
- **Limpeza de marca e nomes internos (2026-11-06):** Projeto Windows renomeado para `CommandPC/CommandPC.csproj`, solução `Command.sln`, testes `Command.Tests` e cliente Flutter `CommandClient` no pacote `command`; nomes visíveis do app, tray, site e fluxos de desenvolvimento usam Command. Permanecem ativos os leitores/migradores dos formatos e identificadores antigos, além das atribuições legais e do histórico. `dotnet build Command.sln -c Release` PASS (um aviso anulável preexistente em `DeckSelectorOptionsTests.cs`); `flutter build web --release` PASS; `git diff --check` PASS. Verificações adicionais: dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop" PASS (412/412); flutter analyze --no-fatal-infos PASS (73 infos, sem erros); flutter test PASS (264/264); python scripts/check.py . --strict PASS (0 falhas/avisos); python -m mkdocs build --strict PASS (aviso não fatal do Material sobre MkDocs 2.0).
- **Nome do processo e ícone do Windows (2026-11-06):** Assembly/output renomeado para `Command.exe`; o pacote Velopack mantém PackId `CommandPC` e usa `Command.exe` como `mainExe`. A migração atualiza a entrada `Command` de inicialização automática somente se ela apontar para o antigo `DroidDeck.exe` na mesma pasta; a desinstalação também reconhece esse caminho legado. O ícone embarcado usa o mesmo `volume-_2_.ico` gerado da arte do launcher Android, e o tray extrai o ícone associado ao executável. Instalador local 1.7.0 gerado e instalado; SHA-256 `e4066d8945626c0e865ce353b922b8e73bec54c1c1c5fe930e7c0a8e2fe05e4f`, assinatura `NotSigned`. Verificados processo `Command.exe`, metadados `Command` e migração da chave Run. Inspeção visual pós-instalação no Gerenciador de Tarefas e no tray: `NOT_RUN`. Alteração não publicada; a release GitHub 1.7.0 mantém o pacote antigo até uma próxima release.
- **Correção R4 — exclusão da última rotina (2026-11-06):** a lista vazia do Bridge agora permanece vazia no app e após reiniciar o serviço; uma falha no GET de atualização mantém a lista já exibida. Testes: Flutter `workspace_routines_test.dart` 10/10 PASS; `RoutineServiceTests` 9/9 PASS. APK debug instalado incrementalmente e aberto no celular; exclusão pela UI no aparelho: `NOT_RUN` (Maestro não conseguiu alcançar o seletor de ação no construtor; nenhuma rotina existente foi alterada).
- **Release 1.7.0 e repo público (2026-11-05):** repo `playertwo1/Command` público após remover 3 capturas de tela do histórico (reescrito, SHAs novos; backup em `_local_only/`). Release `command-v1.7.0` com feed Velopack: o exe passa a atualizar sozinho a partir dela (`AppUpdater.UpdateChecksEnabled = true`; a instalação antiga 1.6.2 foi atualizada manualmente no PC principal em 2026-11-06). Temperatura da CPU sem admin (contador de zona térmica) com HWiNFO Shared Memory como último recurso; card "Histórico de Temperatura (60s)"; atalhos Grok Bot, Orca e Hermes no catálogo. `dotnet test` 416/416 PASS. Instalação no PC principal: atualização manual 1.6.2 → 1.7.0 em 2026-11-06; SHA-256 do instalador conferido com o digest da release (4535634d1d9b4acef9864ea6ee3ba1a2c9424c85369be76d716c96e057830da4) e versão do binário/registro 1.7.0. Atualização automática para uma release futura e leitura de temperatura em máquina física: `NOT_RUN`. Pendente: pedir ao suporte do GitHub a remoção dos commits antigos em cache (refs ocultas do PR #1); e-mails de autores e IP de LAN seguem no histórico.
- **Ícone Command com volume 3D (2026-11-05):** [`generate_command_icons.py`](scripts/generate_command_icons.py) aplica camadas, luz e sombra à arte usada pelo launcher Android e gera o mesmo `.ico` para o executável e o tray. O ícone adaptativo deriva dessa arte dentro da zona segura. `dotnet build CommandPC/CommandPC.csproj -c Release --no-restore` PASS (0 avisos/erros); `flutter build apk --debug` PASS (avisos de compatibilidade futura do Gradle/AGP/Kotlin). Prévia da arte revisada; tray em execução real e launcher instalado em celular: `NOT_RUN`.
- **Fase T1 concluída:**
  - [`HardwareSensorProvider.cs`](file:///c:/Users/notefael/projetos/Command/CommandPC/Services/HardwareSensorProvider.cs) completa a leitura com ACPI, NVAPI e ADL. [`pc_dashboard_card.dart`](file:///c:/Users/notefael/projetos/Command/app/lib/src/home/pc_dashboard_card.dart) mostra as duas temperaturas.
  - Testes: `dotnet test` 405/405 PASS; `flutter test` 259/259 PASS. Leitura confirmada numa máquina física: `NOT_RUN`.
- **Fase K0 concluída:**
  - Visual do botão, fundo do perfil e widgets vivos no app. Atalho remoto só passa se `KeyAllowlist` aceitar a tecla; `catalog_app` segue sem caminho livre.
  - Testes: `dotnet test` 403/403 PASS; `flutter test` 258/258 PASS.
- **Fase C0 concluída e início da K0:**
  - Removido o card e o ciclo `getApps()` da [`status_page.dart`](file:///c:/Users/notefael/projetos/Command/app/lib/src/home/status_page.dart). `AppCatalogService` e os endpoints permanecem.
  - Editor do deck: campo HEX e opacidade. Perfil: `useCustomGrid` com limites 2–8 × 2–6, no app e em `DeckProfile`.
  - Testes desta rodada: `dotnet test` 402/402 PASS; testes Flutter dos arquivos tocados PASS (`deck_models_test`, `app_catalog_and_jobs_test`, `fault_tolerance_and_visual_test`). Suíte Flutter inteira desta rodada: `NOT_RUN`. Análise dos arquivos tocados: 0 erros e 0 warnings; os `info` listados já existiam.
- **Fase W2 concluída:**
  - Backend: [`PowerControlService.cs`](file:///c:/Users/notefael/projetos/Command/CommandPC/Services/PowerControlService.cs) aceita `shutdown` e `restart` só com `confirmed: true`, audita `system.shutdown` / `system.restart` no `JobHistoryService` e chama `WindowsProvider.TryExitWindows` quando a Bridge está em execução nativa. [`PowerController.cs`](file:///c:/Users/notefael/projetos/Command/CommandPC/Controllers/PowerController.cs) ganhou `POST /api/power/shutdown` e `POST /api/power/restart`. A Bridge liga `AllowNativeExecution`; os testes unitários continuam simulados.
  - Mobile: [`power_control_card.dart`](file:///c:/Users/notefael/projetos/Command/app/lib/src/power/power_control_card.dart) tem "Desligar PC" e "Reiniciar PC". O diálogo nomeia o PC-alvo e avisa que a sessão será encerrada.
  - Testes desta rodada: `dotnet test` 402/402 PASS; `flutter test` 253/253 PASS; `flutter analyze` nos três arquivos Dart tocados sem issues. A análise do app inteiro segue com 74 `info` pré-existentes, 0 erros e 0 warnings. `python scripts/check.py . --strict` PASS (0 falhas, 0 avisos). Desligar ou reiniciar um PC real: `NOT_RUN`.
- **Fase R4 concluída:**
  - Backend: [`RoutinesController.cs`](file:///c:/Users/notefael/projetos/Command/CommandPC/Controllers/RoutinesController.cs) e [`RoutineService.cs`](file:///c:/Users/notefael/projetos/Command/CommandPC/Services/RoutineService.cs) atualizados permitindo exclusão e edição de qualquer rotina (inclusive presets padrão), persistência de rotinas no disco (`routines.json`) e expansão de ações permitidas (`system.shortcut`, `media.control`, `power.action`).
  - Mobile: [`routine_builder_page.dart`](file:///c:/Users/notefael/projetos/Command/app/lib/src/routines/routine_builder_page.dart) com catálogo dinâmico de apps, atalhos predefinidos e customizados, ações multimídia e de energia; [`workspace_routines_card.dart`](file:///c:/Users/notefael/projetos/Command/app/lib/src/routines/workspace_routines_card.dart) com menu popup (Editar, Duplicar, Excluir com diálogo de confirmação).
  - Identidade Android: Geração de todos os ícones `ic_launcher` e `ic_launcher_foreground` a partir de `logo.png`, eliminando o ícone padrão do Flutter no instalador do Android.
  - Testes: Suíte C# atualizada com 400/400 testes PASS (`RoutineServiceTests` e `ScreenStreamSpikeTests`), testes Flutter com 8/8 PASS em `workspace_routines_test.dart`, `flutter analyze` 0 erros/avisos, e governança `python scripts/check.py . --strict` com 0 falhas e 0 avisos.

## Próxima ação
- **H0 concluída** por confirmação humana do proprietário (2026-11-03), sem logs detalhados anexados. Próximo: I0.1 (varredura de segredos no histórico) e, só depois, decisão sobre I0.7 (repo público).
- Itens `AVALIAR` continuam fora de implementação até uma decisão explícita. A onda v2.0 e o backlog de ideias foram removidos do roadmap a pedido do proprietário (2026-11-03).

## Bloqueios e aprovações humanas
- Nenhum bloqueio técnico. Homologação física dos dois PCs reais: confirmada pelo proprietário em 2026-11-03.

## Divergências entre roadmap e implementação
- Nenhuma divergência ativa no escopo v1.6.

---

## Histórico consolidado de marcos anteriores
- **v1.6.0 (2026-11-02):** Release oficial com identidade visual Command completa no Android e no Windows; publicação no GitHub; 399 testes C# e 247 testes Flutter PASS.
- **v1.5.0 (2026-10-26):** Publicada no GitHub (`tag: command-v1.5.0`); consolidação de Multi-PC paralelo, controle remoto de mouse/teclado e transferências de arquivos retomáveis.
- **v1.1.2 (2026-10-25):** Correção de sincronização reativa e recuperação dos dois perfis pareados; 100% funcional nos dois PCs físicos.
- **v1.0.0 (2026-10-20):** Permissões granulares por dispositivo, backup criptografado AES-256-GCM, instalador Velopack e auto-diagnóstico de estabilidade.
- **v0.1–v0.6 (2026-10-12 a 2026-10-20):** MVP inicial, telemetria em tempo real, screenshots manuais, catálogo de apps autorizados e rotinas locais. Documentos detalhados em `docs/history/`.
