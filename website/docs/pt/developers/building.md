# Compilando a partir do código-fonte

## Requisitos

- Windows 10 1809+ com o **.NET 8 SDK**.
- **Flutter** (canal stable) para o app; Android SDK e JDK 17 para o APK.

## Backend

```powershell
# run (tray app + server at http://localhost:4787)
dotnet run --project CommandPC/CommandPC.csproj

# build the solution
dotnet build Command.sln -c Debug
```

!!! warning "Atenção"
    Não use `dotnet build -o <dir>` no projeto do backend: isso corrompe o `obj/` e gera um assembly
    sem os recursos, e o app fecha logo depois de iniciar.

Defina `ASPNETCORE_ENVIRONMENT=Development` para ativar o Swagger em `/swagger`.

## App

```powershell
cd app

# web configurator -> builds and copies to CommandPC/wwwroot
..\scripts\deploy-web.ps1

# Android APK
flutter build apk --debug --target-platform android-arm64
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```

## Testes e CI

```powershell
dotnet test Command.sln              # backend (tests/Command.Tests)
cd app; flutter analyze; flutter test  # app
```

Os testes do backend nunca tocam nos seus dados reais: um module initializer aponta as pastas de
dados do servidor para um diretório temporário via `COMMAND_DATA_DIR`. Os testes da categoria
`RequiresDesktop` enviam teclas de verdade (engolidas por um hook de teclado) e precisam de uma
sessão interativa do Windows.

O workflow de **CI** (`.github/workflows/ci.yml`) roda a cada push na `main` e em todo pull request:
testes do backend (menos `RequiresDesktop`), `flutter analyze --no-fatal-infos`, `flutter test` e o
build estrito da documentação. O workflow de Release roda os testes de novo antes de compilar.

## Releases

As releases são feitas pelo workflow **Release** (`.github/workflows/release.yml`), disparado
manualmente em **Actions → Release → Run workflow**. Ele usa o **semantic-release**, então a versão
vem dos commits ([Conventional Commits](https://www.conventionalcommits.org)):

| Commit | Incremento de versão |
|---|---|
| `feat:` | minor |
| `fix:`, `perf:` | patch |
| `feat!:` ou `BREAKING CHANGE` | major |

Ele atualiza o `CHANGELOG.md`, cria a tag e a GitHub Release, e anexa o `Command-Setup.exe`
(instalador), o `Command-win-x64.zip` (o mesmo backend autocontido com o configurador web embutido,
sem instalador) e o `Command.apk`. Um primeiro job roda o semantic-release em dry-run para saber a
próxima versão, porque o instalador é empacotado com ela ([Velopack](https://velopack.io),
`--packId CommandPC`). O feed do Velopack (`releases.win.json`, o `.nupkg` e afins) também vai
anexado: as cópias instaladas procuram por ele na última release para se atualizar, então **não apague
esses arquivos**. Se não houver nenhum
commit que gere release desde a última versão, nada é publicado.

Desde a 1.12.1 as releases foram publicadas localmente, fora desse workflow. As mais recentes
(1.13.1 a 1.15.0) trazem `Command-Setup.exe`, `Command-vX.Y.Z.apk` e `SHA256SUMS-vX.Y.Z.txt`; nenhuma
delas tem `Command-win-x64.zip`, `Command.apk` nem o feed do Velopack.

O `scripts/build-command-installer.ps1` agora gera o feed em `update-feed/` (`releases.win.json`,
`assets.win.json`, `RELEASES` e `CommandPC-X.Y.Z-full.nupkg`): anexe os quatro à próxima release junto
com o `Command-Setup.exe`, ou os PCs instalados não se atualizam. Anexe o APK também como
`Command.apk`, o único nome que o app Android 1.15.0 procura ao verificar atualização.

## Este site

A landing page (`website/landing/`) e esta documentação (`website/docs/`, MkDocs Material, em inglês
e português) são publicadas no GitHub Pages pelo `.github/workflows/pages.yml` a cada push na `main`
que mexa em `website/`.

```powershell
pip install -r website/requirements.txt
cd website
mkdocs serve        # http://127.0.0.1:8000/Command/docs/
```

As páginas ficam em `website/docs/en/` e `website/docs/pt/`, com os mesmos nomes de arquivo. Ao
adicionar uma página, inclua-a no `nav` do `website/mkdocs.yml` e crie-a nos dois idiomas.
