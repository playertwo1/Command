# Tuya e Smart Life no Command

**Ordem sugerida:** 5. Melhorar a integração já existente, sem trocar sua implementação por um plugin de terceiros. Entrega documental.

- Configurar e vincular conta pelo fluxo QR existente, listar aparelhos por cômodo e criar no Android/PC botão de luz/tomada a partir de dispositivos autorizados. Usar identificadores da conta e do aparelho, não nomes. Oferecer brilho/cor só quando as capacidades do equipamento confirmarem suporte. Sem câmera, fechadura ou ação arbitrária.
- Experimentar um aparelho que Rafael já tenha antes de prometer cobertura por marca. Smart Life, Tuya Smart e aparelhos rebatizados podem ter comportamento diferente por integração, região e modelo; não garantir Positivo, Nova Digital, RSmart ou Elgin em bloco.
- O [guia atual](https://github.com/playertwo1/Command/blob/main/website/docs/pt/integrations/tuya.md) indica restrições no pareamento pelos apps OEM. Validar uma integração oficialmente autorizada, inclusive Home Assistant se já estiver configurado por Rafael; não copiar credenciais ou simular identidade de terceiros.
- Estado visual do botão vem do retorno/push existente, não da inversão otimista definitiva. Ordem de estados: disponível → enviando → confirmado ou falha; mostrar offline/desatualizado quando a sessão cair e reconciliar ao voltar. Sem polling agressivo, sem confirmar efeito pelo mero envio.
- Revogar conta pelo configurador; segredo fica protegido no bridge, nunca no deck, exportação, Android ou logs. Não instalar plugins, criar conta externa ou parear sem operação explícita.

## Aceite
- Fixtures de luz/tomada, brilho sem suporte, desconexão de MQTT, perda/reconexão, aparelho desaparecido, erro e segundo toque. Validar no S25, mais um equipamento físico autorizado, sem afirmar que todo modelo funciona.

## Base
[TuyaService no Command](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/CommandPC/Integrations/Tuya/TuyaService.cs) e [guia oficial Tuya](https://support.tuya.com/en/help/_detail/Kahgo5wqj4f2y).
