# Execução do Roadmap Unificado — Command

Painel operacional de acompanhamento contínuo das 13 fases de [ROADMAP_UNIFICADO.md](../ROADMAP_UNIFICADO.md).

- **Branch:** `main`
- **Remoto:** `origin` (`https://github.com/playertwo1/Command.git`)
- **Commit base inicial:** `6859cc55e65c3133211584dd48d988185d7320ba`
- **Início da execução:** `2026-12-20`
- **Ambiente verificado:** .NET SDK `10.0.405` (runtime `8.0.34`), Flutter `C:\Users\notefael\tools\flutter\bin\flutter.bat`, Python 3.12.
- **Roteamento de subagentes (OpenUsage):** `grok-cli` indisponível (semanal 0%); delegando tarefas econômicas para `antigravity` (`gemini-4-hydrogen`) e `codex` (`gpt-6-luna`), mantendo arquitetura/integração/auditoria no agente principal.

## Painel das Fases

| Fase | Nome | Estado | Testes | Build | Commit | Push | Pendências / Notas |
|---|---|---|---|---|---|---|---|
| U1 | Contratos, preservação e linha de base | `IMPLEMENTED` | .NET 830/830 · Flutter U1 2/2 (baseline 781/49 shader) | PASS | pendente | pendente | Medição física S25/Windows `NOT_RUN` |
| U2 | Sessão remota segura | `IMPLEMENTED` | .NET 834/834 PASS | PASS | pendente | pendente | `[Authorize]` nas 2 rotas de stream, `expiresAtUtc`, `EndSession` 403 p/ não-dono, `POST /devices/{id}/role` revoga sessão no downgrade; físico `NOT_RUN` |
| U3 | Tela remota, trackpad e teclado | `IMPLEMENTED` | .NET 836/836 · Flutter U3 5/5 | PASS | pendente | pendente | `ViewportCoordinateMapper`, `MonitorInfoDto`, `GET /api/v1/stream/monitors`; físico ABNT2/DPI `NOT_RUN` |
| T1 | Assistente por texto | `IMPLEMENTED` | .NET 843/843 PASS | PASS | pendente | pendente | `LocalTaskIntentParser`, `AssistantController`, `/api/v1/assistant/plan` e `/catalog` |
| T2 | Reconhecimento de voz e ditado | `IMPLEMENTED` | .NET 846/846 PASS | PASS | pendente | pendente | `DictationSessionService`, `DictationController`, descarte de áudio, foco e vocabulário; Whisper/Parakeet físico `NOT_RUN` |
| U4 | Vídeo adaptativo e acesso externo | `IMPLEMENTED` | .NET 848/848 PASS | PASS | pendente | pendente | Perfis MJPEG (Economia/Equilíbrio/Nitidez) + `GET /api/v1/stream/profiles`; WebRTC mantido em fallback até benchmark físico |
| U5 | Monitoramento do notebook | `IMPLEMENTED` | .NET 850/850 PASS | PASS | pendente | pendente | `NotebookTelemetryService` (via `IsolatedCollectorRunner`), `/api/v1/telemetry/notebook`, preservação `Stale`, `Unsupported` em desktop |
| U6 | Energia, tampa e perfis | `IN_PROGRESS` | — | — | — | — | — |
| U7 | Aplicativos, agentes e automações | `PENDING` | — | — | — | — | — |
| T3 | Assistente de múltiplas tarefas | `PENDING` | — | — | — | — | — |
| T4 | Assistência visual experimental | `PENDING` | — | — | — | — | Experimental opcional |
| U8 | Alertas, histórico e relatórios | `PENDING` | — | — | — | — | — |
| U9 | Migração, instalação e homologação | `PENDING` | — | — | — | — | Sem migração destrutiva real |

## Log de Progresso

### U1 — Contratos, preservação e linha de base
- Subfases: U1.1 (paridade N0–N9), U1.2 (contratos de tarefa/ditado), U1.3 (reconciliação Notebook Bot + reserva + prova coletor .NET 8), U1.4 (capacidades, versionamento, idempotência/erros, middleware), U1.5 (linha de base / benchmark script e registro NOT_RUN físico).
- Governança: `python scripts/check.py . --strict` → `PASS` (0 falhas, 0 avisos).
- Em andamento: auditoria CommandPC (`agy-fael`) e auditoria Notebook Bot (`agy-shiny`), baseline `dotnet test` e `flutter test`.
