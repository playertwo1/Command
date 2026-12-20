# Auditoria Final — Roadmap Unificado do Command

- **Data:** `2026-12-20`
- **Branch:** `main` (`origin`: `https://github.com/playertwo1/Command.git`)
- **Commit base inicial:** `6859cc55e65c3133211584dd48d988185d7320ba`
- **Resultado dos testes finais:**
  - `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"`: **862/862 PASS** (+41 novos testes desde o baseline 821/821)
  - `flutter test --no-pub test/unified_contracts_test.dart test/viewport_coordinate_mapper_test.dart`: **7/7 PASS**
  - Baseline Flutter completo: `781 PASS / 49 FAIL` pré-existentes (`Asset 'packages/material_ui/shaders/ink_sparkle.frag' not found`)
  - Governança `python scripts/check.py . --strict`: **PASS (0 falhas, 0 avisos)**

## Resumo por Fase (13 Fases)

| Fase | Estado | Commit | Entregas Principais |
|---|---|---|---|
| **U1** | `IMPLEMENTED` | `b30c88f0` | `UnifiedContracts.cs`, `OperationIdempotencyStore.cs`, `IsolatedCollectorRunner.cs`, `GET /api/v1/capabilities`, `unified_contracts.dart`, `CONTRATOS-U1.md` |
| **U2** | `IMPLEMENTED` | `e7266444` | `[Authorize]` em `/api/stream` e `/api/v1/stream`, `expiresAtUtc`/`timeoutSeconds`, `EndSession` `403` para não-dono, `POST /api/v1/pairing/devices/{id}/role` com revogação imediata no downgrade |
| **U3** | `IMPLEMENTED` | `a857b28c` | `ViewportCoordinateMapper`, `RemoteMonitorBounds`, `splitRelativeDelta`, `MonitorInfoDto`, `GET /api/v1/stream/monitors` |
| **T1** | `IMPLEMENTED` | `bdc08342` | `LocalTaskIntentParser` (PT-BR offline sem IA), `AssistantController` (`/api/v1/assistant/plan` e `/catalog`), idempotência, negação/conteúdo citado/ambiguidade |
| **T2** | `IMPLEMENTED` | `9921e960` | `DictationSessionService` (sem nuvem, descarte imediato de áudio, foco e vocabulário/snippets), `DictationController` |
| **U4** | `IMPLEMENTED` | `cde60542` | `StreamProfileCatalog` (Economia/Equilíbrio/Nitidez), `GET /api/v1/stream/profiles`, fallback seguro de WebRTC para MJPEG |
| **U5** | `IMPLEMENTED` | `2d05e0f0` | `NotebookTelemetryService` via `IsolatedCollectorRunner`, `GET /api/v1/telemetry/notebook`, preservação `Stale` e `Unsupported` em desktop |
| **U6** | `IMPLEMENTED` | `f55486d5` | `PowerPolicyGuardService` (snapshot, expiração, preservação de override manual, transição `Unknown` sem retry) |
| **U7** | `IMPLEMENTED` | `9164215c` | `ProtectedScheduleService` (deduplicação, expiração pós-suspensão, deferimento com usuário ativo, teto de recuperação) |
| **T3** | `IMPLEMENTED` | `f2098d74` | `MultiStepTaskRunner` (execução sequencial, bloqueio `Dictation`, pausa por tomada manual, estado `Partial`/`Unknown` sem retry) |
| **T4** | `EXPERIMENT_DISABLED` | `f2098d74` | `VisualAssistanceGuard` desabilitada por padrão; valida foco, geração de cena e confirmação local |
| **U8** | `IMPLEMENTED` | `099c1ff6` | `AlertLifecycleService` (deduplicação, ack/resolve, retenção, CSV seguro contra formula injection), `AlertsController` (`/api/v1/alerts`) |
| **U9** | `IMPLEMENTED` | *(final)* | `NotebookBotMigrationPlanner` (dry-run, exclusão de Telegram/segredos, prevenção de executor duplicado, backup e rollback) |

## Auditoria de Segurança e Privacidade
- Zero dependência obrigatória de IA, nuvem ou Telegram.
- Nenhuma rota de shell ou execução arbitrária foi adicionada.
- Modo `Dictation` estritamente isolado de comandos e do planejador (`DICTATION_COMMAND_BLOCKED`).
- Áudio descartado da memória ao concluir ou cancelar sessão de ditado.
- Exportação CSV neutraliza formula injection (`=`, `+`, `-`, `@`).
- Stream de tela protegido por `[Authorize(AuthenticationSchemes = "PairedDevice,ApiKey")]`.
- Rebaixamento de permissão para `ViewerOnly` revoga imediatamente a sessão ativa de controle.
- Migração do Notebook Bot exclui automaticamente tokens/segredos/Telegram e só foi testada em pastas temporárias descartáveis.

## Pendências de Hardware / Aceite Físico (`NOT_RUN`)
- **U1/U4:** Benchmark físico S25 Ultra × Windows em LAN/Tailscale/rede móvel (5 min por cena) e decisão de promoção do WebRTC.
- **U2:** Teste físico de revogação no meio de um arraste e perda de rede em 2 celulares reais.
- **U3:** Teste físico de ABNT2, 2 monitores com DPI 100%/150% e teclado Bluetooth.
- **T2:** Download e comparação local de modelos Whisper/Parakeet em áudio consentido.
- **U5/U6:** Leitura de sensores reais em notebook com bateria/tampa e restauração física após reinício.
- **Flutter UI:** 49 falhas pré-existentes de shader `packages/material_ui/shaders/ink_sparkle.frag` no SDK local; revisão visual em aparelho físico (`NOT_RUN`).

## Procedimento de Instalação, Atualização e Rollback
- **Instalação/Atualização Windows:** usar `Command-Setup.exe` / feed Velopack gerado por `scripts/build-command-installer.ps1`.
- **Migração opcional do Notebook Bot:** executar sempre `BuildPreview` primeiro; garantir que o processo legado esteja parado antes de `ApplyWithBackup`.
- **Rollback:** `NotebookBotMigrationPlanner.RollbackFromBackup(backupDir, targetRoot)` restaura integralmente o estado anterior ao backup.
