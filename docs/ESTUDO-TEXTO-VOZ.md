# Tarefas e ditado pelo celular

18/12/2026 · [Roadmap unificado](../ROADMAP_UNIFICADO.md) · Estudo estático e proposta de integração. Nenhuma fonte externa copiada. Os testes citados foram lidos, sem execução. Não há medições locais de precisão, custo ou latência.

## Experiência proposta

Na ficha do PC e na tela remota, o usuário escolhe **Pedir tarefa** ou **Ditar no PC**. Ambos aceitam teclado e microfone. O destino permanece visível. Um pedido simples funciona sem abrir vídeo. A sessão de tela só começa com autorização para visualizar ou interagir. Trocar de PC invalida o plano e a gravação em curso.

| Entrada | Resposta esperada |
|---|---|
| “Abra o navegador e coloque o volume em 30%” | Resolver o app autorizado e o dispositivo de áudio. Mostrar duas etapas, abrir e verificar o processo, aplicar o volume e reler o valor. Se houver dois navegadores, perguntar qual antes de executar. |
| “Quanto de bateria ainda tenho?” | Consultar U5 com hora da amostra e disponibilidade. Nenhuma captura da tela. |
| “Abra o relatório de ontem” | Buscar somente na biblioteca autorizada, apresentar candidatos e abrir o escolhido se houver capacidade. Sem acesso geral ao disco. |
| “Prepare a reunião” | Oferecer rotina cadastrada com esse nome e mostrar suas ações. Se ausente, perguntar quais apps e ajustes deseja. Salvar somente após escolha explícita. |
| “Escreva ‘desligue o computador’” em Ditado | Mostrar o texto editável e o aplicativo de destino. Inserir literalmente após confirmação, sem Enter. Nunca passar pelo planejador. |
| “Clique em Exportar e salve em Relatórios” | Usar integração tipada se disponível. Caso contrário, na fase visual, identificar janela e controle permitido, mostrar destino, confirmar sobrescrita e verificar arquivo. Sem evidência, devolver controle manual. |
| “Pare” durante uma tarefa | Botão Parar sempre disponível. Voz de controle só com escuta explicitamente ativa no modo tarefa. Em ditado, “pare” é texto. |

## DeskDive · do pedido à verificação

[Snapshot 4cff13664fd46baa64ab74f3576700c4dee70ab7](https://github.com/lymvista/DeskDive/tree/4cff13664fd46baa64ab74f3576700c4dee70ab7). Cargo.toml declara MIT OR Apache-2.0. Há NOTICE e licenças de terceiros. Referência Rust para desktop. Não instalar seu servidor MCP no celular.

| Código inspecionado | O que aproveitar | Adaptação |
|---|---|---|
| [routing.rs](https://github.com/lymvista/DeskDive/blob/4cff13664fd46baa64ab74f3576700c4dee70ab7/src/models/routing.rs) e modelos | Perfis configuráveis, construção dos modelos e separação da verificação | Parser local para pedidos conhecidos. Modelo local opcional para linguagem livre. Aceitar dele apenas proposta estruturada limitada às capacidades anunciadas. Ausência do modelo preserva o controle direto. |
| src/control/work.rs e owner/review.rs | Observação anterior e posterior, revisão e liberação de entradas | Associar cada proposta a uma geração da sessão, janela e alvo. Revalidar no instante de agir. |
| [gate.rs](https://github.com/lymvista/DeskDive/blob/4cff13664fd46baa64ab74f3576700c4dee70ab7/src/control/gate.rs) | Freio de repetições, revisão por gesto, texto e rótulo | A lista de termos destrutivos em inglês não cobre PT-BR. Decidir risco pelo ID da ação, parâmetros e política do Windows. Rótulos servem só como sinal adicional. |
| src/models/verify/mod.rs e visual.rs | Predicados do sistema, mudança de pixels em região e verificador visual | Conferir estado do domínio primeiro. Uma animação ou janela que mudou não prova que o trabalho terminou. Preservar resultado desconhecido. |
| src/mcp.rs e README | MCP por stdio, sessões locais ou em nuvem e modo ao vivo com áudio e tela | Não expor MCP genérico nem um computador inteiro a um modelo. Áudio contínuo e envio de tela à nuvem ficam fora da primeira entrega. |
| [control_suite.rs](https://github.com/lymvista/DeskDive/blob/4cff13664fd46baa64ab74f3576700c4dee70ab7/tests/control_suite.rs), verify_suite.rs | Cena antiga, revisão expirada, foco alterado, movimento físico, duplo Esc, modo somente captura e restauração do HUD | Reproduzir com executor falso e depois em Windows real. Comprovar que o próprio trackpad remoto não pode aprovar uma revisão exclusivamente local. |

**Limite do uso à distância.** O DeskDive reserva ações destrutivas para confirmação física no computador. No Command, ações tipadas já autorizadas para confirmação móvel seguem sua política própria, com resumo e confirmação vinculada à operação. Uma ação visual sensível sem política específica exige presença local ou é recusada. Se o usuário estiver fora, informar isso antes de iniciar o plano. Nenhuma tentativa de contornar UAC ou tela bloqueada.

## Arara-voice · fala local em português

[Snapshot 74555e2a3e969959b2b14c43f93e2188cf02e465](https://github.com/davimatosms/Arara-voice/tree/74555e2a3e969959b2b14c43f93e2188cf02e465). MIT, Java desktop. [Avisos de terceiros](https://github.com/davimatosms/Arara-voice/blob/74555e2a3e969959b2b14c43f93e2188cf02e465/THIRD_PARTY_NOTICES.md) distinguem pesos Whisper MIT e Parakeet CC-BY-4.0. Revisar também o runtime escolhido e atribuições antes de distribuir.

| Evidência no módulo core | Decisão proposta para o Command |
|---|---|
| DefaultDictationEngine.java separa pressionar, soltar, alternar, cancelar, fila de trechos e prévia provisória | Começar com segurar para falar e alternativa acessível de iniciar/parar. Microfone Android só em primeiro plano, com indicador. Soltar termina a captura e abre revisão. Cancelar invalida inclusive respostas atrasadas. |
| Vad.java usa 16 kHz, limiar adaptativo ao ruído, três blocos de fala e 2,5 s de silêncio | Experimentar PCM mono 16 bits a 16 kHz, cerca de 32 kB/s antes do transporte. Em modo segurar, respeitar pausas naturais. Medir ventilador, cliques e início de frase cortado. |
| DefaultDictationEngine.join e prévia separada | Juntar segmentos sobrepostos sem duplicar frases. Apresentar trecho provisório distinto. Se prévia falhar ou atrasar, manter transcrição final. Nenhuma parcial produz efeito. |
| ModelRouter, WhisperTranscriber, ParakeetTranscriber, CpuFallback, Downloads | Primeira hipótese de processamento no Windows pareado para poupar bateria do celular. Comparar Whisper em CPU e GPU. Avaliar Parakeet separadamente. Versão fixa, hash, download opcional e remoção do modelo. |
| NewTerms, JsonDictionaryStore e JsonSnippetStore | Dicionário optativo para nomes de apps, siglas e projetos. Atalho de texto só por correspondência integral no ditado. Expansão nunca vira tarefa. Sem aprendizado automático a partir de texto privado. |
| ClipboardPaster, WindowsFocusProbe, JsonlHistoryStore | Preferir canal de texto do Command após conferir foco e destino editável. Bloquear campos protegidos, terminais e foco incerto. Preservar rascunho no Android em caso de falha. Histórico de conteúdo desligado por padrão. |
| DefaultDictationEngineTest, VadTest, SnippetStoreTest e NewTermsTest | Portar casos de toque curto, cancelamento durante inferência, prévia falha, silêncio, repetição, gatilho duplicado e foco desconhecido. |

**Onde passa o áudio.** No desenho inicial, o áudio sai do telefone para o PC pareado pela conexão autenticada. “Local” aqui significa processamento no PC, sem provedor de nuvem. Informar o destino antes do primeiro uso. Limitar duração e bytes por sessão, ordenar blocos e descartar áudio após transcrição ou cancelamento. Se faltar conexão ou modelo, manter digitação manual. Nunca habilitar nuvem automaticamente.

## Integração com o código existente

- [ActionsController](../CommandPC/Controllers/ActionsController.cs) expõe schema e estado por tipo. Derivar um catálogo reduzido por PC, versão e permissão. Publicar sinônimos PT-BR, parâmetros válidos, efeito, risco e forma de verificar. Schema disponível não concede autorização.
- [ActionExecutorService](../CommandPC/Services/ActionExecutorService.cs) retorna sem resultado ao desconhecer o provedor e captura exceções. Também repassa confirmed a ações encadeadas. Criar resultado explícito por etapa, validar subações e evitar aprovação genérica herdada. Cobrir também consumidores antigos com [ActionExecutorTests](../tests/Command.Tests/ActionExecutorTests.cs).
- [JobsController](../CommandPC/Controllers/JobsController.cs) consulta histórico e o DELETE limpa registros. Cancelamento precisa atuar no executor vivo, preservar o histórico e impedir a etapa seguinte. Não usar exclusão como parada.
- [RemoteInputController](../CommandPC/Controllers/RemoteInputController.cs) e [trackpad_page](../app/lib/src/remote_input/trackpad_page.dart) dão a base para inserir texto e assumir manualmente. Separar posse do controle manual e automático. Movimento físico ou tomada manual pausa o agente e libera botões e teclas.
- [ScreenStreamController](../CommandPC/Controllers/ScreenStreamController.cs) atende vídeo. Evitar um segundo stream concorrente para o assistente. Preferir estado semântico local e, quando necessário, recorte autorizado em memória com identificador de cena. Texto de tela, páginas e documentos é dado não confiável, sem autoridade para alterar o pedido.

## Contrato proposto para U1

1. Android envia o modo explícito, idioma, destino, versão de capacidades, identificador e validade do pedido. O servidor deriva identidade e permissões do pareamento. O texto livre é entrada para interpretação, nunca código executável.
2. Windows resolve o catálogo. Devolve pedido de esclarecimento, recusa ou plano ordenado com IDs, parâmetros tipados, pré-condições, resultado esperado e revisão exigida. Qualquer alteração invalida a aprovação anterior. Plano desconhecido ou incompleto não inicia.
3. Na execução, revalidar PC, sessão, permissão, foco e prazo por etapa. Limitar passos, duração e tentativas. Nunca repetir automaticamente uma ação de efeito incerto. Reconectar consulta o mesmo pedido. Um comando com o mesmo ID e conteúdo diferente é recusado.
4. Estados visíveis incluem rascunho, aguardando esclarecimento, aguardando confirmação, em execução, pausado, concluído, parcial, cancelado, falhou e resultado desconhecido. Mostrar o que já aconteceu e o que foi interrompido. Cancelar não desfaz efeitos anteriores.
5. Registrar apenas IDs opacos, categoria de ação, duração e resultado saneado. Excluir áudio, transcrição, texto inserido, imagens, títulos privados e parâmetros sensíveis de logs, histórico técnico e relatórios de falha.

## Validação proposta

- Corpus PT-BR sintético com variações regionais, negações, números, nomes parecidos, frases incompletas, mudança de ideia e instruções dentro de conteúdo citado. Comparar intenção, alvo e parâmetros exatos. Medir recusa correta separadamente da taxa de sucesso.
- Usar os mesmos áudios consentidos em cada modelo. Medir erro de palavras, erro em nomes e números, tempo até a prévia, p95 após soltar, memória, uso de CPU/GPU e impacto no vídeo simultâneo. Sem resultados inventados para S25 ou notebook.
- Injetar falha após efeito e antes da resposta, duplo envio, troca de PC, suspensão, mudança de janela, revogação, modelo indisponível e instrução enganosa dentro de documento. Exigir zero efeitos em teste de ditado cancelado, destino incorreto, revisão expirada ou ação não autorizada.
- Validar presencialmente no S25 e Windows e depois via rede móvel/Tailscale. Conferir ausência de tráfego externo no modo local com modelos instalados. Separar testes simulados, ensaio físico e aceite humano.
