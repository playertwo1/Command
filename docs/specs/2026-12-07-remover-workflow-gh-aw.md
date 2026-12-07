# Spec: remover o workflow gh-aw instalado no Command

**Repositório:** `playertwo1/Command`  
**Prioridade:** P (o lock compilado está versionado num repositório público; o piloto nunca chegou a rodar)  
**Estado:** READY (só especificação; a implementação fica para outro responsável)  
**Origem:** o Rafael aprovou em 07/12/2026, às 11h03 (horário de Brasília), com as palavras «Sim, abrir PR com spec no Command para remover o workflow gh-aw instalado», relé pelo Central. Segue o desenho do PR de spec [gh-aw-ci-lab #1](https://github.com/playertwo1/gh-aw-ci-lab/pull/1): um repositório público não pode chamar o workflow reutilizável privado do laboratório, então o Command não deve continuar hospedando a cópia executável.  
**Conferido no `main` em `74dced140bf7d7eb3d75f328381d794421d5308f` (`docs(readme): atualizar seção de download para release command-v1.12.1`, 07/12/2026).** Os dois arquivos de workflow e a seção do `STATE.md` introduzidos pelo PR #20 continuam iguais no `main`.  
**Este PR não contém implementação.** Abre apenas este documento. Não apaga o workflow, não altera variáveis nem segredos, e não mexe em `.github/workflows/`.

## Problema

O PR [#20](https://github.com/playertwo1/Command/pull/20) (`679a28dc8f857781470554822d43402784443f6c`, mesclado em 05/12/2026) instalou no Command um piloto sintético de CI com gh-aw, inclusive o `.lock.yml` compilado em `.github/workflows/`. O Command é **público**. A implementação canônica do piloto passa a viver em `playertwo1/gh-aw-ci-lab`, que é **privado**. Pelas regras do GitHub Actions, um repositório público não pode chamar um workflow reutilizável privado, então essa cópia no Command nunca vai virar um chamador do laboratório.

Além disso, a fonte do Command não declara `github: false`. O lock compilado, visível no repositório público, habilita o MCP GitHub com um conjunto amplo de ferramentas de leitura. O piloto está desligado por padrão e nunca teve execução registrada, mas o arquivo instalado já expõe esse contrato.

A correção é remover do Command os arquivos executáveis do piloto e atualizar a documentação, para o único lugar de execução passar a ser o laboratório. A remoção em si fica para outro PR, a partir desta spec.

## O que o PR #20 instalou

Conferido pelos arquivos do próprio PR #20 e pelo `main` atual. Não há `.gitattributes` específico, nem `actions-lock`, nem arquivo em `.github/aw/`. O `.gitattributes` da raiz só define fim de linha e tipos binários; a última alteração relevante é anterior (commit `acaab9a1`, 13/10/2026) e não cita o piloto.

| Arquivo | No PR #20 | O que fazer na implementação |
| --- | --- | --- |
| `.github/workflows/ci-doctor-piloto.lock.yml` | Adicionado (2036 linhas). Compilado com gh-aw v1.2.2. | **Apagar.** |
| `.github/workflows/ci-doctor-piloto.md` | Adicionado (77 linhas). Fonte do agente. | **Apagar.** |
| `STATE.md` | Modificado: inserida a seção «Piloto de CI com gh-aw (2026-12-04)» (7 linhas). | **Atualizar** a seção; não apagar o arquivo. |

Nenhum outro arquivo do PR #20. Os workflows que devem permanecer intactos são `.github/workflows/ci.yml`, `android-apk-build.yml`, `pages.yml` e `release.yml`, além dos que estão em `CommandPC/.github/workflows/` e `app/.github/workflows/`.

### Por que remover

1. **Chamada ao laboratório é impossível.** O Command é público e o `gh-aw-ci-lab` é privado. A [referência de reuso do Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/reusing-workflow-configurations) restringe chamadores públicos a workflows reutilizáveis públicos. Manter o lock local não aproxima o Command do modelo canônico; só deixa uma segunda implementação no repo de produto.
2. **O lock público expõe o MCP GitHub de leitura.** A fonte declara `checkout: false`, `bash: false` e `cli-proxy: false`, mas **não** declara `github: false`. O manifesto do lock lista o servidor MCP `github` com ferramentas como `search_code`, `get_file_contents`, leitura de issues, PRs, commits e releases, e inclui a imagem `github/github-mcp-server`. No laboratório, com `github: false`, esse MCP não aparece. Se a variável de opt-in for ligada, o agente passaria a ter esse canal no repositório público.
3. **Outros resíduos do compilador no lock.** `safe_outputs` e `conclusion` declaram `issues: write` (a fonte pede até uma issue pública de simulação). O job `activation` faz checkout esparso de `.github`, `.agents` e pastas de agentes; o `detection` faz checkout completo. Há cron semanal (`37 14 * * 1`) atrás da trava `GH_AW_CI_PILOT`. Nada disso deve permanecer no Command.

A execução do piloto no Command está **NOT_RUN**: `gh run list --workflow ci-doctor-piloto.lock.yml` voltou vazio em 07/12/2026. A variável de opt-in também não está definida hoje. Mesmo assim o lock e a fonte devem sair.

## Variável e segredos (listar; não alterar neste PR nem no de implementação até o workflow ter sido removido)

Nada abaixo deve ser criado, editado ou apagado **neste** PR de spec. No PR de implementação, apagar primeiro os dois arquivos de workflow e atualizar o `STATE.md`. Só depois, e só o que for exclusivo do piloto, limpar configurações pelas Settings do repositório (isso não entra no git).

### Variável de repositório

- `GH_AW_CI_PILOT` — trava de opt-in do job de ativação (`if: vars.GH_AW_CI_PILOT == 'true' && …`). Sem ela (ou com valor diferente de `true`), o agente não inicia.

Conferido em 07/12/2026 com `gh variable list --repo playertwo1/Command`: o repositório **não tem nenhuma variável**. A trava nunca foi ligada. Depois de apagar os workflows, **confirmar que essa variável continua ausente**. Se alguém a tiver criado no meio tempo, removê-la. Não criar a variável só para depois apagá-la.

O lock também *referencia* variáveis opcionais injetadas pelo compilador (`GH_AW_DEFAULT_MAX_DAILY_AI_CREDITS`, `GH_AW_DEFAULT_MODEL_COPILOT`, `GH_AW_OTLP_LOGS_ENABLED`, `GH_AW_RUNTIME_FEATURES`, entre outras). Elas **não existem** hoje no Command. Não criá-las. Se alguma tiver sido criada só para o piloto, removê-la depois da exclusão dos arquivos; se não existir, não há o que limpar.

### Segredos

O manifesto do lock cita estes nomes:

- `COPILOT_GITHUB_TOKEN` — credencial do engine Copilot, exigida na primeira execução.
- `GH_AW_GITHUB_TOKEN` e `GH_AW_GITHUB_MCP_SERVER_TOKEN` — tokens opcionais injetados pelo compilador.
- `GH_AW_DEFAULT_OTLP_ENDPOINT` e `GH_AW_DEFAULT_OTLP_HEADERS` — telemetria OTLP opcional.
- `GITHUB_TOKEN` — token automático do Actions. **Não apagar e não rotacionar por causa deste piloto.**

Conferido em 07/12/2026 com `gh secret list --repo playertwo1/Command`: os únicos segredos presentes são `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` e `ANDROID_STORE_PASSWORD` (assinatura do app, de 05/11/2026). **Nenhum** dos segredos `COPILOT_*` / `GH_AW_*` está configurado. Depois de apagar os workflows, confirmar que eles continuam ausentes. Se algum tiver sido criado só para o piloto, removê-lo. **Não mexer nos quatro segredos Android.**

## Documentação a atualizar

Só há um documento no `main` com a seção do piloto: `STATE.md`.

Substituir a seção «Piloto de CI com gh-aw (2026-12-04)» (hoje ainda diz «PR em rascunho», o que já estava desatualizado depois do merge do #20) por um registro curto de que:

- os arquivos `.github/workflows/ci-doctor-piloto.md` e `.github/workflows/ci-doctor-piloto.lock.yml` foram removidos;
- o Command, sendo público, não chama o workflow reutilizável de `playertwo1/gh-aw-ci-lab` (privado);
- a execução do piloto sintético, quando houver, ocorre só no laboratório;
- a variável `GH_AW_CI_PILOT` e os segredos exclusivos do piloto, se existirem, devem ter sido conferidos e limpos depois da remoção, sem tocar nos segredos Android.

Não apagar o restante do `STATE.md`. Não criar um README novo só para isso. Não alterar a subseção «CI» mais abaixo no mesmo arquivo (ela trata do job real de `flutter build apk` e da PR #3; não é o piloto gh-aw). Não foram encontradas outras menções a `ci-doctor-piloto` ou `GH_AW_CI_PILOT` em README ou docs no `main` conferido.

## Como apagar os workflows

Apagar arquivos em `.github/workflows/` exige um token com o escopo **`workflow`**, ou a edição pela interface do GitHub. O token habitual desta automação tem `repo`, mas **não** tem `workflow`; um push que só remova o `.lock.yml` / `.md` tende a ser recusado. O responsável pela implementação deve usar um token com esse escopo ou gravar a remoção pela interface. Não adulterar o conteúdo do lock para «esvaziar» o workflow, nem renomeá-lo para fora de `.github/workflows/` como atalho.

## Testes de regressão

Descrever o cenário; **não** escrever teste neste PR. A execução do piloto no Command permanece **NOT_RUN**.

- [ ] No `main` (ou na branch de implementação), `ci-doctor-piloto.md` e `ci-doctor-piloto.lock.yml` não existem mais em `.github/workflows/`.
- [ ] `ci.yml`, `android-apk-build.yml`, `pages.yml` e `release.yml` (e os workflows em `CommandPC/` e `app/`) continuam iguais, salvo mudança alheia já mesclada.
- [ ] `STATE.md` descreve a remoção e aponta o laboratório; o restante do arquivo permanece.
- [ ] `gh variable list` e `gh secret list` no Command: `GH_AW_CI_PILOT` e os segredos `COPILOT_*` / `GH_AW_*` ausentes; os quatro segredos Android intactos.
- [ ] Não é necessário rodar `dotnet test` nem `flutter test` por esta remoção (não há mudança de app). Se o responsável quiser uma checagem mínima do CI de produto, isso é opcional e pode estar bloqueado pela cobrança do GitHub Actions; nesse caso registrar **NOT_RUN**.

## Critérios de aceitação

- [ ] AC-01. Este PR de spec contém só `docs/specs/2026-12-07-remover-workflow-gh-aw.md`. A remoção é outro PR.
- [ ] AC-02. O PR de implementação apaga `.github/workflows/ci-doctor-piloto.md` e `.github/workflows/ci-doctor-piloto.lock.yml`, e mais nenhum outro workflow.
- [ ] AC-03. `STATE.md` é atualizado conforme a seção de documentação acima, sem apagar outras seções.
- [ ] AC-04. Nenhuma variável e nenhum segredo são alterados neste PR de spec. Depois da remoção dos arquivos, confirma-se a ausência de `GH_AW_CI_PILOT` e dos segredos exclusivos do piloto, sem tocar nos segredos Android nem no `GITHUB_TOKEN`.
- [ ] AC-05. Não há merge neste PR de spec. Não se instala chamador `uses: playertwo1/gh-aw-ci-lab/...` no Command (o Actions recusaria, porque o Command é público e o laboratório é privado).
- [ ] AC-06. O PR de implementação consegue gravar a exclusão dos workflows com token que tenha escopo `workflow`, ou pela interface do GitHub.

## Riscos

- Um push sem o escopo `workflow` falha ao apagar os arquivos de `.github/workflows/`. Não contornar isso esvaziando o lock ou movendo o arquivo.
- Apagar o workflow errado quebraria o CI, o APK, o Pages ou o release. A lista do que permanece está acima.
- Mexer nos segredos Android quebraria a assinatura do app. Eles não fazem parte deste piloto.
- Recolocar um lock compilado no Command, ou tornar o `gh-aw-ci-lab` público só para este chamador, reabre o problema que esta remoção fecha e exige um sim novo do Rafael.
- Se `GH_AW_CI_PILOT` for ligada **antes** da remoção, o cron ou um dispatch poderiam disparar o piloto no repo público. Hoje a variável não existe e não há runs; na implementação, apagar os arquivos primeiro.

## Fora de escopo

- Implementação neste PR (este arquivo é a entrega).
- Abrir ou alterar PRs em `orbit-pj`, `whatsapp-pj-mcp` ou `lumen`.
- Atualizar o gh-aw, recompilar o lock, ou instalar um chamador no Command.
- Mudar a visibilidade do `gh-aw-ci-lab`, merge, tag ou disparo de workflow.
- Limpar variáveis ou segredos neste PR (só listados; a limpeza, se ainda for necessária, é posterior à remoção dos arquivos).
- Alterar o CI real de build/teste/release do Command.

## Tamanho

P: apagar dois arquivos de workflow e atualizar um trecho do `STATE.md`.
