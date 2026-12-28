/// Telas sem tradução até 2026-12-12: rotinas, energia, transferências, status, trackpad e Deck.
const Map<String, String> enScreens = {
  'Modo Air-Mouse (giroscópio)': 'Air-Mouse mode (gyroscope)',
  'Move o cursor inclinando o celular quando nenhum dedo toca no trackpad':
      'Moves the cursor by tilting the phone when no finger touches the trackpad',
  'Sensibilidade do Air-Mouse': 'Air-Mouse sensitivity',
  'Ativar Air-Mouse': 'Enable Air-Mouse',
  'Desativar Air-Mouse': 'Disable Air-Mouse',
  'Ocultar cursor remoto': 'Hide remote cursor',
  'Mostrar cursor remoto': 'Show remote cursor',
  'Fechar aviso': 'Dismiss notice',
  'Desativar microfone remoto': 'Disable remote microphone',
  'Desativando microfone remoto...': 'Disabling remote microphone...',
  'Ativando microfone remoto...': 'Enabling remote microphone...',
  'Desativando modo privacidade...': 'Disabling privacy mode...',
  'Ativando modo privacidade...': 'Enabling privacy mode...',
  'Buscar arquivos': 'Search files',
  'Filtrar por nome...': 'Filter by name...',
  'Limpar filtro': 'Clear filter',
  'Ordenar arquivos': 'Sort files',
  'Modificado': 'Modified',
  'Data de modificação': 'Modified date',
  'Tamanho': 'Size',
  'Crescente': 'Ascending',
  'Decrescente': 'Descending',
  'Nenhum arquivo encontrado': 'No matching files',
  'Não foi possível carregar os celulares pareados.':
      'Could not load paired phones.',
  'Escolher pasta compartilhada': 'Choose shared folder',
  'Carregando pasta...': 'Loading folder...',
  'Excluir snapshot?': 'Delete snapshot?',
  '{kind} · {date} · {size}': '{kind} · {date} · {size}',
  'Este snapshot está fixado e deixará de ser protegido.':
      'This snapshot is pinned and will no longer be protected.',
  'Snapshot excluído com sucesso.': 'Snapshot deleted successfully.',
  'Reverter para o ponto de segurança?': 'Revert to safety point?',
  'As configurações atuais do PC serão substituídas pelo último ponto de segurança salvo.':
      'Current PC settings will be replaced with the latest saved safety point.',
  'Carregando backups locais...': 'Loading local backups...',
  'Não foi possível carregar os backups locais': 'Could not load local backups',
  'Atualizando backups locais...': 'Updating local backups...',
  'Backups e Restauração': 'Backups & Restore',
  'Backups Locais Agendados': 'Scheduled Local Backups',
  'Agendamento automático, retenção e pontos de segurança no PC':
      'Automatic scheduling, retention, and safety points on the PC',
  'Carregando aplicativos...': 'Loading apps...',
  'Buscar PCs na rede': 'Scan for PCs on network',
  'Buscando PCs na rede...': 'Scanning for PCs on network...',
  'Snapshots automáticos e restauração segura no PC':
      'Automatic snapshots and safe restore on the PC',
  'Verificando atualizações...': 'Checking for updates...',
  'Pesquisando servidor...': 'Searching for server...',
  'Carregando arquivos...': 'Loading files...',
  'Carregando mixer de áudio...': 'Loading audio mixer...',
  'Carregando...': 'Loading...',
  'Tela ao Vivo': 'Live Screen',
  'Qualidade do Stream': 'Stream Quality',
  'Tela Cheia com Toque': 'Full Screen with Touch',
  'Transmissão contínua em tempo real do monitor principal':
      'Continuous real-time stream of the main monitor',
  'Conectando ao stream do PC...': 'Connecting to the PC stream...',
  'Transmissão pausada': 'Stream paused',
  'Toque para tela cheia': 'Tap for full screen',
  'Pausar Transmissão': 'Pause Stream',
  'Assistir Tela ao Vivo': 'Watch Live Screen',
  'Cliente de controle não configurado.': 'Control client not configured.',
  'Falha ao enviar clique': 'Failed to send the click',
  'Carregando stream...': 'Loading stream...',
  'Toque-para-clicar ativo': 'Tap-to-click on',
  'Zoom/Navegação ativo': 'Zoom/Pan on',
  'Modo Mouse ativo': 'Mouse mode on',
  'Qualidade': 'Quality',
  'Toque: Clique esquerdo | Toque longo: Direito':
      'Tap: Left click | Long press: Right click',
  'Arraste: Mover cursor | 2 dedos: Rolar/Zoom | Toque: Clique':
      'Drag: Move cursor | 2 fingers: Scroll/Zoom | Tap: Click',
  'Arraste: Mover cursor | 2 dedos: Rolar | Zoom: Controles ou pinça | Toque: Clique':
      'Drag: Move cursor | 2 fingers: Scroll | Zoom: Controls or pinch | Tap: Click',
  'Redefinir zoom para 100%': 'Reset zoom to 100%',
  'Aumentar zoom': 'Zoom in',
  'Diminuir zoom': 'Zoom out',
  'Zoom {percent}%': 'Zoom {percent}%',
  'Zoom {percent}%. Redefinir para 100%': 'Zoom {percent}%. Reset to 100%',
  'Zoom em 100%': 'Zoom at 100%',
  'Alternar janelas': 'Switch windows',
  'Ações do sistema': 'System actions',
  'Gerenciador de Tarefas (Ctrl+Shift+Esc)': 'Task Manager (Ctrl+Shift+Esc)',
  'Mostrar área de trabalho (Win+D)': 'Show desktop (Win+D)',
  'Desligar tela': 'Turn off display',
  'Confirmar bloqueio do PC': 'Confirm PC lock',
  'Deseja bloquear a sessão atual do Windows neste PC?':
      'Do you want to lock the current Windows session on this PC?',
  'Confirmar desligamento da tela': 'Confirm turning off display',
  'Deseja desligar a tela do PC sem bloquear ou suspender a sessão?':
      'Do you want to turn off the PC display without locking or sleeping the session?',
  'PC bloqueado com sucesso.': 'PC locked successfully.',
  'Tela do PC desligada.': 'PC display turned off.',
  'Falha ao executar ação do sistema': 'Failed to run system action',
  'Janelas abertas': 'Open windows',
  'Atualizar janelas': 'Refresh windows',
  'Carregando janelas...': 'Loading windows...',
  'Não foi possível carregar as janelas abertas.':
      'Could not load open windows.',
  'Nenhuma janela aberta encontrada.': 'No open windows found.',
  'Em foco': 'Focused',
  'Minimizada': 'Minimized',
  'Minimizar janela': 'Minimize window',
  'Maximizar janela': 'Maximize window',
  'Fechar janela': 'Close window',
  'Confirmar fechamento de janela': 'Confirm closing window',
  'Deseja enviar o comando para fechar "{title}"?':
      'Do you want to send the close command to "{title}"?',
  'Falha ao controlar janela': 'Failed to control window',
  'Janela "{title}" focada.': 'Focused window "{title}".',
  'Janela "{title}" minimizada.': 'Minimized window "{title}".',
  'Janela "{title}" maximizada.': 'Maximized window "{title}".',
  'Comando para fechar "{title}" enviado.': 'Sent close command to "{title}".',
  'Nunca nesta sessão': 'Never this session',
  'Visto': 'Seen',
  'Online': 'Online',
  'Revogado': 'Revoked',
  'Offline': 'Offline',
  'Desconectado': 'Disconnected',
  'Desconectar paralelo': 'Disconnect parallel',
  'Conectar em paralelo': 'Connect in parallel',
  'Encontrado: {server} ({ip})': 'Found: {server} ({ip})',
  'Nenhum PC Command encontrado na rede': 'No Command PC found on the network',
  'Pareie primeiro este PC pelo QR normal e tente o QR de controle novamente.':
      'Pair this PC with the regular QR first, then try the control QR again.',
  'Controle remoto autorizado para este PC.':
      'Remote control authorized for this PC.',
  'Não foi possível autorizar o controle remoto. O QR pode ter expirado ou o certificado não corresponde.':
      'Could not authorize remote control. The QR may have expired or the certificate does not match.',
  'PCs Encontrados na Rede (mDNS)': 'PCs Found on the Network (mDNS)',
  'IP preenchido: {ip}': 'IP filled in: {ip}',
  'Usar': 'Use',
  'Limiares de Alerta de Recursos': 'Resource Alert Thresholds',
  'Limites de CPU, RAM, temperatura, disco e bateria':
      'CPU, RAM, temperature, disk and battery limits',
  'Limiares de alerta salvos com sucesso!': 'Alert thresholds saved!',
  'Limiares de Alerta': 'Alert Thresholds',
  'Restaurar padrões': 'Restore defaults',
  'Configure os limites para disparo de alertas visuais no painel móvel.':
      'Set the limits that trigger visual alerts on the mobile dashboard.',
  'Salvar Limiares': 'Save Thresholds',
  'Sair do Dock': 'Exit Dock',
  'Bloquear PC': 'Lock PC',
  'Capturar Tela': 'Take Screenshot',
  'Bloqueando...': 'Locking...',
  'Capturando...': 'Capturing...',
  'Bloqueando PC...': 'Locking PC...',
  'PC bloqueado com sucesso · {time}': 'PC locked successfully · {time}',
  'Falha ao bloquear PC: {error}': 'Failed to lock PC: {error}',
  'Captura de tela salva · {time}': 'Screenshot saved · {time}',
  'Ao vivo · agora': 'Live · now',
  'Ao vivo · há {s}s': 'Live · {s}s ago',
  'Desatualizado · há {s}s': 'Stale · {s}s ago',
  'Desatualizado · {s}s': 'Stale · {s}s',
  'Aguardando dados': 'Awaiting data',
  'Offline · há {s}s': 'Offline · {s}s ago',
  'Offline · {s}s': 'Offline · {s}s',
  'Modo estático': 'Static mode',
  'Sensor CPU': 'CPU Sensor',
  'Sensor GPU': 'GPU Sensor',
  'Sem sensor': 'No sensor',
  'PC desconectado. Ações indisponíveis até a reconexão.':
      'PC disconnected. Actions unavailable until reconnected.',
  'Excluir Rotina': 'Delete Routine',
  'Rotina "{name}" excluída com sucesso.': 'Routine "{name}" deleted.',
  'Não foi possível excluir a rotina no Bridge.':
      'Could not delete the routine on the PC.',
  'Confirmar Execução de Rotina': 'Confirm Routine Run',
  'PC-alvo: {name}': 'Target PC: {name}',
  'Passos sequenciais que serão executados:': 'Steps that will run in order:',
  'Executar Rotina': 'Run Routine',
  'Falha de comunicação com o PC-alvo. Confira a conexão e o pareamento.':
      'Could not reach the target PC. Check the connection and pairing.',
  'Confirmar nos dois PCs': 'Confirm on both PCs',
  'Confirmar nos dois': 'Confirm on both',
  'A conexão de um dos PCs caiu. Nenhuma execução pareada foi iniciada.':
      'One of the PCs lost its connection. No paired run was started.',
  'Modos de Ambiente & Rotinas': 'Environment Modes & Routines',
  'Automações encadeadas seguras (Regra 3)':
      'Safe chained automations (Rule 3)',
  'Nova Rotina': 'New Routine',
  'Nenhuma rotina salva neste PC.': 'No routines saved on this PC.',
  'Executar': 'Run',
  'Editar': 'Edit',
  'Duplicar': 'Duplicate',
  'Executar nos dois PCs': 'Run on both PCs',
  'Nome da Rotina': 'Routine Name',
  'ex: Modo Estudo & Vault': 'e.g. Study Mode & Vault',
  'Descrição': 'Description',
  'ex: Abre apps de anotação e organiza foco':
      'e.g. Opens note-taking apps and sets focus',
  'Adicionar Passo': 'Add Step',
  'Nenhum passo adicionado ainda.': 'No steps added yet.',
  'Salvar Rotina': 'Save Routine',
  'Tipo de Ação': 'Action Type',
  'Continuar se falhar': 'Continue on failure',
  'Pausa temporal (ajuste os milissegundos no controle abaixo)':
      'Delay (set the milliseconds with the control below)',
  'Monitor de Captura': 'Capture Monitor',
  'Monitor Principal': 'Main Monitor',
  'Comando de Mídia': 'Media Command',
  'Ação de Energia': 'Power Action',
  'Atalhos Predefinidos': 'Preset Shortcuts',
  'Ou digite tecla/atalho personalizado (ex: Ctrl+Shift+Esc)':
      'Or type a custom key/shortcut (e.g. Ctrl+Shift+Esc)',
  'Limpar histórico': 'Clear history',
  'Remover a atividade dos PCs: {pcs}?':
      'Remove activity from these PCs: {pcs}?',
  'Limpar': 'Clear',
  'Histórico de {pcs} limpo.': 'History of {pcs} cleared.',
  'Limpo em {ok}; falhou em {failed}.': 'Cleared on {ok}; failed on {failed}.',
  'Falha ao baixar o arquivo: {error}': 'Failed to download the file: {error}',
  'Diagnóstico do PC': 'PC Diagnostics',
  'Sanitizar dados sensíveis': 'Sanitize sensitive data',
  'Mascara IP de rede local e omite identificadores privados':
      'Masks local network IPs and omits private identifiers',
  'Relatório copiado para a área de transferência!':
      'Report copied to the clipboard!',
  'Compartilhar': 'Share',
  'Diagnóstico do Sistema': 'System Diagnostics',
  'Exportação e compartilhamento de relatório completo e sanitizado':
      'Export and share a complete, sanitized report',
  'Exportar Relatório (Markdown / JSON)': 'Export Report (Markdown / JSON)',
  'Dispensar alerta': 'Dismiss alert',
  'Histórico de Carga (60s)': 'Load History (60s)',
  'Histórico de Temperatura (60s)': 'Temperature History (60s)',
  'em alta': 'rising',
  'em queda': 'falling',
  'estável': 'steady',
  'Gráfico de {metric} (60s): sem dados': '{metric} 60s chart: no data',
  'Gráfico (60s): sem dados': '60s chart: no data',
  'Gráfico de {metric} (60s): atual {latest}, mín {min}, máx {max}, tendência {trend}':
      '{metric} 60s chart: latest {latest}, min {min}, max {max}, trend {trend}',
  'Gráfico (60s): atual {latest}, mín {min}, máx {max}, tendência {trend}':
      '60s chart: latest {latest}, min {min}, max {max}, trend {trend}',
  'Top Processos': 'Top Processes',
  'Atualizar processos': 'Refresh processes',
  'Por Memória (RAM)': 'By Memory (RAM)',
  'Por CPU': 'By CPU',
  'Erro ao carregar processos:': 'Failed to load processes:',
  'Encontrando este dispositivo': 'Finding this device',
  'O PC acionou o alarme deste celular.': 'Your PC is ringing this phone.',
  'Parar alarme': 'Stop alarm',
  'Nenhum processo retornado pelo PC.': 'The PC returned no processes.',
  'Alternado com sucesso para "{name}".': 'Switched to "{name}".',
  'Computadores Pareados': 'Paired Computers',
  'Gerenciar PCs e Novo Pareamento': 'Manage PCs and New Pairing',
  'Alternar PC ativo': 'Switch active PC',
  'Exportar Diagnóstico': 'Export Diagnostics',
  'Command Bridge Desconectado': 'Command Bridge Disconnected',
  'Tentando reconectar automaticamente. Verifique se o aplicativo está aberto no PC ou abra as configurações.':
      'Retrying connection automatically. Check that the app is open on the PC or open settings.',
  'Reconectar': 'Reconnect',
  'Volumes de Disco': 'Disk Volumes',
  'Atividade Recente': 'Recent Activity',
  'Filtrar por PC': 'Filter by PC',
  'Todos os PCs': 'All PCs',
  'Histórico indisponível: {pcs}': 'History unavailable: {pcs}',
  'Não foi possível carregar a atividade deste PC.':
      'Could not load the activity of this PC.',
  'Nenhuma atividade registrada.': 'No activity recorded.',
  'Estado indeterminado: verifique o PC antes de reenviar (sem retry automático).':
      'Unknown state: check the PC before sending again (no automatic retry).',
  'Falha: confira a conexão e o alvo antes de tentar novamente.':
      'Failed: check the connection and the target before trying again.',
  'Nenhum PC selecionado': 'No PC selected',
  'Captura de Tela': 'Screenshot',
  'Nova Captura': 'New Screenshot',
  'Captura sob demanda do monitor principal · expira em 10 min':
      'On-demand capture of the main monitor · expires in 10 min',
  'Expirado': 'Expired',
  'Válido por 10 min': 'Valid for 10 min',
  'Capturada agora via atalho': 'Captured just now via shortcut',
  'Visualizar': 'View',
  'Capturando tela...': 'Capturing screen...',
  'Capturar Tela Agora': 'Take Screenshot Now',
  'Transferência de Arquivos': 'File Transfer',
  'Explorador de Arquivos Remoto': 'Remote File Explorer',
  'Pastas restritas: outbound (PC ➔ Celular) & inbound (Celular ➔ PC)':
      'Restricted folders: outbound (PC ➔ Phone) & inbound (Phone ➔ PC)',
  'Disponíveis para Download (PC Outbound)':
      'Available for Download (PC Outbound)',
  'Nenhum arquivo disponível na pasta outbound do PC.':
      'No files available in the outbound folder of the PC.',
  'Baixado': 'Downloaded',
  'Baixando...': 'Downloading...',
  'Baixar': 'Download',
  'Enviando para o PC...': 'Sending to the PC...',
  'Enviar Arquivo para o PC': 'Send File to the PC',
  'Meus 2 PCs': 'My 2 PCs',
  'Segundo PC': 'Second PC',
  'Temperatura crítica': 'Critical temperature',
  'Comando não reconhecido localmente: "{text}"':
      'Command not recognized locally: "{text}"',
  'Falha ao executar ação: {error}': 'Failed to run the action: {error}',
  'Erro ao executar ação: {error}': 'Failed to run the action: {error}',
  'Erro no download: {error}': 'Download failed: {error}',
  'Confirmar Ação Rápida': 'Confirm Quick Action',
  'Executar Agora': 'Run Now',
  'Ação "{title}" executada com sucesso!': 'Action "{title}" completed!',
  'Comando rápido (ex: abrir obsidian, capturar tela)...':
      'Quick command (e.g. open obsidian, take screenshot)...',
  'Desfazer Anotação': 'Undo Annotation',
  'Limpar Todas': 'Clear All',
  'Ferramentas': 'Tools',
  'Mover': 'Move',
  'Retângulo': 'Rectangle',
  'Caneta': 'Pen',
  'Cor do traço': 'Stroke color',
  'Desligar tela do PC': 'Turn off PC screen',
  'Apaga as telas conectadas a este PC sem bloquear a sessão, suspender ou desligar. O Command e as tarefas em execução continuam ativos.':
      'Turns off the screens connected to this PC without locking, sleeping or shutting down. Command and running tasks stay active.',
  'Aviso: mexer no mouse ou teclado pode acender a tela novamente, e nem todos os monitores confirmam o estado físico.':
      'Note: moving the mouse or keyboard can wake the screen, and not every monitor reports its physical state.',
  'Não foi possível desligar a tela: {error}':
      'Could not turn off the screen: {error}',
  'Aviso: não guarde o notebook ligado em bolsa ou mochila fechada (risco de superaquecimento).':
      'Warning: do not keep the laptop running inside a closed bag or backpack (overheating risk).',
  'Não foi possível alterar a política da tampa: {error}':
      'Could not change the lid policy: {error}',
  'Configurar Wake-on-LAN': 'Set up Wake-on-LAN',
  'Passos de verificação:': 'Verification steps:',
  'Conecte-se ao PC para consultar a política da tampa.':
      'Connect to the PC to check the lid policy.',
  'Consultando política da tampa...': 'Checking lid policy...',
  'PC sem tampa (desktop ou hardware incompatível).':
      'PC has no lid (desktop or unsupported hardware).',
  'Já configurado externamente no Windows (não gerenciado pelo Command).':
      'Already set outside Command in Windows (not managed by Command).',
  'Não guarde o notebook ligado em bolsa fechada.':
      'Do not keep the laptop running in a closed bag.',
  'Ao fechar a tampa': 'When closing the lid',
  'Somente na tomada': 'Only when plugged in',
  'Controle de Energia & Sessão': 'Power & Session Control',
  'Bloquear, suspender, desligar e reiniciar com confirmação':
      'Lock, sleep, shut down and restart with confirmation',
  'Suspender PC': 'Sleep PC',
  'Desligar PC': 'Shut Down PC',
  'Reiniciar PC': 'Restart PC',
  'Wake-on-LAN (Ligar PC)': 'Wake-on-LAN (Turn On PC)',
  'Modo Dock (Mesa)': 'Dock Mode (Desk)',
  'Os parâmetros ficam salvos separadamente para este PC. Valide a interface e confirme o MAC antes de salvar.':
      'Settings are saved separately for this PC. Check the network interface and confirm the MAC before saving.',
  'MAC Address (ex.: 02:1A:2B:3C:4D:5E)':
      'MAC Address (e.g. 02:1A:2B:3C:4D:5E)',
  'Broadcast LAN': 'LAN Broadcast',
  'Confirmar MAC': 'Confirm MAC',
  'Salvar e Ligar': 'Save and Turn On',
  'Este celular vira um painel de controle e telemetria para o seu PC. Para funcionar, ele precisa do Command rodando no computador (Windows 10 ou 11).':
      'This phone becomes a control and telemetry panel for your PC. It needs Command running on the computer (Windows 10 or 11).',
  'Abra o Command': 'Open Command',
  'Execute o Command-Setup.exe ou abra o Command. Ele não abre janela: fica como um ícone na bandeja, perto do relógio.':
      'Run Command-Setup.exe or open Command. It has no window: it sits as an icon in the tray, near the clock.',
  'Reiniciar o PC': 'Restart the PC',
  'Desligar o PC': 'Shut down the PC',
  'Reiniciar o PC agora?': 'Restart the PC now?',
  'Desligar o PC agora?': 'Shut down the PC now?',
  'Confirmar': 'Confirm',
  'Botão movido.': 'Button moved.',
  'Mover botão': 'Move button',
  'Arrastar botão': 'Drag button',
  'Salvando…': 'Saving…',
  'Não foi possível confirmar a alteração. Confira o Deck antes de tentar novamente.':
      'Could not confirm the change. Check the Deck before trying again.',
  'Atalho permitido': 'Allowed shortcut',
  'Ou combinação': 'Or combination',
  'Só teclas da lista fechada. Caminho de programa continua no PC.':
      'Only keys from the fixed list. Program paths stay on the PC.',
  'Grade fixa': 'Fixed grid',
  '2 a 8 colunas e 2 a 6 linhas. Desligado, a grade continua acompanhando a tela.':
      '2 to 8 columns and 2 to 6 rows. When off, the grid follows the screen size.',
  'Colunas: {n}': 'Columns: {n}',
  'Linhas: {n}': 'Rows: {n}',
  'Espaço entre botões: {n}': 'Button spacing: {n}',
  'Margem da tela: {n}': 'Screen margin: {n}',
  'Fundo do perfil': 'Profile background',
  'Gradiente': 'Gradient',
  'Imagem de fundo': 'Background image',
  'PC deste configurador': 'This configurator\'s PC',
  'PC conectado': 'Connected PC',
  'O PC ativo mudou. Abra a edição novamente.':
      'The active PC changed. Open the editor again.',
  'Botão duplicado.': 'Button duplicated.',
  'Linha': 'Row',
  'coluna': 'column',
  'Duplicar botão': 'Duplicate button',
  'Botão sem nome': 'Unnamed button',
  'Perfil de destino': 'Target profile',
  'Nenhuma posição disponível neste perfil.':
      'No free position in this profile.',
  'Posição de destino': 'Target position',
  'Carregando grade do PC…': 'Loading PC grid…',
  'Não foi possível carregar a grade do PC.': 'Could not load the PC grid.',
  'Ocultar rótulo': 'Hide label',
  'automático': 'automatic',
  'Tamanho automático': 'Automatic size',
  'Alinhamento horizontal': 'Horizontal alignment',
  'Esquerda': 'Left',
  'Centro': 'Center',
  'Direita': 'Right',
  'Alinhamento vertical': 'Vertical alignment',
  'Topo': 'Top',
  'Base': 'Bottom',
  'Cantos e borda': 'Corners and border',
  'Quadrado': 'Square',
  'Arredondado': 'Rounded',
  'Pílula': 'Pill',
  'Espessura da borda: {n}': 'Border width: {n}',
  'Vibração ao tocar': 'Vibrate on tap',
  'Padrão do app': 'App default',
  'Cor HEX': 'HEX color',
  'Opacidade': 'Opacity',
  'Texto excede o limite máximo permitido de 500 caracteres.':
      'Text is over the 500-character limit.',
  'Selecionar PC': 'Select PC',
  'Tentar reconectar': 'Try reconnecting',
  'Aguardando transmissão da tela...': 'Waiting for the screen stream...',
  'Trackpad Tátil': 'Touch Trackpad',
  'Arraste: mover · Toque: esquerdo · Duplo: abrir\n2 dedos: direito · 3 dedos: meio · 2 dedos arraste: rolar\nSegure Esquerdo: travar arraste':
      'Drag: move · Tap: left · Double: open\n2-finger tap: right · 3-finger tap: middle · 2-finger drag: scroll\nHold Left: drag lock',
  'Expirada': 'Expired',
  'Sessão expirada por inatividade (60s). Toque para reconectar.':
      'Session expired due to inactivity (60s). Tap to reconnect.',
  'Modificadores': 'Modifiers',
  'Atalhos': 'Shortcuts',
  'Setas': 'Arrows',
  'Navegação': 'Navigation',
  'Teclas F1-F12': 'F1-F12 Keys',
  'Clique Esquerdo': 'Left Click',
  'Arrastando': 'Dragging',
  'Travar arraste': 'Lock drag',
  'Soltar arraste': 'Release drag lock',
  'Arraste travado': 'Drag locked',
  'Arraste travado. Toque para soltar o botão esquerdo':
      'Drag locked. Tap to release left mouse button',
  'Clique do Meio': 'Middle Click',
  'Alternar Teclado': 'Toggle Keyboard',
  'Falha ao enviar entrada de teclado': 'Failed to send keyboard input',
  'Clique Direito': 'Right Click',
  'Digite o texto para enviar ao PC...': 'Type text to send to the PC...',
  'Digite aqui — enviado em tempo real ao PC...':
      'Type here — sent live to the PC...',
  'Digitação ao vivo': 'Live typing',
  'Digitação ao vivo para o PC': 'Live typing to PC',
  'Texto para enviar ao PC': 'Text to send to PC',
  'Comando rápido': 'Quick command',
  'Permissão do dispositivo': 'Device permission',
  'Permissão do dispositivo {device}': 'Device permission for {device}',
  'Compor': 'Compose',
  'Enviar texto': 'Send text',
  'Trackpad & Teclado': 'Trackpad & Keyboard',
  'Qualidade do vídeo': 'Video quality',
  'Arquivo já existe': 'File already exists',
  '"{name}" já está nessa pasta do PC.':
      '"{name}" is already in that PC folder.',
  'Manter os dois': 'Keep both',
  'Substituir': 'Replace',
  'Enviar para': 'Send to',
  'Padrão': 'Default',
  'Cancelar envio': 'Cancel upload',
  '{name} baixado com sucesso!': '{name} downloaded!',
  'Salvar arquivo': 'Save file',
  'Enviar arquivos': 'Upload files',
  '{name} enviado com sucesso!': '{name} uploaded!',
  '{count} arquivos enviados com sucesso!': '{count} files uploaded!',
  'Erro no envio: {error}': 'Upload error: {error}',
  'Gerenciador de Arquivos': 'File Manager',
  'Alterar Raiz': 'Change Root',
  'Pastas de Saída (outbound)': 'Outbound Folders',
  'Pastas de Entrada (inbound)': 'Inbound Folders',
  'Subir Nível': 'Up One Level',
  'Tentar Novamente': 'Try Again',
  'Esta pasta está vazia': 'This folder is empty',
  'Pasta de arquivos': 'File folder',
  'Backup Criptografado (AES-256)': 'Encrypted Backup (AES-256)',
  'Backup Protegido por Senha': 'Password-Protected Backup',
  'Backup sem senha (.command)': 'Unencrypted backup (.command)',
  'Backup salvo: {file}': 'Backup saved: {file}',
  'Exportar': 'Export',
  'Restaurar': 'Restore',
  'Salve seus perfis, ícones, rotinas e permissões em um arquivo protegido por senha.':
      'Save your profiles, icons, routines, and permissions in a password-protected file.',
  'Senha do backup (mínimo 6 caracteres)':
      'Backup password (at least 6 characters)',
  'A senha do backup deve ter pelo menos 6 caracteres.':
      'The backup password must be at least 6 characters.',
  'Mostrar senha': 'Show password',
  'Ocultar senha': 'Hide password',
  'Preparando backup...': 'Preparing backup...',
  'Salvar Backup Protegido': 'Save Protected Backup',
  'Opções avançadas (texto JSON)': 'Advanced options (JSON text)',
  'Salve o backup primeiro para visualizar ou copiar o texto JSON.':
      'Save the backup first to view or copy the JSON text.',
  'Texto do backup (JSON):': 'Backup text (JSON):',
  'Texto JSON copiado para a área de transferência.':
      'JSON text copied to the clipboard.',
  'Protegido pelo Guardião de PIN': 'Protected by PIN Guard',
  'Selecione um arquivo de backup e informe a senha para restaurar seus perfis e rotinas.':
      'Select a backup file and enter the password to restore your profiles and routines.',
  'Senha do backup': 'Backup password',
  'Restaurando backup...': 'Restoring backup...',
  'Restaurar Backup Protegido': 'Restore Protected Backup',
  'Opções avançadas (colar texto JSON)': 'Advanced options (paste JSON text)',
  'Texto do backup (JSON)': 'Backup text (JSON)',
  'Selecione um arquivo de backup ou cole o texto JSON nas opções avançadas.':
      'Select a backup file or paste the JSON text in advanced options.',
  'Backup': 'Backup',
  'Perfis, ícones, rotinas e permissões em um arquivo protegido por senha':
      'Profiles, icons, routines and permissions in a password-protected file',
  'Proteja rotinas, configurações e perfis com AES-256-GCM. A chave é derivada da senha por PBKDF2/Argon2.':
      'Protect routines, settings and profiles with AES-256-GCM. The key is derived from the password with PBKDF2/Argon2.',
  'Senha Mestra (mínimo 6 caracteres)':
      'Master Password (at least 6 characters)',
  'Envelope Gerado (JSON):': 'Generated Envelope (JSON):',
  'Envelope copiado para a área de transferência!':
      'Envelope copied to the clipboard!',
  'Copiar JSON': 'Copy JSON',
  'Salvar / Compartilhar Arquivo': 'Save / Share File',
  'Arquivo de backup pronto para salvar ou compartilhar.':
      'Backup file ready to save or share.',
  'Erro ao salvar arquivo de backup: {e}': 'Error saving backup file: {e}',
  'Cole o envelope criptografado abaixo e digite a mesma senha utilizada no momento da exportação.':
      'Paste the encrypted envelope below and enter the same password you used to export it.',
  'Selecione o arquivo de backup criptografado ou cole o envelope JSON abaixo e informe a senha mestra.':
      'Select the encrypted backup file or paste the JSON envelope below and enter the master password.',
  'Selecionar Arquivo de Backup': 'Select Backup File',
  'Arquivo carregado (formato v{v} · {kb} KB)':
      'File loaded (format v{v} · {kb} KB)',
  'O arquivo selecionado não é um backup criptografado válido.':
      'The selected file is not a valid encrypted backup.',
  'Não foi possível ler o arquivo de backup: {e}':
      'Could not read the backup file: {e}',
  'Selecione um arquivo ou insira o JSON do envelope criptografado.':
      'Select a file or paste the encrypted envelope JSON.',
  'Restauração cancelada.': 'Restore cancelled.',
  'Restauração concluída com sucesso!': 'Restore completed successfully!',
  'Perfis restaurados: {count}': 'Profiles restored: {count}',
  'Rotinas restauradas: {count}': 'Routines restored: {count}',
  'Permissões restauradas: {count}': 'Permissions restored: {count}',
  'Botões privilegiados removidos (use o PC para restaurar): {n}':
      'Privileged buttons removed (use the PC to restore): {n}',
  'JSON do Envelope Criptografado': 'Encrypted Envelope JSON',
  'Senha Mestra de Descriptografia': 'Decryption Master Password',

  'Econômica (5 FPS)': 'Saver (5 FPS)',
  'Balanceada (10 FPS)': 'Balanced (10 FPS)',
  'Alta (15 FPS)': 'High (15 FPS)',
  'Fluido (20 FPS)': 'Smooth (20 FPS)',
  'Abrir Obsidian': 'Open Obsidian',
  'Comando rápido local': 'Local quick command',
  'Abrir Orbit': 'Open Orbit',
  'Abrir Bloco de Notas': 'Open Notepad',
  'Encerrar Bloco de Notas': 'Close Notepad',
  'PC-alvo: {targetPcName}': 'Target PC: {targetPcName}',
  'Ação: {actionType} | Alvo: {targetId}':
      'Action: {actionType} | Target: {targetId}',
  'Escolha um PC-alvo': 'Choose a target PC',
  'PC-alvo: {targetName}': 'Target PC: {targetName}',
  'WoL configurado': 'WoL configured',
  'WoL não configurado': 'WoL not configured',
  'Exportar captura anotada': 'Export annotated screenshot',
  'Exportar captura': 'Export screenshot',
  'PC indisponível': 'PC unavailable',
  'Nenhum PC conectado está selecionado.': 'No connected PC is selected.',
  'Já existe uma captura de tela em andamento.':
      'A screenshot is already in progress.',
  'Acesso Bloqueado: A área de trabalho está bloqueada ou em tela segura do Windows (UAC). Desbloqueie o PC para capturar a tela.':
      'Access blocked: the desktop is locked or on the Windows secure screen (UAC). Unlock the PC to take a screenshot.',
  'Sessão do Windows não interativa ou monitor indisponível.':
      'Windows session is not interactive or the monitor is unavailable.',
  '{fileName}: Download concluído! SHA-256 verificado ({v}...)':
      '{fileName}: Download complete! SHA-256 verified ({v}...)',
  'AVISO DE SEGURANÇA: Divergência de checksum SHA-256 no arquivo {fileName}!':
      'SECURITY WARNING: SHA-256 checksum mismatch in file {fileName}!',
  'Pareie um PC e compartilhe o arquivo novamente.':
      'Pair a PC and share the file again.',
  'A origem não permite retomar a leitura. Salve uma cópia local e escolha-a no Command.':
      'The source does not allow resuming. Save a local copy and choose it in Command.',
  'Não foi possível abrir o arquivo escolhido.':
      'Could not open the selected file.',
  ' · Visto às {v}:{v2}': ' · Seen at {v}:{v2}',
  'O Bridge não confirmou a abertura do aplicativo.':
      'The Bridge did not confirm that the app opened.',
  'O Bridge não confirmou o encerramento do aplicativo.':
      'The Bridge did not confirm that the app closed.',
  'Ação local não autorizada.': 'Local action not allowed.',
  'Selecione um PC': 'Select a PC',
  'Não foi possível consultar a política da tampa: {e}':
      'Could not read the lid policy: {e}',
  'Confirmar Controle de Sessão': 'Confirm Session Control',
  'PC-alvo: {pcName}\nDeseja realmente executar "{actionName}"?':
      'Target PC: {pcName}\nDo you really want to run "{actionName}"?',
  'A sessão será encerrada. A conexão com este PC cai e o trabalho não salvo pode ser perdido.':
      'The session will end. The connection to this PC drops and unsaved work may be lost.',
  'Atenção: Ao bloquear ou suspender o PC, a captura de tela ficará indisponível até o desbloqueio local.':
      'Note: after locking or suspending the PC, screen capture is unavailable until it is unlocked locally.',
  'Reiniciar agora': 'Restart now',
  'Desligar agora': 'Shut down now',
  'Confirmar Agora': 'Confirm Now',
  'Ação "{actionName}" executada com sucesso!':
      'Action "{actionName}" completed!',
  'Falha: {status}': 'Failed: {status}',
  'PC-alvo: {pcName}': 'Target PC: {pcName}',
  'Comando para desligar a tela enviado.': 'Turn off screen command sent.',
  'política anterior': 'previous policy',
  'Manter PC ligado com a tampa fechada': 'Keep the PC on with the lid closed',
  'Restaurar política da tampa': 'Restore lid policy',
  'Configura "Não fazer nada" ao fechar a tampa somente na tomada, no plano de energia ativo. A configuração na bateria não será alterada.':
      'Sets "Do nothing" when the lid closes, only when plugged in, on the active power plan. The battery setting is not changed.',
  'Restaura a política anterior na tomada ({prevLabel}) sem alterar a configuração na bateria.':
      'Restores the previous plugged-in policy ({prevLabel}) without changing the battery setting.',
  'Ativar na tomada': 'Enable when plugged in',
  'Restaurar agora': 'Restore now',
  'Falha ao atualizar política da tampa.': 'Could not update the lid policy.',
  'Tampa configurada para "Não fazer nada" na tomada.':
      'Lid set to "Do nothing" when plugged in.',
  'Política anterior da tampa restaurada na tomada.':
      'Previous plugged-in lid policy restored.',
  'PC offline ou inacessível agora. Informe manualmente o MAC salvo da placa de rede deste PC.':
      'PC is offline or unreachable right now. Enter the saved MAC of this PC network adapter manually.',
  'MAC inválido. Use 6 octetos hexadecimais válidos (ex.: 02:1A:2B:3C:4D:5E).':
      'Invalid MAC. Use 6 valid hexadecimal octets (e.g. 02:1A:2B:3C:4D:5E).',
  'Porta UDP inválida (use 1 a 65535, padrão 9).':
      'Invalid UDP port (use 1 to 65535, default 9).',
  'Enviando pedido Wake-on-LAN para {pcName}...':
      'Sending Wake-on-LAN request to {pcName}...',
  'WoL configurado: {macAddress}{ifaceSuffix}':
      'WoL configured: {macAddress}{ifaceSuffix}',
  'WoL não configurado para {effectivePcName}':
      'WoL not configured for {effectivePcName}',
  'Enviando pedido': 'Sending request',
  'Pedido enviado': 'Request sent',
  'PC voltou a responder': 'PC is responding again',
  'Sem confirmação': 'No confirmation',
  'Falha no Wake-on-LAN': 'Wake-on-LAN failed',
  'Host desatualizado: atualize o Command no PC para controlar a tampa.':
      'Outdated host: update Command on the PC to control the lid.',
  'Bloqueado por política corporativa (GPO) no Windows.':
      'Blocked by a Windows group policy (GPO).',
  'Sem permissão nativa para alterar a política da tampa.':
      'No native permission to change the lid policy.',
  'Intervenção local necessária: verifique as Opções de Energia no Windows.':
      'Local action needed: check Power Options in Windows.',
  'Diagnóstico da interface': 'Interface diagnostics',
  'PC selecionado': 'selected PC',
  'Bridge não configurada.': 'Bridge is not configured.',
  'Falha ao iniciar sessão de controle remoto.':
      'Could not start the remote control session.',
  'Erro': 'Error',
  'Bloqueado': 'Locked',
  'Em uso': 'In use',
  'Mais opções': 'More options',
  'Sessão do Windows bloqueada ou sem display ativo. Desbloqueie o PC localmente para habilitar o controle.':
      'Windows session is locked or has no active display. Unlock the PC locally to enable control.',
  'Dispositivo com permissão somente leitura. Controle remoto não permitido.':
      'This device is read-only. Remote control is not allowed.',
  'Outro dispositivo já está controlando esta sessão.':
      'Another device is already controlling this session.',
  'Ocorreu um erro na sessão remota.':
      'An error occurred in the remote session.',
  'Pausar vídeo': 'Pause video',
  'Transmitir vídeo': 'Stream video',
  'Iniciar Aplicativo': 'Start App',
  'Encerrar Aplicativo': 'Close App',
  'Atalho do Teclado': 'Keyboard Shortcut',
  'Controle de Mídia': 'Media Control',
  'Energia do PC': 'PC Power',
  'Pausa / Espera': 'Pause / Wait',
  'Reproduzir / Pausar': 'Play / Pause',
  'Próxima Faixa': 'Next Track',
  'Faixa Anterior': 'Previous Track',
  'Parar Reprodução': 'Stop Playback',
  'Aumentar Volume': 'Volume Up',
  'Diminuir Volume': 'Volume Down',
  'Mutar Áudio': 'Mute Audio',
  'Bloquear Sessão (Lock)': 'Lock Session',
  'Suspender PC (Sleep)': 'Sleep PC',
  'O nome da rotina é obrigatório.': 'The routine name is required.',
  'Falha ao salvar rotina: {e}': 'Could not save the routine: {e}',
  'Editar Rotina': 'Edit Routine',
  'Passos da Sequência ({length})': 'Sequence Steps ({length})',
  'Delay após ação: {delayMs} ms': 'Delay after action: {delayMs} ms',
  'Aplicativo a Encerrar': 'App to Close',
  'Aplicativo a Iniciar': 'App to Start',
  'Mover passo {n} para cima': 'Move step {n} up',
  'Mover passo {n} para baixo': 'Move step {n} down',
  'Arrastar para reordenar passo {n}': 'Drag to reorder step {n}',
  'Personalizado': 'Custom',
  'A rotina tem mudanças que ainda não foram salvas.':
      'The routine has unsaved changes.',
  'Não foi possível carregar os aplicativos do PC. Usando lista padrão.':
      'Could not load apps from the PC. Using default list.',
  'Não foi possível ler as rotinas dos dois PCs.':
      'Could not read the routines from both PCs.',
  'Rotina ausente em {pcName}.': 'Routine missing on {pcName}.',
  'As definições diferem entre {pcName} e {pcName2}.':
      'The definitions differ between {pcName} and {pcName2}.',
  'Nenhum PC conectado foi selecionado.': 'No connected PC was selected.',
  'Não foi possível carregar as rotinas do Bridge.':
      'Could not load the routines from the Bridge.',
  'Tem certeza que deseja excluir a rotina "{name}"? Esta ação não pode ser desfeita.':
      'Delete the routine "{name}"? This cannot be undone.',
  'PC não conectado.': 'PC not connected.',
  'Falha de comunicação. Confira o PC e o pareamento.':
      'Communication failed. Check the PC and the pairing.',
  '{name} (Cópia)': '{name} (Copy)',
  'Erro ao exportar backup: {e}': 'Could not export the backup: {e}',
  'Restauração concluída com sucesso!\n• Rotinas restauradas: {restoredRoutinesCount}\n• Permissões restauradas: {restoredPermissionsCount}':
      'Restore completed!\n• Routines restored: {restoredRoutinesCount}\n• Permissions restored: {restoredPermissionsCount}',
  'Falha na restauração do backup.': 'Backup restore failed.',
  'Formato inválido ou erro de decodificação: {e}':
      'Invalid format or decoding error: {e}',
  'Exportar Backup': 'Export Backup',
  'Restaurar Backup': 'Restore Backup',
  'Restaurar Dados Seguros': 'Restore Data Securely',
  'Falha ao listar pasta: {e}': 'Could not list the folder: {e}',
  'Inconsistência de integridade SHA-256 no arquivo baixado.':
      'The downloaded file failed the SHA-256 integrity check.',
  'Arquivo baixado do PC: {name}': 'File downloaded from the PC: {name}',
  'Command Diagnostico - {name} ({ext})':
      'Command Diagnostics - {name} ({ext})',
  'Permissão expirada. Confira o pareamento e o destino.':
      'Permission expired. Check the pairing and the destination.',
  'Este PC precisa de uma versão do Command que aceite envio por blocos.':
      'This PC needs a Command version that accepts chunked uploads.',
  'Envio interrompido. Tente novamente para retomar.':
      'Upload interrupted. Try again to resume.',
  'Não foi possível ler ou confirmar o arquivo. Se ele mudou, escolha-o novamente.':
      'Could not read or confirm the file. If it changed, choose it again.',
  'Conectando ao PC…': 'Connecting to the PC…',
  'Preparando a retomada ({confirmed} já confirmados)…':
      'Preparing to resume ({confirmed} already confirmed)…',
  'PC com versão anterior do Command: lendo o arquivo inteiro antes de enviar. Isso pode demorar; atualize o Command no PC para começar na hora.':
      'The PC runs an older Command: reading the whole file before sending. This may take a while; update Command on the PC to start right away.',
  'Enviando {confirmed} de {fileSize} (confirmados pelo PC)':
      'Sending {confirmed} of {fileSize} (confirmed by the PC)',
  'Validando no PC: {fileSize} enviados, conferindo a integridade…':
      'Validating on the PC: {fileSize} sent, checking integrity…',
  'Concluído': 'Done',
  'Preparando…': 'Preparing…',
  'Enviando…': 'Sending…',
  'Validando no PC…': 'Validating on the PC…',
  'PC Pareado (Command)': 'Paired PC (Command)',
  'Arquivo enviado com sucesso para a pasta inbound do PC!':
      'File sent to the PC inbound folder!',
  'Arquivo enviado com sucesso para "{name}" no PC!':
      'File sent to "{name}" on the PC!',
  'Confirmar e Enviar para o PC': 'Confirm and Send to PC',
  'Algo deu errado. Tente novamente.': 'Something went wrong. Try again.',
  'Validando Integridade...': 'Checking integrity...',
  'Conectando': 'Connecting',
  'Command Screenshot Anotado ({width}x{height})':
      'Command Annotated Screenshot ({width}x{height})',
  'Amarelo': 'Yellow',
  'Verde': 'Green',
  'Vermelho': 'Red',
  'Toque Direto': 'Direct Touch',
  'Mudar para Trackpad': 'Switch to Trackpad',
  'Mudar para Toque Direto': 'Switch to Direct Touch',
  '{rendered} FPS exib. · {received} receb.':
      '{rendered} FPS shown · {received} received',
  'Adicione pelo menos um passo na rotina.':
      'Add at least one step to the routine.',
  'Passo {n}': 'Step {n}',
  'Os dois PCs precisam estar conectados.': 'Both PCs must be connected.',
  'Verificando as rotinas nos dois PCs…': 'Checking the routines on both PCs…',
  'Status Geral: {status}': 'Overall status: {status}',
  '{n} passos configurados': '{n} steps configured',
  'A senha mestra deve conter ao menos 6 caracteres.':
      'The master password must have at least 6 characters.',
  'Insira o JSON do envelope criptografado.':
      'Paste the encrypted envelope JSON.',
  'Digite a senha do backup.': 'Enter the backup password.',
  'Gerando Cifra...': 'Encrypting...',
  'Gerar Envelope Criptografado': 'Generate Encrypted Envelope',
  'Progresso confirmado pelo Windows': 'Progress confirmed by Windows',
  'Envio cancelado.': 'Upload cancelled.',
  'O texto excede o limite de 64 KiB.': 'Text exceeds the 64 KiB limit.',
  'Apenas links http e https podem ser abertos no PC.':
      'Only http and https links can be opened on the PC.',
  'Permissão expirada. Confira o pareamento com o PC.':
      'Permission expired. Check your PC pairing.',
  'Não foi possível enviar o texto para o PC. Confira a conexão.':
      'Could not send text to the PC. Check your connection.',
  'Compartilhar Link com o PC': 'Share Link with PC',
  'Compartilhar Texto com o PC': 'Share Text with PC',
  'Destino: {pc}': 'Target: {pc}',
  '{chars} caracteres': '{chars} characters',
  'Link aberto no navegador do PC e copiado para a área de transferência!':
      'Link opened in the PC browser and copied to the clipboard!',
  'Texto copiado para a área de transferência do PC!':
      'Text copied to the PC clipboard!',
  'Abrir no PC': 'Open on PC',
  'Copiar para a área de transferência do PC': 'Copy to PC clipboard',
  'Pareie um PC e compartilhe o texto novamente.':
      'Pair a PC and share the text again.',
  'Área de Transferência': 'Clipboard',
  'Sincronização automática do PC': 'Automatic PC clipboard sync',
  'Copia textos do PC automaticamente (senhas e textos > 64 KiB são ignorados)':
      'Automatically copies PC text to this phone (passwords and text > 64 KiB are skipped)',
  'Envie ou traga texto sob demanda (até 64 KiB)':
      'Send or pull text on demand (up to 64 KiB)',
  'Enviar área de transferência': 'Send clipboard',
  'Trazer do PC': 'Pull PC clipboard',
  'Nenhum PC pareado. Pareie um PC para sincronizar a área de transferência.':
      'No PC paired. Pair a PC to sync the clipboard.',
  'A área de transferência deste dispositivo está vazia.':
      'This device clipboard is empty.',
  'Área de transferência enviada para o PC ({chars} caracteres).':
      'Clipboard sent to PC ({chars} characters).',
  'A área de transferência do PC não contém texto.':
      'The PC clipboard has no text.',
  'Texto do PC copiado: "{preview}"': 'Copied from PC: "{preview}"',
  'A área de transferência do PC excede o limite de 64 KiB.':
      'The PC clipboard exceeds the 64 KiB limit.',
  'Não foi possível ler a área de transferência do PC. Confira a conexão.':
      'Could not read the PC clipboard. Check your connection.',
  'Transferência concluída': 'Transfer completed',
  '"{fileName}" enviado para {pcName} ({destination}).':
      '"{fileName}" sent to {pcName} ({destination}).',
  'Nenhum PC pareado para executar a rotina.':
      'No paired PC to run the routine.',
  'Nenhuma rotina salva encontrada no PC.':
      'No saved routines found on the PC.',
  'Rotina "{name}" executada.': 'Routine "{name}" executed.',
  'Falha ao executar rotina: {error}': 'Failed to run routine: {error}',
  'Nenhum PC pareado para enviar Wake-on-LAN.':
      'No paired PC to send Wake-on-LAN.',
  'Wake-on-LAN não configurado para {name}.':
      'Wake-on-LAN is not configured for {name}.',
  'Pacote Wake-on-LAN enviado para {name}.':
      'Wake-on-LAN packet sent to {name}.',
  'Falha ao enviar Wake-on-LAN para {name}.':
      'Failed to send Wake-on-LAN to {name}.',
  'Offline · Indisponível': 'Offline · Unavailable',
  'Offline · {time}': 'Offline · {time}',
  'Início': 'Home',
  'Ações': 'Actions',
  'Atividade': 'Activity',
  'Detalhe do PC': 'PC Detail',
  'Detalhes do PC': 'PC Details',
  'Gráficos 60s, volumes de disco, processos e diagnóstico':
      '60s charts, disk volumes, processes and diagnostics',
  'Ver todos ({n})': 'View all ({n})',
  'Modo: Toque Direto. Alternar para Trackpad':
      'Mode: Direct Touch. Switch to Trackpad',
  'Modo: Trackpad. Alternar para Toque Direto':
      'Mode: Trackpad. Switch to Direct Touch',
  'Executar comando rápido': 'Run quick command',
  'Rotinas': 'Routines',
  'Executando...': 'Running...',
  'Já existe uma rotina em execução.': 'A routine is already running.',
  'Abrir tela ao vivo em tela cheia': 'Open live screen in full screen',
  'Rolar para cima': 'Scroll up',
  'Rolar para baixo': 'Scroll down',
  'Superfície do trackpad': 'Trackpad surface',
  'Use PageUp e PageDown para rolar': 'Use PageUp and PageDown to scroll',
  'Aguardando telemetria': 'Waiting for telemetry',
  'PC offline': 'PC offline',
  'Histórico (60s)': 'History (60s)',
  'Conecte-se ao PC para ver os gráficos de carga e temperatura dos últimos 60s.':
      'Connect to the PC to view load and temperature charts from the last 60s.',
  'Coletando as primeiras amostras de CPU, RAM e temperatura (60s).':
      'Collecting the first CPU, RAM, and temperature samples (60s).',
  'Conecte-se ao PC para consultar o uso dos volumes de disco.':
      'Connect to the PC to inspect disk volume usage.',
  'Aguardando o PC enviar a lista de volumes de disco.':
      'Waiting for the PC to send the disk volume list.',
  'Carregando atividade...': 'Loading activity...',
  'Mostrando {shown} de {total}': 'Showing {shown} of {total}',
  'Carregar mais ({remaining} restantes)': 'Load more ({remaining} remaining)',
  // Rotinas do PC e Atalho Android
  'Nenhuma rotina vinculada ao Atalho Android. Escolha uma em Ações.':
      'No routine is bound to the Android Shortcut. Choose one in Actions.',
  'A rotina vinculada não foi encontrada no PC. Escolha outra em Ações.':
      'The bound routine was not found on the PC. Choose another in Actions.',
  'Nenhuma rotina vinculada em {name}. Abra Ações para escolher.':
      'No routine is bound on {name}. Open Actions to choose one.',
  'Confirme com o PIN no Command para executar a rotina em {name}.':
      'Confirm with your PIN in Command to run the routine on {name}.',
  'Confirmação necessária': 'Confirmation required',
  'A rotina vinculada não foi encontrada em {name}. Escolha outra em Ações.':
      'The bound routine was not found on {name}. Choose another in Actions.',
  'Abra o Command para confirmar a execução de "{routine}".':
      'Open Command to confirm running "{routine}".',
  'Iniciar aplicativo: {target}': 'Launch app: {target}',
  'Encerrar aplicativo: {target}': 'Close app: {target}',
  'Capturar tela ({target})': 'Capture screen ({target})',
  'Atalho de teclado: {target}': 'Keyboard shortcut: {target}',
  'Controle de mídia: {target}': 'Media control: {target}',
  'Energia do PC: {target}': 'PC power: {target}',
  'Aguardar {ms} ms': 'Wait {ms} ms',
  'Executar rotina: {name}': 'Run routine: {name}',
  '1 passo': '1 step',
  '{count} passos': '{count} steps',
  'Confirmar execução': 'Confirm execution',
  'Preset': 'Preset',
  'Espera após passo: {ms} ms': 'Delay after step: {ms} ms',
  'O PIN de 4 dígitos será solicitado a seguir.':
      'The 4-digit PIN will be requested next.',
  'Conecte-se a um PC para gerenciar rotinas.':
      'Connect to a PC to manage routines.',
  'Rotina "{name}" salva.': 'Routine "{name}" saved.',
  '"{name}" vinculada ao Atalho Android.':
      '"{name}" bound to Android Shortcut.',
  'Vínculo do Atalho Android removido de "{name}".':
      'Android Shortcut binding removed from "{name}".',
  'Excluir rotina?': 'Delete routine?',
  'Deseja excluir "{name}" do PC? Essa ação não pode ser desfeita.':
      'Delete "{name}" from the PC? This action cannot be undone.',
  'Rotina "{name}" excluída.': 'Routine "{name}" deleted.',
  'Falha ao excluir rotina: {error}': 'Failed to delete routine: {error}',
  'Rotina "{name}" falhou ({status}).': 'Routine "{name}" failed ({status}).',
  'Rotinas do PC': 'PC Routines',
  'Escolha uma rotina tocando no ícone de alfinete para vincular ao Atalho Android.':
      'Choose a routine by tapping the pin icon to bind it to the Android Shortcut.',
  'Nenhum PC conectado para carregar rotinas.':
      'No PC connected to load routines.',
  'Nenhuma rotina configurada no PC ainda. Crie a primeira com "Nova Rotina".':
      'No routines configured on the PC yet. Create the first one with "New Routine".',
  'PIN de 4 dígitos exigido antes de executar rotinas.':
      '4-digit PIN required before running routines.',
  'Confirmação exibida antes de executar rotinas. Ative o PIN no Centro de Segurança para proteção extra.':
      'Confirmation is shown before running routines. Enable PIN in Security Center for extra protection.',
  'Atalho Android': 'Android Shortcut',
  'Personalizada': 'Custom',
  'Fixar como Atalho Android': 'Pin as Android Shortcut',
  'Editar {name}': 'Edit {name}',
  'Excluir {name}': 'Delete {name}',
  'Passos ({count})': 'Steps ({count})',
  'Remover Atalho Android': 'Remove Android Shortcut',
  'Definir como Atalho Android': 'Set as Android Shortcut',
  'Carregando rotinas…': 'Loading routines…',
  'Diagnosticar': 'Troubleshoot',
  'Diagnóstico de Conexão': 'Connection Troubleshooter',
  'Executar Diagnóstico': 'Run Diagnostics',
  'Nenhum PC encontrado na rede local': 'No PC found on the local network',
  'Execute o diagnóstico guiado para verificar Wi-Fi, sub-rede, mDNS (UDP 5353) e portas da Bridge.':
      'Run the guided troubleshooter to check Wi-Fi, subnet, mDNS (UDP 5353), and Bridge ports.',
  'Executando verificações de rede e da Bridge…':
      'Running network and Bridge checks…',
  'Foram encontrados problemas que impedem a conexão. Siga as recomendações abaixo.':
      'Issues preventing connection were found. Follow the recommendations below.',
  'Verificação concluída com avisos. Revise os itens destacados.':
      'Checks completed with warnings. Review the highlighted items.',
  'Todas as verificações passaram com sucesso.':
      'All checks passed successfully.',
  'Executar novamente': 'Run again',
  'Exportar diagnóstico': 'Export diagnostics',
  'Rede Wi-Fi local': 'Local Wi-Fi network',
  'Aguardando verificação…': 'Waiting for check…',
  'Comparação de sub-rede': 'Subnet comparison',
  'Descoberta mDNS e UDP': 'mDNS and UDP discovery',
  'Conexão HTTP (/api/ping)': 'HTTP connection (/api/ping)',
  'Porta de controle HTTPS (4788)': 'HTTPS control port (4788)',
  'Autenticação (API Key)': 'Authentication (API Key)',
  'Verificando interface Wi-Fi do celular…': 'Checking phone Wi-Fi interface…',
  'Wi-Fi conectado (IP local: {ip}).': 'Wi-Fi connected (local IP: {ip}).',
  'No navegador não é possível inspecionar diretamente o IP do Wi-Fi.':
      'In the browser it is not possible to inspect the Wi-Fi IP directly.',
  'Nenhum endereço IPv4 local de Wi-Fi foi detectado.':
      'No local Wi-Fi IPv4 address was detected.',
  'Ative o Wi-Fi do celular e conecte-se à mesma rede local do computador (evite dados móveis 4G/5G).':
      'Enable Wi-Fi on your phone and connect to the same local network as your PC (avoid 4G/5G mobile data).',
  'Comparando sub-rede do celular e do PC…': 'Comparing phone and PC subnets…',
  'Procurando PCs Command via mDNS (UDP 5353) e UDP 7573…':
      'Searching for Command PCs via mDNS (UDP 5353) and UDP 7573…',
  '{count} PC(s) encontrado(s) na rede (ex.: {name}).':
      '{count} PC(s) found on the network (e.g., {name}).',
  'Nenhum PC respondeu à descoberta mDNS (UDP 5353) ou broadcast UDP 7573.':
      'No PC responded to mDNS (UDP 5353) or UDP 7573 broadcast discovery.',
  'No Windows, clique com o botão direito no ícone do Command na bandeja e use "Liberar no firewall (rede local)" ou "Diagnóstico de rede…". Verifique também se o roteador não isola clientes Wi-Fi.':
      'On Windows, right-click the Command tray icon and use "Allow through firewall (local network)" or "Network diagnostics…". Also verify your router does not isolate Wi-Fi clients.',
  'Testando /api/ping na porta HTTP {port}…':
      'Testing /api/ping on HTTP port {port}…',
  'Nenhum IP de PC salvo ou descoberto para testar /api/ping.':
      'No saved or discovered PC IP to test /api/ping.',
  'Pareie o PC pelo QR Code na bandeja do Windows ou informe o IP manualmente em Configurações.':
      'Pair the PC using the QR Code in the Windows tray or enter the IP manually in Settings.',
  'Abra Configurações e pareie o PC pelo QR Code exibido na bandeja do Windows.':
      'Open Settings and pair the PC using the QR Code shown in the Windows tray.',
  'Verificando porta HTTPS {port}…': 'Checking HTTPS port {port}…',
  'Sem endereço do PC para verificar a porta HTTPS 4788.':
      'No PC address available to check HTTPS port 4788.',
  'Validando chave de autenticação (API Key)…':
      'Validating authentication key (API Key)…',
  'Nenhum PC selecionado para testar autenticação.':
      'No PC selected to test authentication.',
  'Verificação ignorada porque o servidor HTTP não respondeu.':
      'Check skipped because the HTTP server did not respond.',
  'Resolva primeiro a conectividade da porta HTTP para validar a chave de acesso.':
      'Resolve HTTP port connectivity first to validate the access key.',
  'Nenhuma API Key salva para este PC.': 'No API Key saved for this PC.',
  'Abra "Parear dispositivo (QR)…" no ícone da bandeja do Windows e escaneie o código no app.':
      'Open "Pair device (QR)…" from the Windows tray icon and scan the code in the app.',
  'Nenhum IP de PC salvo para comparar a sub-rede.':
      'No saved PC IP to compare subnets.',
  'Escaneie o QR Code na bandeja do Windows ou digite o IP do PC em Configurações.':
      'Scan the QR Code in the Windows tray or enter the PC IP in Settings.',
  'Abra Configurações e escaneie o QR Code exibido na bandeja do Windows para parear o PC.':
      'Open Settings and scan the QR Code shown in the Windows tray to pair the PC.',
  'O IP salvo pertence à rede Tailscale (CGNAT 100.64.x.x); comparação de sub-rede LAN não se aplica.':
      'The saved IP belongs to the Tailscale network (CGNAT 100.64.x.x); LAN subnet comparison does not apply.',
  'Não foi possível comparar a sub-rede sem o IP Wi-Fi local.':
      'Could not compare subnets without a local Wi-Fi IP.',
  'Conecte o celular ao mesmo Wi-Fi do computador e tente novamente.':
      'Connect your phone to the same Wi-Fi network as your computer and try again.',
  'Celular e PC estão na mesma sub-rede local ({subnet}).':
      'Phone and PC are on the same local subnet ({subnet}).',
  'Sub-rede diferente: celular em {phone} e PC salvo em {pc}.':
      'Different subnet: phone on {phone} and saved PC on {pc}.',
  'Conecte o celular e o PC na mesma rede Wi-Fi (evite rede de visitantes ou VPN ativa) ou atualize o IP do PC via QR Code.':
      'Connect both phone and PC to the same Wi-Fi network (avoid guest Wi-Fi or active VPN) or update the PC IP via QR Code.',
  'Bridge respondeu em {ms} ms na porta {port}.':
      'Bridge responded in {ms} ms on port {port}.',
  'Servidor HTTP respondeu com status {code}.':
      'HTTP server responded with status {code}.',
  'Verifique se o Command Bridge está rodando normalmente no PC e se a porta {port} está correta.':
      'Check that Command Bridge is running normally on the PC and that port {port} is correct.',
  'Tempo esgotado ao tentar acessar a porta HTTP {port}.':
      'Timed out trying to reach HTTP port {port}.',
  'O Firewall do Windows pode estar bloqueando a porta TCP {port} ou o PC mudou de IP. Execute "Liberar no firewall (rede local)" na bandeja do Windows.':
      'Windows Firewall may be blocking TCP port {port} or the PC IP changed. Run "Allow through firewall (local network)" from the Windows tray.',
  'Conexão recusada na porta HTTP {port}.':
      'Connection refused on HTTP port {port}.',
  'Falha de rede ao acessar a porta HTTP {port}.':
      'Network failure reaching HTTP port {port}.',
  'Abra o Command Bridge no PC Windows e confirme que o ícone está ativo na bandeja do sistema.':
      'Open Command Bridge on your Windows PC and confirm its icon is active in the system tray.',
  'Verifique se o PC está ligado, na mesma rede Wi-Fi e com o firewall liberado.':
      'Verify that the PC is powered on, on the same Wi-Fi network, and allowed through the firewall.',
  'Não foi possível conectar ao endpoint /api/ping.':
      'Could not connect to the /api/ping endpoint.',
  'Confirme o IP do PC em Configurações e verifique se o Command Bridge está aberto.':
      'Confirm the PC IP in Settings and verify that Command Bridge is running.',
  'Verifique se o Command Bridge está aberto no PC e refaça o pareamento pelo QR Code em Configurações.':
      'Check that Command Bridge is open on the PC and pair again using the QR Code in Settings.',
  'Porta HTTPS {port} acessível ({ms} ms).':
      'HTTPS port {port} reachable ({ms} ms).',
  'Conexão recusada na porta HTTPS {port}.':
      'Connection refused on HTTPS port {port}.',
  'Reinicie o Command Bridge no PC para reativar o listener HTTPS da porta {port}.':
      'Restart Command Bridge on the PC to re-enable the HTTPS listener on port {port}.',
  'Tempo esgotado na porta HTTPS {port}.': 'Timed out on HTTPS port {port}.',
  'Use "Liberar no firewall (rede local)" na bandeja do Windows para liberar a porta TCP {port}.':
      'Use "Allow through firewall (local network)" in the Windows tray to allow TCP port {port}.',
  'Não foi possível verificar a porta HTTPS {port}.':
      'Could not check HTTPS port {port}.',
  'Verifique o Firewall do Windows e confirme se o Command Bridge está em execução.':
      'Check Windows Firewall and confirm that Command Bridge is running.',
  'Chave de acesso aceita pela Bridge.': 'Access key accepted by the Bridge.',
  'API Key recusada pela Bridge (HTTP {code}).':
      'API Key rejected by the Bridge (HTTP {code}).',
  'A chave foi revogada ou alterada no PC. Refaça o pareamento usando "Parear dispositivo (QR)…" no Windows.':
      'The key was revoked or changed on the PC. Re-pair using "Pair device (QR)…" on Windows.',
  'Resposta inesperada ao validar autenticação (HTTP {code}).':
      'Unexpected response while validating authentication (HTTP {code}).',
  'Tempo esgotado ao validar a API Key.':
      'Timed out while validating the API Key.',
  'Verifique a estabilidade da rede local e tente novamente.':
      'Check local network stability and try again.',
  'Falha ao validar a autenticação com a Bridge.':
      'Failed to validate authentication with the Bridge.',
  'Tente reconectar ou refaça o pareamento via QR Code.':
      'Try reconnecting or re-pair via QR Code.',
  'Porta de controle HTTPS ({port})': 'HTTPS control port ({port})',
  'Autenticação (Bearer HTTPS)': 'Authentication (Bearer HTTPS)',
  'Validando credencial do dispositivo via HTTPS…':
      'Validating device credential over HTTPS…',
  'Verificação ignorada porque o certificado HTTPS da Bridge não foi validado.':
      'Check skipped because the Bridge HTTPS certificate could not be validated.',
  'Verificação ignorada porque a porta HTTPS de controle não respondeu.':
      'Check skipped because the HTTPS control port did not respond.',
  'Refaça o pareamento via QR para atualizar o certificado antes de validar o token.':
      'Re-pair via QR to update the certificate before validating the token.',
  'Resolva primeiro a conectividade da porta HTTPS para validar a credencial do dispositivo.':
      'Resolve HTTPS port connectivity first to validate the device credential.',
  'Porta HTTPS {port} acessível com certificado validado ({ms} ms).':
      'HTTPS port {port} reachable with verified certificate ({ms} ms).',
  'Servidor HTTPS respondeu com status {code} na porta {port}.':
      'HTTPS server responded with status {code} on port {port}.',
  'Certificado TLS da Bridge não corresponde ao pin salvo (porta {port}).':
      'Bridge TLS certificate does not match the saved pin (port {port}).',
  'O certificado do PC foi regenerado ou alterado. Use "Re-parear via QR" para atualizar a confiança do dispositivo.':
      'The PC certificate was regenerated or changed. Use "Re-pair via QR" to refresh device trust.',
  'Falha de rede na porta HTTPS {port}.':
      'Network failure on HTTPS port {port}.',
  'Não foi possível validar a porta HTTPS {port}.':
      'Could not validate HTTPS port {port}.',
  'Credencial do dispositivo aceita pela Bridge via HTTPS.':
      'Device credential accepted by the Bridge over HTTPS.',
  'Token do dispositivo revogado ou recusado pela Bridge (HTTP {code}).':
      'Device token revoked or rejected by the Bridge (HTTP {code}).',
  'O pareamento foi revogado ou expirou no PC. Use "Re-parear via QR" para autorizar este dispositivo novamente.':
      'Pairing was revoked or expired on the PC. Use "Re-pair via QR" to authorize this device again.',
  'Tempo esgotado ao validar a credencial via HTTPS.':
      'Timed out while validating the credential over HTTPS.',
  'Re-parear via QR': 'Re-pair via QR',
  'Escaneie o novo QR no PC para atualizar o certificado e a credencial':
      'Scan the new QR on the PC to update the certificate and credential',

  // Sugestões de comandos rápidos locais
  'abrir obsidian': 'Open Obsidian',
  'capturar tela': 'Take screenshot',
  'abrir bloco de notas': 'Open Notepad',
  'fechar bloco de notas': 'Close Notepad',
  'abrir orbit': 'Open Orbit',

  // Centro de Segurança e Integridade
  'PIN atualizado com sucesso.': 'PIN updated successfully.',
  'Guardião de PIN redefinido. A proteção foi desativada.':
      'PIN Guard reset. Protection has been disabled.',
  'Bridge não conectada.': 'Bridge not connected.',
  'Acessar Backup Criptografado': 'Access Encrypted Backup',
  'Centro de Segurança e Integridade': 'Security & Integrity Center',
  'Exigir PIN em Ações Críticas': 'Require PIN for Critical Actions',
  'Protege comandos de sessão, backups e rotinas':
      'Protects session commands, backups, and routines',
  'Alterar PIN': 'Change PIN',
  'PIN personalizado salvo com segurança': 'Custom PIN securely saved',
  'Redefinir Guardião de PIN': 'Reset PIN Guard',
  'Recuperar com código ou redefinir sem PIN':
      'Recover with code or reset without PIN',
  'Consultando Bridge...': 'Checking Bridge...',
  'Verificar Atualizações e Estabilidade': 'Check Updates and Stability',
  'Bridge atualizada: {version} ({channel})':
      'Bridge up to date: {version} ({channel})',

  // Guardião de Segurança (PIN)
  'O PIN deve conter exatamente 4 dígitos numéricos.':
      'The PIN must contain exactly 4 numeric digits.',
  'Configure um PIN antes de ativar a proteção.':
      'Set up a PIN before enabling protection.',
  'Configurar PIN de Segurança': 'Set up Security PIN',
  'Crie um PIN de 4 dígitos para proteger comandos de sessão, backups e rotinas:':
      'Create a 4-digit PIN to protect session commands, backups, and routines:',
  'Salvar e Ativar': 'Save and Enable',
  'Desativar proteção por PIN': 'Disable PIN protection',
  'Digite e confirme o novo PIN de 4 dígitos:':
      'Enter and confirm the new 4-digit PIN:',
  'Salvar PIN': 'Save PIN',
  'PIN incorreto. Tente novamente.': 'Incorrect PIN. Try again.',
  'Guardião de Segurança': 'Security Guard',
  'Ação protegida: {actionTitle}': 'Protected action: {actionTitle}',
  'Digite seu PIN de 4 dígitos para autorizar a operação crítica:':
      'Enter your 4-digit PIN to authorize this critical action:',
  'Esqueci meu PIN': 'Forgot my PIN',
  'Autorizar': 'Authorize',
  'Digite um PIN numérico de 4 dígitos.': 'Enter a 4-digit numeric PIN.',
  'Os PINs não coincidem.': 'PINs do not match.',
  'Não foi possível salvar o PIN. Tente novamente.':
      'Could not save the PIN. Try again.',
  'Novo PIN (4 dígitos)': 'New PIN (4 digits)',
  'Confirmar PIN': 'Confirm PIN',
  'Código de recuperação (uso único)': 'Recovery code (one-time)',
  'Guarde este código em local seguro. Ele não será exibido novamente após salvar.':
      'Store this code in a safe place. It will not be shown again after saving.',
  'Código de recuperação inválido. Tente novamente.':
      'Invalid recovery code. Try again.',
  'Recuperar Guardião de PIN': 'Recover PIN Guard',
  'Digite o código de recuperação salvo ao criar seu PIN para redefinir a proteção:':
      'Enter the recovery code saved when creating your PIN to reset protection:',
  'Redefinir com código': 'Reset with code',
  'Perdeu o código de recuperação? Você pode redefinir o Guardião de PIN localmente.':
      'Lost your recovery code? You can reset PIN Guard locally.',
  'Etapa 1 de 2: Aviso de segurança': 'Step 1 of 2: Security warning',
  'Redefinir o Guardião de PIN apagará o PIN salvo e o código de recuperação deste aparelho e desativará a exigência de PIN em ações críticas.':
      'Resetting PIN Guard will erase the saved PIN and recovery code from this device and disable PIN verification for critical actions.',
  'Etapa 2 de 2: Confirmação final': 'Step 2 of 2: Final confirmation',
  'Confirme que deseja apagar as chaves do PIN e desativar o Guardião de Segurança agora. Você poderá configurar um novo PIN depois.':
      'Confirm that you want to erase the PIN keys and disable Security Guard now. You can set up a new PIN later.',
  'Continuar': 'Continue',
  'Confirmar redefinição': 'Confirm reset',

  // Notificações OS e Controles de Mídia
  'Alertas Críticos do PC': 'Critical PC Alerts',
  'Alertas de temperatura, CPU, RAM, disco e bateria do PC.':
      'PC temperature, CPU, RAM, disk, and battery alerts.',
  'Transferências e Ações': 'Transfers & Actions',
  'Conclusão de transferências de arquivos, rotinas e ações rápidas.':
      'Completion of file transfers, routines, and quick actions.',
  'Mídia no PC': 'PC Media',
  'Reproduzindo no PC': 'Playing on PC',
  'Pausado no PC': 'Paused on PC',
  'Controles de Mídia do PC': 'PC Media Controls',
  'Controles de reprodução da mídia ativa no PC conectado.':
      'Playback controls for active media on the connected PC.',

  // Ponte de ações em segundo plano (Android)
  'Nenhum PC pareado. Abra o Command para parear seu PC.':
      'No paired PC. Open Command to pair your PC.',
  'Command — Ação rápida': 'Command — Quick Action',
  'Ação desconhecida: {action}': 'Unknown action: {action}',
  'Não foi possível concluir a ação em {name}.':
      'Could not complete the action on {name}.',
  'Tela capturada em {name}.': 'Screenshot captured on {name}.',
  'Nenhuma rotina salva encontrada em {name}.':
      'No saved routines found on {name}.',
  'Modo Trabalho': 'Work Mode',
  'Rotina "{routine}" executada em {name}.':
      'Routine "{routine}" executed on {name}.',
  'Rotina executada': 'Routine executed',

  // Alertas de Saúde
  'CPU Crítica': 'Critical CPU',
  'Uso de CPU atingiu {value}% (limiar: {threshold}%)':
      'CPU usage reached {value}% (threshold: {threshold}%)',
  'RAM Elevada': 'High RAM',
  'Uso de memória RAM atingiu {value}% (limiar: {threshold}%)':
      'RAM usage reached {value}% (threshold: {threshold}%)',
  'Superaquecimento': 'Overheating',
  'Temperatura de hardware atingiu {value}°C (limiar: {threshold}°C)':
      'Hardware temperature reached {value}°C (threshold: {threshold}°C)',
  'Disco Quase Cheio': 'Disk Almost Full',
  'Armazenamento atingiu {value}% (limiar: {threshold}%)':
      'Storage reached {value}% (threshold: {threshold}%)',
  'Bateria Baixa no PC': 'Low PC Battery',
  'Bateria restante do PC está em {value}% (limiar: {threshold}%)':
      'Remaining PC battery is at {value}% (threshold: {threshold}%)',

  // Relatório de Saúde
  'Relatório de Saúde do Sistema — Command': 'System Health Report — Command',
  'Gerado em:': 'Generated at:',
  'Computador:': 'Computer:',
  'Endereço:': 'Address:',
  'Latência RTT:': 'RTT Latency:',
  'Modo:': 'Mode:',
  'Sanitizado (Sem credenciais/IPs privados)':
      'Sanitized (No credentials/private IPs)',
  'Completo': 'Full',
  '1. Telemetria de Hardware': '1. Hardware Telemetry',
  'Métrica': 'Metric',
  'CPU Uso': 'CPU Usage',
  'CPU Temp': 'CPU Temp',
  'RAM Uso': 'RAM Usage',
  'GPU Uso': 'GPU Usage',
  'GPU Temp': 'GPU Temp',
  'Bateria': 'Battery',
  'Carregando': 'Charging',
  'Uptime': 'Uptime',
  '2. Armazenamento & Volumes': '2. Storage & Volumes',
  'Unidade': 'Drive',
  'Total (GB)': 'Total (GB)',
  'Disponível (GB)': 'Available (GB)',
  'Uso (%)': 'Usage (%)',
  'Nenhum disco detectado ou telemetria indisponível.':
      'No disks detected or telemetry unavailable.',
  '3. Top Processos em Execução': '3. Top Running Processes',
  'Processo': 'Process',
  'Memória (MB)': 'Memory (MB)',
  'Por Processador (CPU)': 'By Processor (CPU)',
  'Relatório gerado pelo Command Mobile v0.2.0 · 100% IA-Independente':
      'Report generated by Command Mobile v0.2.0 · 100% AI-Independent',
  'Diagnóstico de Rede do PC (Bridge)': 'PC Network Diagnostics (Bridge)',
  'em cache da última verificação': 'cached from last check',
  'Status geral:': 'Overall status:',
  'Firewall do Windows:': 'Windows Firewall:',
  'Todas as regras presentes': 'All rules present',
  'Regras ausentes': 'Missing rules',
  'Listeners da Bridge': 'Bridge Listeners',
  'Protocolo': 'Protocol',
  'Detalhes': 'Details',
  'Regras do Firewall do Windows': 'Windows Firewall Rules',
  'Regra': 'Rule',
  'Verificações da Bridge': 'Bridge Checks',
  'Diagnóstico de rede do PC indisponível ({reason}).':
      'PC network diagnostics unavailable ({reason}).',
  'Diagnóstico de rede do PC indisponível (Bridge offline ou versão anterior).':
      'PC network diagnostics unavailable (Bridge offline or older version).',
  'Logs Recentes do Servidor (PC)': 'Recent Server Logs (PC)',
  'Logs do servidor omitidos pelo usuário.': 'Server logs omitted by user.',
  'Origem:': 'Source:',
  'truncado': 'truncated',
  'Nenhuma entrada de log registrada.': 'No log entries recorded.',
  'Logs do servidor indisponíveis ({reason}).':
      'Server logs unavailable ({reason}).',
  'Logs do servidor indisponíveis (Bridge offline ou versão anterior).':
      'Server logs unavailable (Bridge offline or older version).',
  'Incluir logs do servidor (PC)': 'Include PC server logs',
  'Anexa o tail sanitizado de Command.log ao relatório':
      'Appends the sanitized Command.log tail to the report',
  'Coletando diagnóstico e logs do PC…': 'Fetching PC diagnostics and logs…',
  'Bridge inacessível ou tempo esgotado': 'Bridge unreachable or timed out',

  // Wake-on-LAN: diagnósticos, validação e verificação
  'Endereço MAC inválido (deve conter 6 octetos hexadecimais): "{mac}"':
      'Invalid MAC address (must contain 6 hexadecimal octets): "{mac}"',
  'Octeto inválido "{part}" no MAC "{mac}"':
      'Invalid octet "{part}" in MAC "{mac}"',
  'Valor hex inválido "{part}" no MAC "{mac}"':
      'Invalid hex value "{part}" in MAC "{mac}"',
  'Endereço MAC reservado ou inválido para Wake-on-LAN: "{mac}"':
      'Reserved or invalid MAC address for Wake-on-LAN: "{mac}"',
  'Tailscale não transporta broadcast do segmento LAN. Conecte o celular na mesma rede local conhecida do PC.':
      'Tailscale does not carry LAN segment broadcasts. Connect your phone to the same known local network as the PC.',
  'O celular parece estar em outra rede Wi-Fi/sub-rede diferente do PC salvo. Volte ao Wi-Fi da LAN do PC e tente novamente.':
      'Your phone appears to be on a different Wi-Fi network/subnet than the saved PC. Switch back to the PC\'s LAN Wi-Fi and try again.',
  'O MAC salvo é de uma interface Wi-Fi. Prefira cabo Ethernet: despertar por Wi-Fi depende do hardware e nem sempre funciona.':
      'The saved MAC belongs to a Wi-Fi interface. Prefer an Ethernet cable: waking over Wi-Fi depends on hardware and may not work.',
  'Confira se o PC está conectado via cabo Ethernet e na mesma rede local conhecida.':
      'Check that the PC is connected via Ethernet cable and on the same known local network.',
  'Confira na BIOS/UEFI se Wake-on-LAN / PME está habilitado (e se ErP não corta energia da placa de rede).':
      'Check in BIOS/UEFI that Wake-on-LAN / PME is enabled (and that ErP does not cut power to the network adapter).',
  'Confira a placa de rede e o driver no Windows (Gerenciamento de Energia > permitir Magic Packet).':
      'Check the network adapter and driver in Windows (Power Management > allow Magic Packet).',
  'Confira o estado de energia suportado: teste primeiro em repouso (S3) na tomada. Despertar por Wi-Fi, notebook fora da tomada, hibernação ou PC desligado depende do hardware e configuração.':
      'Check the supported power state: test sleep (S3) while plugged in first. Waking over Wi-Fi, on battery, from hibernation, or while powered off depends on hardware and configuration.',
  'Wake-on-LAN não configurado': 'Wake-on-LAN not configured',
  'Nenhum endereço MAC salvo para "{targetName}". Valide a interface e confirme o MAC antes de tentar acordar este PC.':
      'No MAC address saved for "{targetName}". Validate the interface and confirm the MAC before trying to wake this PC.',
  'MAC inválido': 'Invalid MAC',
  'O endereço MAC "{mac}" de "{targetName}" é inválido. Use 6 octetos hexadecimais (ex.: 02:1A:2B:3C:4D:5E).':
      'The MAC address "{mac}" for "{targetName}" is invalid. Use 6 hexadecimal octets (e.g. 02:1A:2B:3C:4D:5E).',
  'Porta WoL inválida': 'Invalid WoL port',
  'A porta UDP {port} é inválida. Use uma porta entre 1 e 65535 (padrão: 9).':
      'UDP port {port} is invalid. Use a port between 1 and 65535 (default: 9).',
  'Rede Tailscale / VPN detectada': 'Tailscale / VPN network detected',
  'Tailscale não transporta broadcast Wake-on-LAN do segmento local. O pacote pode não alcançar "{targetName}" fora da LAN conhecida.':
      'Tailscale does not carry local-segment Wake-on-LAN broadcasts. The packet may not reach "{targetName}" outside the known LAN.',
  'Possível mudança de Wi-Fi': 'Possible Wi-Fi change',
  'O IP atual do celular ({currentClientIp}) está em uma sub-rede diferente da LAN salva de "{targetName}" ({effectiveTargetIp}).':
      'Your phone\'s current IP ({currentClientIp}) is on a different subnet than the saved LAN of "{targetName}" ({effectiveTargetIp}).',
  'Interface Wi-Fi detectada': 'Wi-Fi interface detected',
  'O MAC de "{targetName}" pertence a uma interface Wi-Fi. Wake-on-LAN sem fio depende do hardware/driver; Ethernet é mais confiável.':
      'The MAC for "{targetName}" belongs to a Wi-Fi interface. Wireless Wake-on-LAN depends on hardware/drivers; Ethernet is more reliable.',
  'Pronto na LAN conhecida': 'Ready on known LAN',
  'MAC {mac} validado para "{targetName}" na rede local.':
      'MAC {mac} validated for "{targetName}" on the local network.',
  'Enviando pedido Wake-on-LAN para {targetName} ({mac})...':
      'Sending Wake-on-LAN request to {targetName} ({mac})...',
  'Falha ao enviar Magic Packet para {targetName}: {error}':
      'Failed to send Magic Packet to {targetName}: {error}',
  'Não foi possível enviar o pacote Wake-on-LAN pela rede atual.':
      'Could not send the Wake-on-LAN packet on the current network.',
  'Verificação cancelada.': 'Verification cancelled.',
  'Pedido enviado para {targetName} ({mac}). Aguardando o PC voltar a responder...':
      'Request sent to {targetName} ({mac}). Waiting for the PC to respond...',
  'Pedido enviado para {targetName}, mas sem confirmação automática da conexão pareada.':
      'Request sent to {targetName}, without automatic confirmation from the paired connection.',
  'Verificação cancelada ao trocar de alvo.':
      'Verification cancelled after switching target.',
  'Pedido enviado — verificando resposta de {targetName} ({attempt}/{maxAttempts})...':
      'Request sent — checking response from {targetName} ({attempt}/{maxAttempts})...',
  '{targetName} voltou a responder na conexão pareada.':
      '{targetName} is responding again on the paired connection.',
  'Pedido enviado para {targetName}, mas sem confirmação após {maxAttempts} verificações. Enviar o pacote não garante que o PC acordou.':
      'Request sent to {targetName}, with no confirmation after {maxAttempts} checks. Sending the packet does not guarantee the PC woke up.',
  'Controles rápidos': 'Quick controls',
  'Tela e arquivos': 'Screen and files',
  'Automação': 'Automation',

  // Modo Apresentador
  'Apresentador': 'Presenter',
  'Modo Apresentador': 'Presenter Mode',
  'Abrir Modo Apresentador': 'Open Presenter Mode',
  'Cronômetro da apresentação': 'Presentation timer',
  'Iniciar cronômetro': 'Start timer',
  'Pausar cronômetro': 'Pause timer',
  'Zerar cronômetro': 'Reset timer',
  'Iniciar do início': 'Start from beginning',
  'Slide atual': 'Current slide',
  'Tela preta': 'Blank screen',
  'Encerrar': 'End slideshow',
  'Segure para apontar': 'Hold to point',
  'Segure para apontar ou ative para alternar':
      'Hold to point or activate to toggle',
  'Ative novamente para parar de apontar': 'Activate again to stop pointing',
  'Segure ou toque para apontar': 'Hold or tap to point',
  'Pronto': 'Ready',
  'Apontando…': 'Pointing…',
  'Ponteiro': 'Pointer',
  'Slide anterior': 'Previous slide',
  'Próximo slide': 'Next slide',
  'Próximo': 'Next',
  'Botões de volume navegam os slides': 'Volume keys navigate slides',
  'Opções do apresentador': 'Presenter options',
  'Fechar opções do apresentador': 'Close presenter options',
  'Ponteiro por movimento (giroscópio)': 'Motion pointer (gyroscope)',
  'Permite apontar movendo o celular. Desative para usar apenas os botões direcionais.':
      'Lets you point by moving your phone. Turn off to use directional buttons only.',
  'Desative para usar as teclas de volume no volume do sistema e do TalkBack.':
      'Turn off to use hardware volume keys for system and TalkBack volume.',
  'Mostrar controle direcional do ponteiro': 'Show directional pointer pad',
  'Ocultar controle direcional do ponteiro': 'Hide directional pointer pad',
  'Mover ponteiro': 'Move pointer',
  'Mover ponteiro para cima': 'Move pointer up',
  'Mover ponteiro para baixo': 'Move pointer down',
  'Mover ponteiro para a esquerda': 'Move pointer left',
  'Mover ponteiro para a direita': 'Move pointer right',

  // Card de Entrada Remota (Trackpad & Teclado Remoto)
  'Trackpad & Teclado Remoto': 'Trackpad & Remote Keyboard',
  'Alvo: {pc}': 'Target: {pc}',
  'Controle o cursor do mouse, cliques esquerdo/direito, atalhos do teclado e envio de texto sem fios com proteção contra bloqueio.':
      'Control the mouse cursor, left/right clicks, keyboard shortcuts, and wireless text input with lock protection.',
  'Abrir Trackpad': 'Open Trackpad',

  // Share Push (PC -> Celular)
  'Arquivo recebido de {host}': 'File received from {host}',
  '{count} arquivos recebidos de {host}': '{count} files received from {host}',
  'Baixar todos': 'Download all',
  'Link recebido de {host}': 'Link received from {host}',
  'Abrir': 'Open',
  'Copiar': 'Copy',
  'Notificação de compartilhamento inválida.': 'Invalid share notification.',
  'Este envio expirou ou não está mais disponível.':
      'This share expired or is no longer available.',
  'Tipo de compartilhamento não suportado.': 'Unsupported share type.',
  'Link bloqueado: apenas URLs http e https são permitidas.':
      'Link blocked: only http and https URLs are allowed.',
  'Link copiado para a área de transferência.': 'Link copied to clipboard.',
  'Não foi possível abrir o link no navegador.':
      'Could not open the link in the browser.',
  'Link aberto no navegador.': 'Link opened in browser.',
  'Dados do arquivo recebido estão incompletos.':
      'Received file payload is incomplete.',
  'Dados do lote de arquivos recebidos estão incompletos.':
      'Received file batch payload is incomplete.',
  'Dados de um arquivo do lote estão incompletos.':
      'A file entry in the batch payload is incomplete.',
  'Falha na verificação SHA-256 do arquivo baixado.':
      'SHA-256 verification failed for the downloaded file.',
  'Falha na verificação SHA-256 de {name}.':
      'SHA-256 verification failed for {name}.',
  'Arquivo recebido do PC: {name}': 'File received from PC: {name}',
  '{count} arquivos recebidos do PC': '{count} files received from PC',
  '{name} baixado e verificado com sucesso.':
      '{name} downloaded and verified successfully.',
  '{count} arquivos baixados e verificados com sucesso.':
      '{count} files downloaded and verified successfully.',
  'Não foi possível baixar o arquivo do PC. O link pode ter expirado.':
      'Could not download the file from the PC. The link may have expired.',
  'Não foi possível baixar todos os arquivos do PC. Um dos links pode ter expirado.':
      'Could not download all files from the PC. One of the links may have expired.',
  'Enviar para o celular': 'Send to phone',
  'Link': 'Link',
  'Link (URL)': 'Link (URL)',
  'Arquivo local': 'Local file',
  'Endereço (http ou https)': 'Address (http or https)',
  'Caminho local do arquivo no PC': 'Local file path on PC',
  'Para arquivos fora das pastas compartilhadas.':
      'For files outside shared folders.',
  'Informar caminho manualmente': 'Enter a file path manually',
  'Pasta de saída': 'Shared Outbound',
  'Pasta de entrada': 'Shared Inbound',
  'Esta pasta está vazia.': 'This folder is empty.',
  'Não foi possível listar esta pasta.': 'Could not load this folder.',
  'Tentar novamente': 'Try again',
  'Remover arquivo selecionado': 'Remove selected file',
  'Todos os celulares conectados': 'All connected phones',
  'Conectado': 'Connected',
  'Nenhum celular pareado ainda. Pareie um celular pelo QR code para enviar links e arquivos.':
      'No phones paired yet. Pair a phone via QR code to send links and files.',
  'Disponível quando aberto localmente neste PC. Arquivos ficam disponíveis por 10 minutos.':
      'Available when opened locally on this PC. Files stay available for 10 minutes.',
  'Enviar agora': 'Send now',
  'Informe uma URL válida iniciada com http:// ou https://.':
      'Enter a valid URL starting with http:// or https://.',
  'Selecione um arquivo ou informe o caminho completo no PC.':
      'Select a file or enter its full path on this PC.',
  'Informe o caminho completo de um arquivo neste PC.':
      'Enter the full path of a file on this PC.',
  'Arquivo "{name}" enviado para o celular (disponível por 10 min).':
      'File "{name}" sent to phone (available for 10 min).',
  'Arquivo "{name}" enviado para o celular (válido por 10 min).':
      'File "{name}" sent to phone (valid for 10 min).',
  'Link enviado para o celular.': 'Link sent to phone.',
  'Não foi possível enviar para o celular.': 'Could not send to phone.',
  'O envio para o celular só pode ser iniciado localmente neste PC.':
      'Send to phone can only be started locally on this PC.',
  'Abrir links recebidos automaticamente': 'Auto-open received links',
  'Abre no navegador do celular assim que um link for enviado pelo PC':
      'Opens in your phone browser as soon as a link is sent from the PC',

  // Multi-monitor display switcher
  'Selecionar monitor': 'Select display',
  'Principal': 'Primary',

  // Dispositivos Pareados (Centro de Segurança)
  'Gerenciar Dispositivos Pareados': 'Manage Paired Devices',
  'Dispositivos Pareados': 'Paired Devices',
  'Revogar este dispositivo?': 'Revoke this device?',
  'Revogar dispositivo pareado?': 'Revoke paired device?',
  'O dispositivo "{name}" perderá imediatamente a autorização e qualquer sessão de controle remoto ativa será encerrada.':
      'Device "{name}" will immediately lose authorization and any active remote control session will be ended.',
  'Atenção: este é o dispositivo atualmente em uso. Ao revogá-lo, você perderá o controle remoto deste PC até parear novamente via QR.':
      'Warning: this is the device currently in use. Revoking it will end your remote control of this PC until you pair again via QR.',
  'Revogar': 'Revoke',
  'Dispositivo "{name}" revogado.': 'Device "{name}" revoked.',
  'Dispositivo {id} ({date})': 'Device {id} ({date})',
  'Dispositivo {id}': 'Device {id}',
  'Nunca': 'Never',
  'Audite os aparelhos com acesso a este PC, ajuste o papel de controle ou revogue dispositivos perdidos.':
      'Audit devices with access to this PC, adjust control roles, or revoke lost devices.',
  'Nenhum dispositivo pareado encontrado.': 'No paired devices found.',
  'Este dispositivo': 'This device',
  'Sessão ativa': 'Active session',
  'Plataforma desconhecida': 'Unknown platform',
  'Pareado: {time}': 'Paired: {time}',
  'Último acesso: {time}': 'Last seen: {time}',
  'Controle total': 'Full control',
  'Somente leitura': 'Viewer only',
  'Revogar um dispositivo invalida sua credencial e encerra sua sessão ativa sem desconectar outros aparelhos pareados.':
      'Revoking a device invalidates its credential and ends its active session without disconnecting other paired devices.',

  // Backups locais, prévia de restauração e reversão
  'Locais': 'Local',
  'Confirmar restauração?': 'Confirm restore?',
  'Um ponto de segurança automático será salvo no PC antes de aplicar estas alterações.':
      'An automatic safety snapshot will be saved on the PC before applying these changes.',
  'Perfis: {added} novo(s), {replaced} substituído(s)':
      'Profiles: {added} new, {replaced} replaced',
  'Rotinas: {added} nova(s), {replaced} substituída(s)':
      'Routines: {added} new, {replaced} replaced',
  'Permissões: {added} nova(s), {replaced} atualizada(s)':
      'Permissions: {added} new, {replaced} updated',
  'Perfis que serão substituídos:': 'Profiles to be replaced:',
  '{n} botão(ões) privilegiado(s) exigirão confirmação segura ou uso no PC.':
      '{n} privileged button(s) will require safe confirmation or PC usage.',
  'Prévia: {added} perfil(is) novo(s), {replaced} substituído(s).':
      'Preview: {added} new profile(s), {replaced} replaced.',
  'Reverter': 'Rollback',
  'Reverter restauração': 'Rollback restore',
  'Configuração revertida para o ponto de segurança.':
      'Configuration rolled back to the safety snapshot.',
  'Falha ao reverter para o ponto de segurança.':
      'Failed to roll back to the safety snapshot.',
  'Configurações de backup local salvas.': 'Local backup settings saved.',
  'Backup local criado com sucesso.': 'Local backup created successfully.',
  'Não foi possível pré-visualizar o snapshot.':
      'Could not preview the snapshot.',
  'Restaurar backup local?': 'Restore local backup?',
  'Snapshot restaurado com sucesso.': 'Snapshot restored successfully.',
  'Falha ao restaurar snapshot.': 'Failed to restore snapshot.',
  'Agendado': 'Scheduled',
  'Inicialização': 'Startup',
  'Segurança': 'Safety',
  'Manual': 'Manual',
  'Agende backups automáticos no PC, controle quantos snapshots manter e reverta restaurações com segurança.':
      'Schedule automatic backups on the PC, control how many snapshots to keep, and safely roll back restores.',
  'Agendamento e retenção': 'Schedule and retention',
  'Desativado': 'Disabled',
  'Diário': 'Daily',
  'Semanal': 'Weekly',
  'Manter últimos snapshots: {n}': 'Keep latest snapshots: {n}',
  'Diminuir retenção': 'Decrease retention',
  'Aumentar retenção': 'Increase retention',
  'Backup ao iniciar o PC': 'Backup on PC startup',
  'Salvar agenda': 'Save schedule',
  'Backup agora': 'Backup now',
  'Último ponto de segurança disponível': 'Latest safety snapshot available',
  'Histórico de snapshots ({n})': 'Snapshot history ({n})',
  'Nenhum backup local salvo ainda.': 'No local backups saved yet.',
  '{p} perfis · {r} rotinas · {d} permissões':
      '{p} profiles · {r} routines · {d} permissions',
  'Desafixar snapshot': 'Unpin snapshot',
  'Fixar snapshot': 'Pin snapshot',
  'Excluir snapshot': 'Delete snapshot',

  // Configurações do trackpad
  'Configurações do trackpad': 'Trackpad settings',
  'Sensibilidade do cursor': 'Pointer sensitivity',
  'Velocidade da rolagem': 'Scroll speed',
  'Inverter direção da rolagem': 'Invert scroll direction',
  'Inverte o sentido da rolagem com dois dedos (rolagem natural)':
      'Reverses two-finger scroll direction (natural scrolling)',

  // Reachability & inline Wake-on-LAN
  'Verificando': 'Checking',
  'Acordar': 'Wake',
  'Acordar (WoL)': 'Wake (WoL)',
  'Acordando...': 'Waking...',
  'Configurar WoL': 'Configure WoL',

  // Transfers & File Manager
  'Pastas restritas: Pasta de saída (PC ➔ Celular) & Pasta de entrada (Celular ➔ PC)':
      'Restricted folders: Outbound folder (PC ➔ Phone) & Inbound folder (Phone ➔ PC)',
  'Disponíveis para Download (Pasta de saída)':
      'Available for Download (Outbound folder)',
  'Nenhum arquivo disponível na pasta de saída do PC.':
      'No files available in the PC outbound folder.',
  'Cancelar download': 'Cancel download',
  'Não foi possível compartilhar o arquivo.': 'Could not share the file.',
  '{count} arquivo(s) não puderam ser lidos.':
      '{count} file(s) could not be read.',
  'Pasta "{name}" criada.': 'Folder "{name}" created.',
  'Erro ao criar pasta: {error}': 'Error creating folder: {error}',
  'Novo nome': 'New name',
  'Renomeado para "{name}".': 'Renamed to "{name}".',
  'Erro ao renomear: {error}': 'Error renaming: {error}',
  'Mover para a Lixeira': 'Move to Recycle Bin',
  'Mover "{name}" para a Lixeira do PC?':
      'Move "{name}" to the PC Recycle Bin?',
  '"{name}" movido para a Lixeira.': '"{name}" moved to the Recycle Bin.',
  'Erro ao excluir: {error}': 'Error deleting: {error}',
  'Mais ações': 'More actions',
  'Enviando': 'Sending',
  'Enviando...': 'Uploading...',
  'Enviando arquivos...': 'Uploading files...',
  'Enviando {name}': 'Uploading {name}',
  'Progresso do envio': 'Upload progress',
  'Progresso do envio de {name}': 'Upload progress for {name}',
  'Progresso do download de {name}': 'Download progress for {name}',
  'Preparando a retomada…': 'Preparing to resume…',
  'Preparando arquivo (PC legado)…': 'Preparing file (legacy PC)…',
  '{transferred} de {total}': '{transferred} of {total}',

  // Media & PC Audio Stream
  'Silenciar áudio do PC': 'Mute PC audio',
  'Ouvir áudio do PC': 'Listen to PC audio',
  'Mostrar estatísticas do stream': 'Show stream diagnostics',
  'Ocultar estatísticas do stream': 'Hide stream diagnostics',
  'Conectando áudio do PC...': 'Connecting PC audio...',
  'Áudio do PC ocupado por outro dispositivo.':
      'PC audio is busy on another device.',
  'Serviço de áudio do PC indisponível no momento.':
      'PC audio service is currently unavailable.',
  'Não foi possível reproduzir o áudio do PC.': 'Could not play PC audio.',
  'A conexão de áudio do PC foi encerrada.': 'PC audio connection was closed.',
  'Dispensar aviso de áudio': 'Dismiss audio notice',
  'Desativar aleatório': 'Disable shuffle',
  'Ativar aleatório': 'Enable shuffle',
  'Retroceder 10 segundos': 'Rewind 10 seconds',
  'Avançar 10 segundos': 'Forward 10 seconds',
  'Repetir lista': 'Repeat list',
  'Repetir faixa': 'Repeat track',
  'Repetição desativada': 'Repeat off',

  // Wave 3: Display control, Desktop stream & Window switcher, Clipboard history
  'Não foi possível ajustar o brilho.': 'Could not adjust brightness.',
  'Modo de projeção atualizado.': 'Projection mode updated.',
  'Não foi possível alterar o modo de projeção.':
      'Could not change projection mode.',
  'Tela do PC': 'PC screen only',
  'Estender': 'Extend',
  'Segunda tela': 'Second screen only',
  'Monitores e projeção': 'Displays & projection',
  'PC bloqueado.': 'PC locked.',
  'Diagnóstico do stream': 'Stream diagnostics',
  'Taxa': 'Bitrate',
  'Diagnóstico da transmissão': 'Stream diagnostics',
  'Não foi possível controlar a janela.': 'Could not control the window.',
  'Deseja fechar "{title}"?': 'Close "{title}"?',
  'Não foi possível listar as janelas.': 'Could not list open windows.',
  'Minimizar': 'Minimize',
  'Maximizar': 'Maximize',
  'Não foi possível carregar o histórico da área de transferência.':
      'Could not load clipboard history.',
  'Nenhuma imagem disponível no PC.': 'No image available on the PC.',
  'Falha ao ler imagem da área de transferência.':
      'Failed to read clipboard image.',
  'Item restaurado na área de transferência do PC.':
      'Item restored to the PC clipboard.',
  'Não foi possível restaurar o item.': 'Could not restore the item.',
  'Histórico da área de transferência': 'Clipboard history',
  'Ler imagem do PC': 'Read image from PC',
  'Imagem da área de transferência do PC': 'PC clipboard image',
  'Nenhum item recente na área de transferência.': 'No recent clipboard items.',
  'Imagem PNG ({w}x{h})': 'PNG Image ({w}x{h})',
  'Texto': 'Text',
  'Restaurar no PC': 'Restore on PC',

  // Display control & brightness
  'Tela e brilho': 'Display & brightness',
  'Modo de projeção': 'Projection mode',
  'Brilho dos monitores': 'Monitor brightness',
  'Brilho de {monitor}': 'Brightness for {monitor}',
  'Conecte-se ao PC para controlar o brilho e o modo de projeção.':
      'Connect to the PC to control brightness and projection mode.',
  'Consultando monitores conectados...': 'Checking connected monitors...',
  'Carregando monitores...': 'Loading monitors...',
  'Host desatualizado: atualize o Command no PC para controlar brilho e projeção.':
      'Outdated host: update Command on the PC to control brightness and projection.',
  'Nenhuma sessão interativa ativa disponível no PC.':
      'No active interactive session available on the PC.',
  'Modo somente leitura: este dispositivo não tem permissão para alterar brilho ou projeção.':
      'Read-only mode: this device does not have permission to change brightness or projection.',
  'Nenhum monitor detectado na sessão atual.':
      'No monitor detected in the current session.',
  'Sem suporte': 'Unsupported',
  'Este monitor não suporta controle de brilho (DDC/CI indisponível).':
      'This monitor does not support brightness control (DDC/CI unavailable).',
  'Não foi possível consultar os monitores: {e}':
      'Could not query monitors: {e}',
  'Falha ao ajustar o brilho da tela.': 'Failed to adjust display brightness.',
  'Não foi possível ajustar o brilho: {error}':
      'Could not adjust brightness: {error}',
  'Modo de projeção alterado para {mode}.':
      'Projection mode changed to {mode}.',
  'Falha ao alterar o modo de projeção.': 'Failed to change projection mode.',
  'Não foi possível alterar o modo de projeção: {error}':
      'Could not change projection mode: {error}',

  // Clipboard image sync & volatile history
  'Formato de imagem da área de transferência não suportado.':
      'Unsupported clipboard image format.',
  'A imagem excede o limite de 10 MiB.': 'Image exceeds the 10 MiB limit.',
  'Imagem enviada para o PC ({size} KiB).': 'Image sent to PC ({size} KiB).',
  'Não foi possível enviar a imagem para o PC. Confira a conexão.':
      'Could not send image to the PC. Check your connection.',
  'Imagem do PC copiada para este dispositivo.':
      'PC image copied to this device.',
  'Não foi possível copiar a imagem neste dispositivo.':
      'Could not copy the image to this device.',
  'A área de transferência do PC não contém texto nem imagem.':
      'The PC clipboard has no text or image.',
  'A área de transferência do PC excede o limite permitido.':
      'The PC clipboard exceeds the allowed limit.',
  'Histórico da área de transferência limpo.': 'Clipboard history cleared.',
  'Não foi possível limpar o histórico da área de transferência.':
      'Could not clear clipboard history.',
  'Não foi possível baixar a imagem do histórico.':
      'Could not download the history image.',
  'Imagem copiada para este dispositivo.': 'Image copied to this device.',
  'Item de histórico sem conteúdo de texto.':
      'History item has no text content.',
  'Texto copiado para este dispositivo.': 'Text copied to this device.',
  'Não foi possível copiar o item para este dispositivo.':
      'Could not copy item to this device.',
  'Não foi possível restaurar o item na área de transferência do PC.':
      'Could not restore item to the PC clipboard.',
  'Miniatura da imagem copiada': 'Copied image thumbnail',
  'Carregando miniatura da imagem': 'Loading image thumbnail',
  'Imagem na área de transferência': 'Clipboard image',
  'Copiar item do histórico para este dispositivo':
      'Copy history item to this device',
  'Copiar aqui': 'Copy here',
  'Atualizar histórico': 'Refresh history',
  'Armazenado apenas em memória no PC (até 20 itens; senhas são ignoradas).':
      'Stored in PC memory only (up to 20 items; passwords are skipped).',
  'Carregando histórico da área de transferência': 'Loading clipboard history',
  'Nenhum item no histórico recente. Copie texto ou imagem no PC para começar.':
      'No recent history items. Copy text or an image on your PC to get started.',

  // Encerramento protegido de processos (Top Processos)
  'Encerrar processo': 'Terminate process',
  'Escolha "Fechar normalmente" para solicitar o fechamento seguro da janela ou "Forçar encerramento" para interromper o processo imediatamente.':
      'Choose "Close normally" to request a graceful window close, or "Force quit" to stop the process immediately.',
  'Alterações não salvas neste aplicativo podem ser perdidas.':
      'Unsaved changes in this application may be lost.',
  'Fechar normalmente': 'Close normally',
  'Forçar encerramento': 'Force quit',
  'Processo protegido do sistema': 'Protected system process',
  'Encerrar {name}': 'Terminate {name}',
  'Conecte-se ao PC para encerrar processos.':
      'Connect to the PC to terminate processes.',
  'Processo "{name}" (PID {pid}) encerrado.':
      'Process "{name}" (PID {pid}) terminated.',
  'Não foi possível encerrar o processo "{name}".':
      'Could not terminate process "{name}".',

  // Transferência em lote retomável (Share Push)
  'Recebendo arquivos do PC': 'Receiving files from PC',
  '{verified} de {total} arquivos verificados':
      '{verified} of {total} files verified',
  '{failed} arquivo(s) falharam. Os {verified} arquivo(s) já verificados foram preservados.':
      '{failed} file(s) failed. The {verified} already verified file(s) were preserved.',
  'Compartilhar {count} verificados': 'Share {count} verified',
  'Tentar novamente ({count})': 'Retry ({count})',
  'Compartilhar arquivos': 'Share files',
  'Transferência em lote cancelada.': 'Batch transfer cancelled.',
  'Nenhum arquivo verificado disponível para compartilhar.':
      'No verified files available to share.',
  'Não foi possível compartilhar os arquivos verificados.':
      'Could not share the verified files.',
  'Falha ao baixar {name}.': 'Failed to download {name}.',
  'Aguardando': 'Pending',
  'Verificado': 'Verified',
  'Falha no download': 'Download failed',
  'Cancelado': 'Cancelled',

  // Energia: hibernar, logoff e agendamento de energia
  'Hibernar PC': 'Hibernate PC',
  'Sair da sessão': 'Sign out',
  'Hibernar agora': 'Hibernate now',
  'Sair agora': 'Sign out now',
  'A sessão atual do Windows será encerrada. Aplicativos abertos serão fechados e o trabalho não salvo pode ser perdido.':
      'The current Windows session will be signed out. Open apps will close and unsaved work may be lost.',
  'O PC salvará a sessão atual em disco e será desligado. A conexão será interrompida até que o computador seja religado.':
      'The PC will save the current session to disk and power off. The connection will drop until the computer is turned back on.',
  'Quando executar': 'When to run',
  'Agora': 'Now',
  '15 min': '15 min',
  '30 min': '30 min',
  '1 h': '1 h',
  '2 h': '2 h',
  'Atraso em minutos (1 a 1440)': 'Delay in minutes (1 to 1440)',
  'Informe um valor entre 1 e 1440 minutos.':
      'Enter a value between 1 and 1440 minutes.',
  'Agendar ação': 'Schedule action',
  'Ação "{actionName}" agendada com sucesso!':
      'Action "{actionName}" scheduled successfully!',
  'Agendamento de energia cancelado.': 'Scheduled power action cancelled.',
  'Não foi possível cancelar o agendamento.':
      'Could not cancel the scheduled action.',
  'Não foi possível cancelar o agendamento: {error}':
      'Could not cancel the scheduled action: {error}',
  'Ação de energia': 'Power action',
  '{action} agendado': '{action} scheduled',
  'Executa em {countdown}': 'Runs in {countdown}',

  // Monitor DDC/CI: contraste e entrada de vídeo
  'Contraste': 'Contrast',
  'Contraste de {monitor}': 'Contrast for {monitor}',
  'Entrada de vídeo': 'Video input',
  'Falha ao ajustar o contraste da tela.': 'Failed to adjust display contrast.',
  'Não foi possível ajustar o contraste: {error}':
      'Could not adjust contrast: {error}',
  'Entrada de vídeo alterada para {input}.': 'Video input changed to {input}.',
  'Falha ao alterar a entrada de vídeo.': 'Failed to switch video input.',
  'Não foi possível alterar a entrada de vídeo: {error}':
      'Could not switch video input: {error}',

  // Gerenciador de arquivos remoto: abrir no PC, copiar/mover, miniaturas e lote
  'Recortar': 'Cut',
  'Abrindo "{name}" no PC...': 'Opening "{name}" on PC...',
  'Não foi possível abrir no PC: {error}': 'Could not open on PC: {error}',
  'Compactando ZIP ({count})...': 'Zipping ({count})...',
  'Excluindo {count} item(ns)...': 'Deleting {count} item(s)...',
  'Colando {count} item(ns)...': 'Pasting {count} item(s)...',
  '{count} item(ns) pronto(s) para mover': '{count} item(s) ready to move',
  '{count} item(ns) pronto(s) para copiar': '{count} item(s) ready to copy',
  'Colar aqui': 'Paste here',
  'Limpar área de transferência': 'Clear clipboard',
  'Copiar selecionados': 'Copy selected',
  'Recortar selecionados': 'Cut selected',
  'Itens já existem no destino': 'Items already exist in destination',
  'Alguns itens já existem nesta pasta. Como deseja prosseguir?':
      'Some items already exist in this folder. How would you like to proceed?',
  'Manter ambos': 'Keep both',
  '{count} item(ns) movido(s).': '{count} item(s) moved.',
  '{count} item(ns) copiado(s).': '{count} item(s) copied.',
  '{succeeded} concluído(s), {failed} falha(s).':
      '{succeeded} succeeded, {failed} failed.',
  'Não foi possível colar os itens selecionados.':
      'Could not paste the selected items.',
  'Erro ao colar: {error}': 'Paste error: {error}',
  'Não foi possível excluir {failed} item(ns).':
      'Could not delete {failed} item(s).',
  'Alguns itens não puderam ser excluídos.': 'Some items could not be deleted.',
};
