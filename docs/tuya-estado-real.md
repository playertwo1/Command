# Tuya/Smart Life: estado real no botão (parte sem credenciais)

Implementa a parte da spec [#8](https://github.com/playertwo1/Command/pull/8) que não exige conta nem aparelho.

## Entregue
- `ITuyaGateway`: fronteira entre a lógica do botão e a nuvem/MQTT Tuya (testável com aparelho fake).
- `TuyaCommandCoordinator` + `TuyaButtonState`: Available → Sending → Confirmed | Failed; Offline e Stale (push caído, reconcilia ao voltar); aparelho desaparecido; segundo toque ignorado durante o envio; brilho só se o aparelho declara DP inteiro de brilho. O envio nunca confirma o efeito: só o push.
- Flutter: `tuyaPhase` (pura) + selo no `TuyaButtonRenderer`. A inversão otimista foi removida: o toque só marca "Enviando…"; sem retorno em 5 s mostra "Falha".
- Testes: `TuyaCommandCoordinatorTests` (10) e grupo `tuyaPhase` em `tuya_display_test.dart`, tudo com dispositivo fake.

## NOT_RUN / ainda não ligado
- `TuyaService` ainda **não implementa** `ITuyaGateway` nem publica `TuyaButtonState` no hub; o app deriva a fase do snapshot atual. Ligar exige exercitar MQTT real.
- Nada foi testado com conta Tuya/Smart Life, chave de API, S25 ou aparelho físico. Marca/modelo não são garantidos.
- Fixtures de "desconexão MQTT" e "perda/reconexão" cobrem só a lógica; o comportamento do broker real é NOT_RUN.
- Brilho/cor: a detecção de suporte existe, mas não há comando de brilho novo nem UI de ajuste.

## O que o humano precisa fornecer/testar
1. Conta Smart Life/Tuya Smart já pareada por QR e um aparelho autorizado (luz/tomada).
2. No S25: tocar o botão e ver Enviando → confirmado; desligar o Wi-Fi do PC e ver Desatualizado; apagar o aparelho na conta e ver Falha.
3. Decidir se a integração oficial/Home Assistant substitui o registro `HA_…` atual (ver `docs/tuya-business-review.md`).
