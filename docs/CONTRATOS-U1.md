# U1 · Contratos, Preservação e Linha de Base

Data: `2026-12-20` · Commit base: `6859cc55e65c3133211584dd48d988185d7320ba` · Status: `IN_PROGRESS` → validação automatizada.

## U1.1 · Matriz de Paridade (Notebook Bot N0–N9 × Command)

| Camada | Origem Notebook Bot | Permissão | Versão mín. | Destino no Command | Evidência / Motivo |
|---|---|---|---|---|---|
| Pareamento / Auth | `Core/Seguranca` (`CofreCredenciaisDpapi`) | Local / `ApiKey` | `1.16.0` | **Já atendida** | `PairedDeviceCredentialStore`, HTTPS `ControlPort`, backup cifrado v2. |
| Serviço / IPC | `NotebookBot.Service`, `Core/Ipc` | Local | `1.16.0` | **Substituir** | `CommandPC` já opera como host .NET 8; evitar segunda bandeja duplicada. |
| Telemetria (N3) | `Core/Telemetria`, `Service/Telemetria` | `ViewerOnly` | `1.16.0` / `U5` | **Portar** | Padrão `ExecutorColetorIsolado` provado em .NET 8 (`IsolatedCollectorRunner`). |
| Energia / Tampa (N4) | `Core/Energia`, `Service/Energia` | `FullControl` | `1.16.0` / `U6` | **Portar** | Básico já existe (PR #26); portar modos, restauração e recuperação em U6. |
| Apps / Agentes (N5) | `Core/Aplicativos`, `Service/Aplicativos` | `FullControl` | `1.16.0` / `U7` | **Portar** | Catálogo já existe; portar grupos, recuperação e leitura opcional OpenUsage. |
| Automações (N6) | `Core/Automacoes`, `Service/Automacoes` | `FullControl` | `1.16.0` / `U7` | **Portar** | Rotinas já existem; portar agendador protegido e detector de atividade. |
| Histórico / Alertas (N7) | `Core/Historico`, `Service/Avisos` | `ViewerOnly` | `U8` | **Portar** | Portar SQLite, ciclo de vida de avisos, CSV/PDF. |
| Telegram / UI WPF (N2, N8) | `Core/Telegram`, `Tray/Painel`, `Views` | — | — | **Descartar / Substituir** | Telegram eliminado; UI diária vai para o Android Flutter. |
| Instalador / Manutenção (N9) | `Core/Instalacao`, `Core/Manutencao` | Local | `1.16.0` / `U9` | **Já atendida / Portar** | Velopack ativo; prévia/backup/rollback de migração em U9. |

## U1.2 · Contratos de Tarefa e Ditado

Implementados em [`CommandPC/Models/UnifiedContracts.cs`](../CommandPC/Models/UnifiedContracts.cs):
- **Modos separados (`AssistantInputMode`):** `Task` e `Dictation`. Um `TaskPlanProposal` em modo `Dictation` **nunca** é válido para execução (`IsValidForExecution` retorna `false`).
- **Estados verificáveis (`OperationOutcomeState`):** `Draft`, `AwaitingClarification`, `AwaitingConfirmation`, `Accepted`, `Executing`, `Paused`, `Completed`, `Partial`, `Cancelled`, `Failed`, `Unknown`, `Rejected`.
- **Limites de áudio (`DictationSessionLimits`):** PCM mono 16 kHz / 16 bits, máx. `120 s` / `4 MiB`, `CloudFallbackAllowed = false`.
- **Privacidade:** `OperationRecord` e `TaskExecutionSnapshot` armazenam apenas IDs opacos, categoria, estado, código de erro/resumo e timestamps (zero áudio, transcrição, texto digitado ou segredos).

## U1.3 · Reconciliação da Reserva (`reserva-notebook-20261218`) e Prova .NET 8

- **`principal.patch`:** documenta `CP3` em `N3-SENSORES.md` (prazo real em `ExecutorColetorIsolado`, sem acúmulo por coletor, `IdentidadeWifiEfemera` HMAC-SHA256 sem expor SSID).
- **`testes.patch`:** corrige flakiness de timing em `N4CorrecoesRevisaoCp4Tests` e `N8PainelIpcTests`.
- **PR #11:** preservada sem merge na reserva (`historico.bundle`). Não assumir suporte Linux do host.
- **Prova isolada em .NET 8:** [`CommandPC/Services/IsolatedCollectorRunner.cs`](../CommandPC/Services/IsolatedCollectorRunner.cs) — timeout real via `CancellationTokenSource`, bloqueio de sobreposição (`Busy`) e captura saneada de exceções (`Error`/`Unavailable`), coberto por `UnifiedContractsTests`.

## U1.4 · Auditoria HTTP, Permissões e Lacunas (CommandPC)

| Rota HTTP | Método | Auth atual | Erros | Lacuna U1 |
|---|---|---|---|---|
| `/api/stream/desktop`, `/api/v1/stream/desktop` | `GET` | Sem `[Authorize]` | `409 STREAM_BUSY` | Exigir auth/`ViewerOnly` em U2. |
| `/api/v1/input/session/start` | `POST` | `PairedDevice,ApiKey` + `FullControl` | `403`, `409`, `423` | `expiresAtUtc`/TTL explícito em U2. |
| `/api/v1/input/session/end`, `/session` | `POST`, `GET` | `PairedDevice,ApiKey` | `204` silencioso | Retornar erro se não for dono em U2. |
| `/api/v1/input/*` | `POST` | `PairedDevice,ApiKey` + `FullControl` | `400`, `403`, `409`, `413`, `423`, `429` | Idempotência/`requestId` e resultado desconhecido. |
| `/api/jobs`, `/api/v1/jobs`, `/{id}` | `GET`, `DELETE` | Sem `[Authorize]` | `404` | Exigir auth e cancelamento vivo em U2/T1. |
| `/api/info` | `GET` | Sem `[Authorize]` | — | Avaliar auth compatível em U2. |
| `/api/power/*`, `/api/v1/power/*`, `/api/system/*` | `GET`, `POST` | Sem `[Authorize]` | `400` | Exigir auth/`FullControl` e códigos distintos em U2/U6. |
| `/api/v1/capabilities` *(novo)* | `GET` | `PairedDevice,ApiKey` | `401` | Entrega `CapabilitiesManifest` por role efetiva e versão de protocolo `1.0.0`. |

- **Idempotência:** [`CommandPC/Services/OperationIdempotencyStore.cs`](../CommandPC/Services/OperationIdempotencyStore.cs) implementa `Evaluate`/`RecordOutcome`/`PruneExpired` com `IDEMPOTENCY_CONFLICT` e `OPERATION_EXPIRED`.
- **Códigos canônicos:** `CommandErrorCodes` (`PERMISSION_DENIED`, `STREAM_BUSY`, `SESSION_ALREADY_ACTIVE`, `SESSION_EXPIRED`, `SESSION_LOCKED`, `NO_ACTIVE_SESSION`, `VERSION_INCOMPATIBLE`, `IDEMPOTENCY_CONFLICT`, `OPERATION_EXPIRED`, `UNKNOWN_OUTCOME`, `RATE_LIMITED`, `DICTATION_COMMAND_BLOCKED`).

## U1.5 · Linha de Base de Desempenho

- **Testes automatizados (máquina local):**
  - `dotnet test Command.sln -c Release --filter "Category!=RequiresDesktop"`: **821/821 PASS** (antes de U1).
  - `python scripts/check.py . --strict`: **PASS** (0 falhas, 0 avisos).
- **Medição física S25 Ultra × Windows (LAN e Tailscale, 5 min por cena):** `NOT_RUN` — exige Galaxy S25 Ultra físico e sessão interativa real. Procedimento: gravar resolução, FPS entregue, tempo até o 1º quadro, p50/p95 toque → resposta, tráfego, CPU/GPU e bateria sem capturar conteúdo privado da área de trabalho.
