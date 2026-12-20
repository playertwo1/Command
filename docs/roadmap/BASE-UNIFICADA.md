# Histórico da proposta inicial · Android e Windows

18/12/2026 · Planejamento. Fase de retomada U1. A numeração U1–U9 abaixo pertence exclusivamente a esta onda. [Histórico e gates anteriores](../../ROADMAP_V1.5.md) · [Estudo e inventário](../ESTUDO-REMOTO.md) · [Estado](../../STATE.md)

O usuário escolhe um PC uma vez no Command Android. Vê o estado do notebook, abre a tela, movimenta o cursor e digita sem mudar de aplicativo. Volta ao painel e programa uma ação para aquele mesmo PC. O Windows continua responsável pela autorização e pela execução local. Telegram sai do produto. Um repositório, um pareamento, uma instalação por plataforma.

## Pedidos por texto e voz

[Estudo DeskDive e Arara-voice, fluxos, contratos e testes](../ESTUDO-TEXTO-VOZ.md). Proposta integrada em 18/12/2026. U1 continua ativa. A trilha T amplia as etapas existentes. A ordem proposta é U1 → U2 → U3 → T1 → T2 → U4 → U5 → U6 → U7 → T3 → T4 → U8 → U9. T4 é experimental e não bloqueia o restante. Cada nova capacidade de U5–U7 entra no catálogo somente após validação da respectiva fase.

## Ordem e critérios de entrega

Cada etapa depende da anterior. U4 tem decisão de continuidade própria. Os critérios abaixo são propostos, sem aceite físico implícito. H0, I0.3 e os impedimentos de distribuição pública continuam registrados no plano anterior. Antes de UI, ler DESIGN.md. Para cada entrega registrar SHA, ambiente, comandos, resultado e pendências no STATE.

### U1 · Contratos, preservação e linha de base

- Especificar os contratos de tarefa e ditado do estudo. Mapear resultados dos executores, cancelamento real, autorização por etapa, identidade do destino e limites de áudio. Registrar casos de recusa e resultados desconhecidos antes da implementação.
- Reconciliar o [inventário](../ESTUDO-REMOTO.md) por comportamento e teste. Classificar cada diferença como já atendida, portar, substituir ou descartar com motivo. Revisar D1–D26, as mudanças locais e a PR #11. Confirmar direitos antes de transportar fontes. Provar compatibilidade de um coletor isolado em .NET 8 antes de decidir qualquer mudança de runtime.
- Mapear no middleware as duas rotas de vídeo e as sessões de entrada. Definir capacidades por PC e versão para observar, controlar, consultar sensores e executar ações. Documentar erros de permissão, ocupado, versão antiga e sessão expirada. Comandos incluem PC, dispositivo pareado, identidade da operação e validade. Repetição não pode duplicar um efeito.
- Medir o fluxo atual no S25 e Windows em LAN e Tailscale. Usar a mesma cena de texto, movimento e rolagem durante 5 minutos por combinação. Registrar resolução, FPS entregue, tempo até o primeiro quadro, p50/p95 de toque até resposta visível, tráfego, CPU/GPU e bateria. Separar medidas instrumentadas de percepção.
- **Saída** — matriz de paridade assinada na revisão, testes de contrato entre versões e medições reproduzíveis. Bloquear troca de transporte sem referência comparável.

### U2 · Ver e controlar com segurança

- Na ficha do PC oferecer Ver tela e Controlar. Mostrar nome do destino, conexão, estado de controle e encerramento. Permitir trackpad sem vídeo. Pausar imagem e encerrar controle são ações distintas. Windows indica sessão e permite revogação imediata.
- Vincular mídia e entrada à mesma identidade com permissões independentes. Ao trocar de PC, bloquear Windows, perder autorização ou sair para segundo plano, interromper captura, limpar último quadro, soltar teclas e botões e invalidar eventos em trânsito. Reconexão revalida destino e autorização. Nunca reproduzir comandos antigos.
- **Saída** — testar dois celulares disputando controle, visualizador tentando digitar, revogação durante transmissão, tela protegida, perda de rede e PC A → B. Nenhum quadro ou comando cruza destinos. Validar também a rota legada e a resposta de ocupado.

### U3 · Tela, trackpad e teclado no mesmo espaço

- Manter vídeo visível acima do teclado em retrato e ao lado dos controles em paisagem. Barra recolhível com monitor, modo, teclado, pausa e fim. Ajustar à tela e zoom com retorno a 100%. Usar área real do quadro após barras, zoom e deslocamento. Rejeitar toques nas margens. Invalidar coordenadas ao mudar monitor, DPI ou orientação.
- Relativo com sensibilidade configurável, movimento fino, toque esquerdo, dois dedos para rolar e toque com dois dedos para direito. Arraste com pressionar e mover, cancelamento sempre libera. Preservar opção do duplo toque direito atual. Direto posiciona no conteúdo. Pinça não gera clique. Exibir cursor coerente com o host.
- Separar texto confirmado pelo IME de teclas físicas e atalhos permitidos. Ctrl, Alt, Shift, Esc, Tab, setas e funções com indicação de modificadores. Não gravar texto. Agrupar deslocamentos acumulando deltas e preservar ordem de pressionar, soltar e clicar.
- **Saída** — selecionar texto, arrastar arquivo, editar “ação, avó, ç, 😀” sem duplicação, usar ABNT2, teclado Bluetooth e cancelar arraste offline. Testar cantos e centro em dois monitores, origem negativa, DPI 100/150%, rotação e teclado aberto. Cobrir gestos em Flutter e sequência recebida em C#.

### T1 · Pedir uma tarefa por texto

- Disponibilizar campo de pedido no PC selecionado e na tela remota. Resolver localmente consultas, abertura de app autorizado e volume. Perguntar quando houver mais de um alvo. Mostrar plano, destino e resultado sem exigir vídeo.
- Introduzir retorno explícito por ação e verificação de estado. Começar com uma ação por pedido. Preservar fluxo manual e clientes antigos.
- **Saída** — testar PT-BR sem IA e sem internet em LAN, incluindo negação, alvo inexistente, provedor com falha, pedido duplicado e troca de PC. Nenhum sucesso baseado apenas no retorno do executor.

### T2 · Falar uma tarefa ou ditar no computador

- Oferecer modos separados de tarefa e ditado. Capturar no Android e transcrever no Windows pareado, com modelo local opcional, prévia, correção e cancelamento. Dicionário e trechos salvos ficam sob controle do usuário.
- Tarefa retorna à revisão de T1. Ditado envia texto literal ao campo validado sem Enter. Se o foco mudar, manter rascunho e solicitar novo destino.
- **Saída** — comparar modelos e registrar latências conforme o estudo. Testar ruído, toque curto, silêncio, acentos, foco protegido, microfone negado e queda de rede. Nenhuma parcial pode executar ação ou inserir texto.

### U4 · Vídeo adaptativo e acesso fora de casa

- Primeiro aprimorar MJPEG com perfis economia, equilíbrio e nitidez. Limitar fila ao quadro mais recente e reduzir carga em cena estática. Expor diagnóstico sem conteúdo. Reusar descoberta LAN e endereço privado Tailscale. Testar Android em rede móvel com PC em casa, sem publicar portas na internet.
- Em experimento isolado, negociar WebRTC com biblioteca mantida, sinalização autenticada pelo Command e H.264 quando suportado. Verificar licença, encoder Windows e decoder Android. Manter entrada atual até provar vantagem de canais separados. Sem UDP ou codec, voltar ao MJPEG com aviso e sem repetir cliques. HEVC e áudio ficam para avaliação posterior.
- **Decisão** — comparar com U1 e MJPEG ajustado em três execuções por cenário. Meta proposta para adotar WebRTC de pelo menos 20% de redução do p95 em movimento, sem piorar legibilidade, estabilidade ou uso de bateria em sessão equivalente. Se falhar, entregar MJPEG e seguir U5. Testar 30 minutos, perda de pacotes, reconexão e cliente antigo.

### U5 · Notebook no painel do PC

- Incorporar N0–N3. Coletor local publica amostras com origem, instante, unidade e disponibilidade por sensor. Mostrar bateria, carregador, autonomia estimada, CPU, GPU, RAM, disco, temperaturas e tampa conforme suporte. Distinguir dado antigo de zero e PC sem contato de desligamento.
- Iniciar com leitura. Isolar coleta lenta, limitar frequência e cancelar consultas ao sair. Identificar o que requer serviço persistente e o que exige sessão interativa. Não instalar segundo agente por padrão.
- **Saída** — comparar leituras com Windows em notebook e desktop sem bateria. Simular sensor travado, suspensão, ausência de permissão e retorno. Painel continua navegável e identifica a última leitura válida.

### U6 · Energia, tampa e perfis

- Incorporar N4 ao controle de energia existente. Mostrar política atual e prévia de mudanças por tomada/bateria. Registrar estado anterior antes de alterar, permitir cancelar e restaurar após reinício ou falha. Tratar modo autônomo, bateria crítica e expiração. Não sobrescrever ajuste manual posterior silenciosamente.
- Confirmar ações destrutivas mostrando PC e consequência. Perda de conexão durante suspensão deixa resultado desconhecido até reconciliação. D17 exclui ligar pelo módulo Notebook. Preservar WoL já existente no Command.
- **Saída** — testar com fonte e bateria, tampa física, reinício entre gravação e aplicação, confirmação vencida e restauração. Manter escrita desabilitada para hardware sem validação.

### U7 · Apps, agentes e automações

- Integrar N5 ao catálogo permitido do Command. Grupos, estado, inicialização autorizada, recuperação limitada e aviso antes de encerrar. OpenUsage opcional e somente leitura. Distinguir processo ativo, agente ocupado e dado indisponível.
- Incorporar N6 a Rotinas e Jobs. Editor Android com condição, horário/fuso, alvo, ação, prazo e prévia. Permitir pausar e cancelar. Persistir no PC, reavaliar atividade e validade ao despertar. Bloquear duplicação, ciclos e execução de texto livre. Exigir confirmação adequada para ações protegidas.
- **Saída** — testar computador ocupado, PID reutilizado, aplicativo removido, conflito de regras, relógio alterado e reinício offline. Uma execução por ocorrência válida e motivo visível para cada adiamento ou recusa.

### T3 · Executar e acompanhar tarefas de várias etapas

- Compor operações de U5–U7, catálogo e rotinas. Permitir interpretação livre por modelo local opcional. O Windows valida cada passo e decide se exige aprovação. Exibir andamento, motivo de pausa e opção de assumir pelo trackpad.
- Separar cancelamento de limpeza do histórico. Retomar por ID sem repetir efeitos. Oferecer salvar como rotina somente após revisão das ações.
- **Saída** — abrir app e ajustar volume, consultar bateria e propor perfil, interromper sequência após falha parcial e rejeitar expansão fora da autorização. Testar sem modelo, com resposta inválida e com dispositivo revogado.

### T4 · Experimento de assistência visual

- Restringir a uma janela autorizada e um fluxo verificável de exportação. Preferir controles semânticos do Windows. Usar recorte de tela apenas com autorização, sem enviar a terceiros. Revalidar cena e alvo antes de agir. Intervenção física tem prioridade.
- **Decisão** — só habilitar após provar parada local e remota, resistência a instruções vindas da tela, confirmação vinculada ao alvo e verificação do artefato. Se inconclusivo, manter orientação passo a passo com controle manual. Não oferecer execução genérica de shell, scripts ou MCP remoto.

### U8 · Alertas, histórico e relatórios

- Integrar N7 e N8. Histórico SQLite por PC com retenção configurável. Central Android com filtros, gravidade, reconhecimento, resolução e ligação ao detalhe. Deduplicar por ocorrência e sincronizar por cursor após reconexão. Bandeja Windows mantém diagnóstico e controle local.
- Notificação Android mediante permissão e conectividade. Com app suspenso ou sem rota, manter eventos no PC para recuperação. Não prometer entrega instantânea em segundo plano. CSV/PDF por intervalo via transferências autorizadas, com expiração e exclusão explícita.
- **Saída** — testar alertas repetidos, modo offline, permissão negada, troca de PC, paginação e exportação com caracteres especiais. Verificar retenção e ausência de credenciais, telas e texto digitado.

### U9 · Migração e homologação única

- Homologar T1–T3 com o S25 em LAN e rede móvel, registrar a decisão de T4 e conferir remoção de modelos opcionais, permissões de microfone e retenção de conteúdo.
- Completar N9 no instalador do Command. Detectar instalação antiga e oferecer prévia de importação local de preferências, histórico e regras compatíveis. Backup, validação de versão, contagem antes/depois e rollback. Importar regras desativadas. Nunca importar credenciais, identidade de chat ou vínculos Telegram.
- Fazer corte assistido por PC. Validar paridade em leitura, impedir dois executores ativos, desativar integração antiga com autorização do dono e orientar revogação do token na origem. Sem apagar banco ou desinstalar automaticamente. Confirmar operação sem Telegram e sem IA.
- **Saída** — instalação limpa, atualização, migração repetida, cancelamento e reversão testados. Executar suítes .NET e Flutter, análise, governança estrita, H0 físico Windows/S25, auditoria independente e checklist de release. Registrar separadamente aceite visual, hardware, rede externa e lacunas. Publicação depende dos gates já vigentes.
