# Building from source

## Requirements

- Windows 10 1809+ with the **.NET 8 SDK**.
- **Flutter** (stable channel) for the app; Android SDK and JDK 17 for the APK.

## Backend

```powershell
# run (tray app + server at http://localhost:4787)
dotnet run --project CommandPC/CommandPC.csproj

# build the solution
dotnet build Command.sln -c Debug
```

!!! warning
    Don't use `dotnet build -o <dir>` on the backend project: it corrupts `obj/` and produces an
    assembly without its resources, and the app closes right after starting.

Set `ASPNETCORE_ENVIRONMENT=Development` to enable Swagger at `/swagger`.

## App

```powershell
cd app

# web configurator -> builds and copies to CommandPC/wwwroot
..\scripts\deploy-web.ps1

# Android APK
flutter build apk --debug --target-platform android-arm64
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```

## Tests and CI

```powershell
dotnet test Command.sln              # backend (tests/Command.Tests)
cd app; flutter analyze; flutter test  # app
```

Backend tests never touch your real data: a module initializer points the server's data folders
to a temporary directory through `COMMAND_DATA_DIR`. Tests in the `RequiresDesktop` category send
real keystrokes (swallowed by a keyboard hook) and need an interactive Windows session.

The **CI** workflow (`.github/workflows/ci.yml`) runs on every push to `main` and on every pull
request: backend tests (except `RequiresDesktop`), `flutter analyze --no-fatal-infos`,
`flutter test` and a strict documentation build. The Release workflow runs the tests again before
building.

## Releases

Releases are made by the **Release** workflow (`.github/workflows/release.yml`), started manually
from **Actions → Release → Run workflow**. It uses **semantic-release**, so the version comes from
the commits ([Conventional Commits](https://www.conventionalcommits.org)):

| Commit | Version bump |
|---|---|
| `feat:` | minor |
| `fix:`, `perf:` | patch |
| `feat!:` or `BREAKING CHANGE` | major |

It updates `CHANGELOG.md`, creates the tag and the GitHub Release, and attaches
`Command-Setup.exe` (installer), `Command-win-x64.zip` (the same self-contained backend with the web
configurator embedded, without installer) and `Command.apk`. A first job runs semantic-release in
dry-run to learn the next version, because the installer is packed with it
([Velopack](https://velopack.io), `--packId CommandPC`). The Velopack feed (`releases.win.json`,
the `.nupkg` and friends) is attached too: installed copies look for it in the latest release to update
themselves, so **don't delete those assets**.
If there is no releasable commit since the last version, nothing is published.

Since 1.12.1, releases have been published locally, outside this workflow. The latest ones
(1.13.1 to 1.15.0) have `Command-Setup.exe`, `Command-vX.Y.Z.apk` and `SHA256SUMS-vX.Y.Z.txt`; none
of them has `Command-win-x64.zip`, `Command.apk` or the Velopack feed.

`scripts/build-command-installer.ps1` now writes the feed to `update-feed/` (`releases.win.json`,
`assets.win.json`, `RELEASES` and `CommandPC-X.Y.Z-full.nupkg`): attach all four to the next release
along with `Command-Setup.exe`, or installed PCs won't update. Attach the APK as `Command.apk` too,
the only name the 1.15.0 Android app looks for when checking for updates.

## This website

The landing page (`website/landing/`) and this documentation (`website/docs/`, MkDocs Material, English
and Portuguese) are published to GitHub Pages by `.github/workflows/pages.yml` on every push to `main`
that touches `website/`.

```powershell
pip install -r website/requirements.txt
cd website
mkdocs serve        # http://127.0.0.1:8000/Command/docs/
```

Pages live in `website/docs/en/` and `website/docs/pt/` with the same file names. When you add a
page, add it to `nav` in `website/mkdocs.yml` and create it in both languages.
