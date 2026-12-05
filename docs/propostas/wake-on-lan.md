# Wake-on-LAN confiável no Command

**Ordem sugerida:** 4. O Command já tem Wake-on-LAN; esta proposta melhora o fluxo, não cria um segundo botão. Entrega documental.

- No card do PC, mostrar se o Wake-on-LAN está configurado. Na primeira configuração, validar a interface e confirmar o MAC salvo para aquele PC. Guardar os parâmetros por dispositivo; troca entre notebook e desktop não pode mudar o alvo sem ação explícita.
- Aplicativo diferencia **pedido enviado**, **PC voltou a responder** e **sem confirmação**. Enviar um pacote não comprova despertar. Usar verificação limitada da conexão pareada, cancelar ao trocar de alvo e tornar possível repetir manualmente.
- Erro oferece passos úteis: conferir Ethernet, BIOS/UEFI, placa de rede/driver e o estado de energia suportado. Não prometer despertar por Wi-Fi, notebook fora da tomada, hibernação ou PC desligado; depende do hardware e configuração. Não alterar essas configurações automaticamente.
- Escopo inicial: LAN conhecida com PC previamente pareado e endereço validado. Tailscale não transporta broadcast do segmento; se necessário, considerar separadamente um dispositivo autorizado sempre ligado na mesma LAN. Não abrir portas públicas, não criar retransmissor genérico, não escanear a rede.

## Aceite
- Testes de alvo, MAC inválido/ausente, mudança de Wi‑Fi, timeout sem falso sucesso e reconexão confirmada. Validar no Galaxy S25 com PCs em repouso, testar separadamente desligado quando suportado e registrar matriz observada. Não confundir resultado de fixture com teste físico.

## Base
[Wake-info existente](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/CommandPC/Controllers/PowerController.cs) e [estado da implementação](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/STATE.md).
