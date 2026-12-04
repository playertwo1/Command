# Mídia: sessão certa (implementa #10)

Regra: o comando vai só para a sessão pedida. Id que sumiu ou player fechado viram erro explicado — nunca "a que está tocando" de outra fonte. Único desempate (decisão do usuário): entre abas indistinguíveis do MESMO id, se exatamente uma está tocando (`Playing`), ela recebe o comando; com nenhuma ou 2+ tocando, recusa (409), sem chutar.

| Situação | Resposta do PC | App |
|---|---|---|
| Id existe, 1 sessão | 200 `{sessionId, playing}` | aplica o estado |
| Id não existe mais | 404 `not_found` | pede para reabrir o player |
| Nenhum player ativo | 404 `no_session` | "Nenhum player ativo" |
| 2+ abas com o mesmo id, exatamente 1 tocando | 200 (vai para a que toca) | listagem traz só ela com `resolvedByPlaying`; controles ligados + aviso "comandos vão para a que está tocando: <título>" |
| 2+ abas com o mesmo id, 0 ou 2+ tocando | 409 `ambiguous` | controles desligados + aviso |
| Fonte recusou o comando | 422 `rejected` | "O player não aceitou" |
| Sessão sumiu no meio (inclui a que tocava e fechou entre listar e comandar) | 422 `session_gone` | "O player foi fechado" |
| Broker do Windows travado | 503 `unavailable` | "não está respondendo" |

Sem id (botão do deck sem fonte escolhida): sessão corrente do sistema; senão a única tocando; senão a única existente; caso contrário `ambiguous`.

## Matriz física — NOT_RUN (S25 + Windows)
Preencher com o observado (OK / recusado / ausente) por player:

| Player | play/pause | próxima | anterior | título/estado | 2 abas |
|---|---|---|---|---|---|
| YouTube (navegador) | NOT_RUN | NOT_RUN | NOT_RUN | NOT_RUN | NOT_RUN |
| YouTube Music (PWA/aba) | NOT_RUN | NOT_RUN | NOT_RUN | NOT_RUN | NOT_RUN |
| Apple Music (app Windows) | NOT_RUN | NOT_RUN | NOT_RUN | NOT_RUN | n/a |
| Apple Music (web) | NOT_RUN | NOT_RUN | NOT_RUN | NOT_RUN | NOT_RUN |

Não coberto aqui (spec): escolher o PC/fonte no Android antes de enviar, abrir app/URL cadastrados sem player, MusicKit.
