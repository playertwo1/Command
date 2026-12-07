# Tuya/Smart Life: estado real no botão (parte sem credenciais)

Implementa a parte da spec [#8](https://github.com/playertwo1/Command/pull/8) que não exige conta nem aparelho.

## Entregue
- `ITuyaGateway`: fronteira entre a lógica do botão e a nuvem/MQTT Tuya (testável com aparelho fake).
- `TuyaCommandCoordinator` + `TuyaButtonState`: Available → Sending → Confirmed | Failed; Offline e Stale (push caído, reconcilia ao voltar); aparelho desaparecido; segundo toque ignorado durante o envio; brilho só se o aparelho declara DP inteiro de brilho. O envio nunca confirma o efeito: só o push.
- Flutter: `tuyaPhase` (pura) + selo no `TuyaButtonRenderer`. A inversão otimista foi removida: o toque só marca "Enviando…"; sem retorno em 5 s mostra "Falha".
- Testes: `TuyaCommandCoordinatorTests` (10) e grupo `tuyaPhase` em `tuya_display_test.dart`, tudo com dispositivo fake.

## Ligado ao serviço (continuação da #16)
- `TuyaService` agora implementa `ITuyaGateway` e tem um `TuyaCommandCoordinator` (`Buttons`). Toggle/set/brilho do deck passam por ele: o envio nunca confirma, só o push.
- O PC publica `ReceiveTuyaButtonState` (`deviceId`, `code`, `phase`, `on`, `reason`) a cada mudança de fase e inclui `buttons` no snapshot `ReceiveTuyaState` (quem conecta depois recebe o último estado). Nenhum segredo vai no payload.
- App: `tuyaState['buttons']['id/code']` alimenta `tuyaPhase(backend:)`. Offline, desatualizado e aparelho sumido continuam vencendo; sem fase do PC (PC antigo) vale o fallback local da #16.
- Brilho: operação `brightness` (valor em %, 0..100). O PC converte para a faixa real do DP (ex.: 10..1000, respeita `step`); sem DP inteiro `bright*` ou com faixa ilegível, falha sem enviar nada. No editor do app, o DP de brilho abre um controle em %; botões antigos com `set` seguem como valor bruto.
- Comportamento novo: com o push (MQTT) caído o PC não envia mais (fase Desatualizado), em vez de enviar sem poder confirmar.

## NOT_RUN
- Nada foi testado com conta Tuya/Smart Life, chave de API, S25 ou aparelho físico. Marca/modelo não são garantidos.
- MQTT real (queda/volta do broker) e latência de confirmação: só a lógica foi exercitada, com gateway fake.
- Cor (RGB) continua só leitura; não há comando de cor novo.

## O que o humano precisa fornecer/testar
1. Conta Smart Life/Tuya Smart já pareada por QR e um aparelho autorizado (luz/tomada).
2. No S25: tocar o botão e ver Enviando → confirmado; desligar o Wi-Fi do PC e ver Desatualizado; apagar o aparelho na conta e ver Falha.
3. Decidir se a integração oficial/Home Assistant substitui o registro `HA_…` atual (ver `docs/tuya-business-review.md`).
