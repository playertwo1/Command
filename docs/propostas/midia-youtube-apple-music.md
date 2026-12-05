# Controle de mídia por sessão no Command

**Ordem sugerida:** 7. Reaproveitar a mídia Windows; integração de live e controle de player são problemas diferentes. Entrega documental.

- V1: comandos play/pause, faixa anterior/próxima, título e estado real na sessão Windows selecionada. Reaproveitar [mídia do Command](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/website/docs/pt/integrations/mixer-media.md) e [Windows GSMTC](https://learn.microsoft.com/en-us/uwp/api/windows.media.control.globalsystemmediatransportcontrolssession). No Android escolher o PC e a fonte autorizada explicitamente. Se duas abas do mesmo navegador aparecerem como uma sessão indistinguível, mostrar a limitação ou solicitar escolha; nunca chutar a sessão. Sem player ativo, mostrar indisponível ou oferecer abrir app/URL previamente cadastrados.
- **YouTube de vídeo:** separar controles de reprodução da [integração OAuth para live/chat que já existe](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/website/docs/pt/integrations/youtube.md). **YouTube Music:** primeiro testar a sessão de mídia do navegador ou PWA; as [APIs oficiais do YouTube](https://developers.google.com/youtube/apis) não oferecem controle genérico da sessão/biblioteca do YouTube Music. Nada de APIs privadas, cookies extraídos ou scraping.
- **Apple Music:** testar o app Windows e o player web como sessões separadas, sem prometer cobertura de comandos não publicados pelo player. [MusicKit](https://developer.apple.com/musickit/) é uma fase separada para catálogo/reprodução próprios, com autorização/requisitos de plataforma; não é necessário para controlar uma sessão Windows detectada.
- Não migrar histórico, biblioteca ou assinaturas, nem enviar comandos quando sessão/PC mudarem sem revisão. Permissões e segredos atuais permanecem no PC.

## Aceite
Testes simulam múltiplas sessões, comando rejeitado, troca de PC, navegador sem sessão distinguível e player fechado. Validar fisicamente YouTube, YouTube Music e Apple Music no S25 + Windows e publicar a matriz de comandos observados por player. Só exibir o que a fonte suporta.
