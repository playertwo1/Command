# Deck: copiar e mover entre perfis no celular e no PC

**Ordem sugerida:** 1. Entrega documental; código e homologação pendentes.

## Comportamento
- Em **Editar Deck** no Android e no configurador do PC, oferecer **Duplicar** e **Mover**. Escolher perfil e célula vazia, no mesmo PC, com nome do PC-alvo, perfil e prévia antes de confirmar. Duplicar no mesmo perfil também é válido. Reordenação existente continua; no Android, arrastar só no modo de edição e oferecer operação equivalente por menu.
- Copiar preserva aparência, spans e ação salva com ID novo, sem clonar estado transitório, atalhos de automação ou credenciais. Mover preserva ID; avaliar referências de pastas, rotinas e gatilhos, bloqueando a operação quando não for seguro preservar. Célula ocupada, área fora da grade, referência removida e revisão antiga geram erro claro, sem sobrescrever.
- Não quer dizer habilitar no Android criação de novos atalhos privilegiados. No Windows, operação tipada por IDs, destino e revisão esperada; servidor lê o botão salvo, revalida PC/dispositivo e política de origem e destino, persiste ambos os perfis com recuperação em caso de falha e só sinaliza após sucesso. Viewer não edita. Na primeira entrega, botão privilegiado recusado no remoto com mensagem para usar o configurador do PC; preservar bloqueios do seletor de apps. Sem operação entre PCs.
- A tela deve indicar salvando, sucesso ou erro. Não reenviar mutação sem saber o resultado; sincronizar perfis e manter a seleção. Suporte a Android sem ignorar as regras do Windows.

## Aceite
- Testes .NET: cópia cria ID; mover mantém ID; falha de escrita não duplica nem perde botão; conflito, spans, referência pendente, viewer, outro PC e ação privilegiada seguem política. Testes Flutter: abertura pelo modo edição, destino indisponível, erro sem falso sucesso e seleção preservada.
- Validar no S25 e configurador, com dois perfis fictícios e dois PCs cadastrados, sem disparar as ações dos botões.

## Referências
- [DroidDeck: editar, copiar e mover](https://github.com/ggfto/DroidDeck/commit/efe660072742b3efc59a9ff8cbb538e6099d8d9c)
- [Command: troca na grade do mesmo perfil](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/app/lib/src/stream_deck/stream_deck_controller.dart#L264) e [política do servidor](https://github.com/playertwo1/Command/blob/c5ffdb8b5343c4aa47af4d48d620a08df6df0670/CommandPC/Controllers/StreamDeckController.cs). Porte seletivo; confirmar licenças e preservar o design Amethyst.
