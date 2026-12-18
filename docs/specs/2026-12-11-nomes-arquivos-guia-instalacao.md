# Spec: corrigir os nomes dos arquivos de download no guia de instalação

> **Implementada em #34** (2026-12-12). O texto abaixo é o registro da spec como foi escrita.

**Repositório:** `playertwo1/Command`  
**Tipo:** bug de documentação · tamanho P  
**Estado:** READY (só especificação; a implementação fica para outro agente)  
**Origem:** achado 2 da auditoria diária de 10/12/2026 do Revisor de PR. O Rafael aprovou em 11/12/2026 com as palavras exatas «Sim, abrir PR com spec no Command para corrigir os nomes dos arquivos no guia de instalação». O achado de segurança da chave mestra (achado 1 da mesma auditoria) **não** foi aprovado e não faz parte desta spec.  
**Conferido no `main` em `05439db4f55a089f8c1a0d2d2b5ae5c762646bfc` (`chore(release): 1.15.0`, 09/12/2026).**  
**Este PR não contém implementação.** Abre apenas este documento. Não altera os `.md` do site, nem README, nem workflows.

## Problema

O site de documentação está no ar desde 09/12/2026 em `https://playertwo1.github.io/Command/`. O guia de instalação manda baixar arquivos que **não existem** na release atual:

- o APK é citado como **`Command.apk`**, mas a release publica o APK com a versão no nome, **`Command-v1.15.0.apk`**;
- a nota "Prefere sem instalar?" diz que a release traz o **`Command-win-x64.zip`**, mas esse zip não é publicado.

Quem segue o guia procura um arquivo pelo nome e não o encontra na página da release. A página de desenvolvedores ("Compilando do código", seção Releases) repete os mesmos nomes antigos e descreve um processo de publicação que não é o usado nas releases recentes.

## Evidência

Conferido em 11/12/2026 (horário de Brasília), só leitura.

### Arquivos realmente publicados

`gh release view --repo playertwo1/Command` (release mais recente): `command-v1.15.0`, "Command v1.15.0", publicada em 09/12/2026 às 22h12 (Brasília). Anexos:

| Release | Anexos |
|---|---|
| `command-v1.15.0` (mais recente) | `Command-Setup.exe`, `Command-v1.15.0.apk`, `SHA256SUMS-v1.15.0.txt` |
| `command-v1.14.0` | `Command-Setup.exe`, `Command-v1.14.0.apk`, `SHA256SUMS-v1.14.0.txt` |
| `command-v1.13.1` | `Command-Setup.exe`, `Command-Setup.exe.sha256`, `Command-v1.13.1.apk`, `SHA256SUMS-v1.13.1.txt` |
| `command-v1.13.0` | `Command-v1.13.0.apk`, `SHA256SUMS-v1.13.0.txt` |
| `command-v1.12.1` | `Command-v1.12.1.apk`, `SHA256SUMS-v1.12.1.txt` |

Nenhuma release desde a `command-v1.12.1` tem `Command.apk` ou `Command-win-x64.zip`. O `SHA256SUMS-v1.15.0.txt` lista o hash de `Command-v1.15.0.apk` e de `Command-Setup.exe`.

Links diretos testados com `curl`:

| URL (`releases/latest/download/...`) | HTTP |
|---|---|
| `Command.apk` | **404** |
| `Command-win-x64.zip` | **404** |
| `Command-v1.15.0.apk` | 200 |
| `Command-Setup.exe` | 200 |

### Linhas do site com os nomes errados

| Arquivo | Linha | Texto atual |
|---|---|---|
| `website/docs/pt/getting-started/installation.md` | 20 | "A release também traz o **`Command-win-x64.zip`**." |
| `website/docs/pt/getting-started/installation.md` | 60 | "No celular, baixe o **`Command.apk`** da release mais recente." |
| `website/docs/en/getting-started/installation.md` | 19 | "The release also has **`Command-win-x64.zip`**." |
| `website/docs/en/getting-started/installation.md` | 59 | "On the phone, download **`Command.apk`** from the latest release." |
| `website/docs/pt/developers/building.md` | 65-67 | "...anexa o `Command-Setup.exe` (instalador), o `Command-win-x64.zip` (...) e o `Command.apk`." |
| `website/docs/en/developers/building.md` | 66-67 | "...attaches `Command-Setup.exe` (installer), `Command-win-x64.zip` (...) and `Command.apk`." |

O site publicado mostra os nomes antigos: `/docs/pt/getting-started/installation/` e `/docs/getting-started/installation/` (o inglês fica na raiz de `/docs/`, sem `/en/`) respondem 200 e contêm `Command.apk` e `Command-win-x64.zip`.

O `STATE.md` (seção "Landing page na identidade Amethyst (2026-12-09)") já registra como pendente: "`website/docs/*/getting-started/installation.md` ainda cita `Command.apk` e o zip opcional, que não estão na release atual". A landing foi corrigida nesse dia e passou a ler os nomes reais pela API do GitHub (`website/landing/index.html`, função `renderRelease`); o guia não foi corrigido.

### O que o workflow de release gera (e por que a release publicada é diferente)

`.github/workflows/release.yml` e `.releaserc.json` ainda descrevem o esquema antigo:

- o job do backend gera `Command-win-x64.zip` (`Compress-Archive`) e o instalador `Command-Setup.exe` (Velopack);
- o job do app copia o APK para `Command.apk` ("Renomeia o APK");
- o `.releaserc.json` anexa `Command-Setup.exe`, `Command-win-x64.zip`, `Command.apk` e os arquivos do feed Velopack (`releases.win.json`, `*.nupkg` etc.).

Porém, segundo o `STATE.md`, as releases **1.14.0 e 1.15.0 foram publicadas localmente**, não pelo workflow: o workflow `Command Release` geraria um versionCode Android abaixo do já instalado. A última execução do workflow Release foi em 06/12/2026 (13h19, Brasília), sucesso, antes dessas duas releases. Por isso os anexos publicados seguem o padrão local (`Command-vX.Y.Z.apk` + `SHA256SUMS-vX.Y.Z.txt` + `Command-Setup.exe`), e o zip e o `Command.apk` não aparecem. O feed Velopack também não está entre os anexos da 1.15.0; isso fica registrado como observação, fora do escopo.

## Correção proposta (recomendada: só a documentação)

### 1. Guia de instalação, Android

Descrever o APK pelo padrão de nome, sem fixar a versão, e apontar para a release mais recente e para o arquivo de hashes.

**PT** (`website/docs/pt/getting-started/installation.md:60`):

> 1. No celular, abra a [release mais recente](https://github.com/playertwo1/Command/releases/latest) e baixe o APK, que tem o nome **`Command-vX.Y.Z.apk`** (a versão no lugar de `X.Y.Z`; por exemplo, `Command-v1.15.0.apk`). Para conferir o download, compare o SHA-256 do arquivo com o valor em **`SHA256SUMS-vX.Y.Z.txt`**, anexado à mesma release.

**EN** (`website/docs/en/getting-started/installation.md:59`):

> 1. On the phone, open the [latest release](https://github.com/playertwo1/Command/releases/latest) and download the APK, named **`Command-vX.Y.Z.apk`** (the version in place of `X.Y.Z`; for example, `Command-v1.15.0.apk`). To check the download, compare the file's SHA-256 with the value in **`SHA256SUMS-vX.Y.Z.txt`**, attached to the same release.

### 2. Guia de instalação, nota "Prefere sem instalar?" / "Rather not install?"

Como o zip não é publicado, a nota não deve mandar baixá-lo. Proposta: manter a nota, mas dizer que a versão sem instalador não está disponível nas releases atuais e indicar o instalador.

**PT** (`installation.md:19-22`):

> ??? note "Prefere sem instalar?"
>     As releases atuais não trazem a versão em zip (`Command-win-x64.zip`). Use o **`Command-Setup.exe`**, que instala só para o seu usuário e não pede administrador.

**EN** (`installation.md:18-21`):

> ??? note "Rather not install?"
>     Current releases don't include the zip version (`Command-win-x64.zip`). Use **`Command-Setup.exe`**, which installs for your user only and doesn't need administrator rights.

Se o Rafael preferir oferecer a versão portátil, ver a alternativa B abaixo; nesse caso a nota volta a citar o zip, com o nome que for publicado.

### 3. Página de desenvolvedores, seção Releases

Atualizar `website/docs/pt/developers/building.md:65-67` e `website/docs/en/developers/building.md:66-67` para listar o que as releases publicadas realmente têm: `Command-Setup.exe`, `Command-vX.Y.Z.apk` e `SHA256SUMS-vX.Y.Z.txt`. Pode-se acrescentar uma frase dizendo que o workflow e o `.releaserc.json` ainda geram e preveem `Command-win-x64.zip` e `Command.apk`, mas que as releases 1.14.0 e 1.15.0 foram publicadas localmente com os nomes acima. Não afirmar que o feed Velopack "também vai anexado" sem conferir a release atual (na 1.15.0 ele não está); se o implementador não conseguir confirmar, deixar essa frase como está e registrar a dúvida no PR de implementação.

### Nomes fora do site (mesmo problema, fora do escopo aprovado)

`README.pt-BR.md:67-69` também cita `Command-win-x64.zip` e `Command.apk`. Não entra nesta spec porque a aprovação fala do guia de instalação; fica como sugestão para uma decisão separada.

## Alternativas consideradas

| Alternativa | O que envolve | Avaliação |
|---|---|---|
| **A. Só corrigir a documentação** (recomendada) | Editar 4 arquivos `.md` do site (guia PT/EN e building PT/EN). | Mais simples, sem risco para releases, instalador ou atualização. Resolve o problema de quem lê o guia. |
| B. Publicar também nomes estáveis ou o zip | Mudar `.github/workflows/release.yml` e/ou `.releaserc.json` para anexar `Command.apk` e `Command-win-x64.zip` (ou cópias com nome fixo), ou passar a anexá-los na publicação local. | Exige mudar o processo de release, que hoje é local, e um token com escopo `workflow` para mexer no workflow. Aumenta o número de anexos e pode confundir (dois APKs iguais com nomes diferentes). Não é necessário para corrigir o guia. |
| C. A + B | Documentação correta e nomes estáveis. | Só faz sentido se o Rafael decidir voltar a publicar o zip ou quiser links fixos `releases/latest/download/Command.apk`. Decisão de produto separada. |

**Recomendação:** A. A documentação deve descrever o que é publicado, e não o contrário.

## Critérios de aceite

1. `website/docs/pt/getting-started/installation.md` e `website/docs/en/getting-started/installation.md` não citam mais `Command.apk` nem apresentam `Command-win-x64.zip` como disponível.
2. O passo 1 do Android, em PT e EN, aponta para a release mais recente, descreve o APK como `Command-vX.Y.Z.apk` (sem fixar uma versão como única) e menciona `SHA256SUMS-vX.Y.Z.txt`.
3. `website/docs/{pt,en}/developers/building.md` lista os anexos reais das releases publicadas.
4. PT e EN dizem a mesma coisa.
5. Nenhum arquivo fora de `website/docs/` é alterado; `.github/workflows/` fica intacto.
6. O PR de implementação é separado deste PR de spec.

## Verificação (para o PR de implementação)

- `rg -n 'Command\.apk|Command-win-x64' website/docs` não retorna ocorrências que apresentem esses arquivos como disponíveis (uma menção histórica explicando que não são publicados é aceitável).
- `cd website && mkdocs build --strict` passa sem avisos.
- Conferir os links para `https://github.com/playertwo1/Command/releases/latest` (HTTP 200) e comparar os nomes citados com `gh release view --repo playertwo1/Command`.
- Depois do merge (feito por outra pessoa, com autorização do Rafael), conferir as páginas publicadas `/docs/pt/getting-started/installation/` e `/docs/getting-started/installation/`.
- Nesta spec: testes e build **NOT_RUN** (nada foi implementado).

## Riscos

- **Nomes mudarem de novo:** se uma release futura voltar a publicar `Command.apk` ou o zip (por exemplo, se o workflow Release voltar a ser usado), o guia ficaria desatualizado outra vez. Mitigação: descrever o padrão `Command-vX.Y.Z.apk` e apontar para a página da release, em vez de um link direto com nome fixo.
- **Versão no exemplo:** citar `Command-v1.15.0.apk` como exemplo pode envelhecer; por isso o texto principal usa `X.Y.Z`.
- **Divergência entre PT e EN:** editar os dois idiomas juntos.

## Observações relacionadas (fora do escopo)

- `app/lib/src/config/app_update_checker.dart:56` e `:68` procuram um anexo chamado exatamente `Command.apk` e exigem que a URL termine em `Command.apk`. Com o APK publicado como `Command-v1.15.0.apk`, a verificação manual de atualização do app Android tende a falhar com "Command APK is missing from the release." Não foi testado no aparelho (**NOT_RUN**). É um possível bug do app, a confirmar e tratar em outra spec, se o Rafael quiser.
- O feed Velopack (`releases.win.json`, `.nupkg`) não aparece nos anexos da 1.15.0, embora o building.md diga que ele é anexado. Possível impacto na atualização automática do Windows: **NOT_RUN**, fora do escopo.
- `README.pt-BR.md:67-69` cita os nomes antigos.

## Fora de escopo

- Qualquer mudança em `.github/workflows/release.yml`, `.releaserc.json` ou no processo de publicação.
- Renomear ou republicar anexos de releases existentes.
- `README.pt-BR.md`, `README.md` e a landing.
- O verificador de atualização do app Android.
- O achado de segurança da chave mestra (achado 1 da auditoria de 10/12), não aprovado.

## Responsável

A implementação fica para **outro agente**, em um PR próprio, depois desta spec ser aceita. Este PR é só a especificação, fica em rascunho e não deve ser mesclado sem autorização explícita do Rafael.
