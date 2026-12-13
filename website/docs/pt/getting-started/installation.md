# Instalação

O Command tem duas partes: o **app para Windows** (servidor) e o **app Android** (o seu deck). Os
dois vêm anexados em toda [release no GitHub](https://github.com/playertwo1/Command/releases/latest).

## Windows

1. Baixe o **`Command-Setup.exe`** da release mais recente.
2. Execute. A instalação é por usuário (não pede administrador) e cria atalhos na área de trabalho
   e no menu Iniciar.
3. Na primeira execução, o Command liga o **Iniciar com o Windows** e oferece liberar o
   [firewall](#firewall) para a rede local.

O Command instalado **se atualiza sozinho**: ele procura versões novas nas releases do GitHub,
baixa em segundo plano e aplica a atualização na próxima vez que abrir. Para atualizar na hora, use
**Procurar atualização** no menu da bandeja. Para desinstalar, use *Configurações → Aplicativos* do
Windows.

??? note "Prefere sem instalar?"
    As releases atuais não trazem a versão em zip (`Command-win-x64.zip`). Use o
    **`Command-Setup.exe`**, que instala só para o seu usuário e não pede administrador.

O app não tem janela. Ele fica na **bandeja do sistema**, e uma notificação confirma que está rodando
em `http://localhost:4787/`. O build é autocontido, então você não precisa instalar o .NET.

!!! warning "Windows SmartScreen"
    O executável ainda não tem assinatura de código, então o Windows pode mostrar *"O Windows protegeu
    o computador"*. Clique em **Mais informações → Executar assim mesmo**.

### Menu da bandeja

Clique com o botão direito no ícone da bandeja:

| Item | O que faz |
|---|---|
| **Abrir no navegador** | Abre o configurador em `http://localhost:4787/` (o clique duplo no ícone faz o mesmo). |
| **Parear dispositivo (QR)…** | Mostra o QR code de pareamento para o celular. |
| **Iniciar com o Windows** | Inicia o Command quando você entra no Windows. |
| **Liberar no firewall (rede local)** | Cria as regras do [firewall](#firewall). Marcado quando elas já existem. |
| **Procurar atualização** | Procura uma versão nova e, quando há uma baixada, vira **Reiniciar para atualizar**. |
| **Sair** | Fecha o Command. |

### Firewall { #firewall }

O celular se conecta ao PC por **TCP 4787**, e a descoberta automática do servidor usa **UDP 7573**.
O jeito mais fácil é o item **Liberar no firewall (rede local)** do menu da bandeja (o instalador
oferece isso na primeira execução). O Windows pede permissão de administrador, e as regras valem
só para aparelhos da sua sub-rede local, mesmo que o Wi-Fi esteja marcado como rede Pública.

Para criar as mesmas regras à mão, use um PowerShell como administrador:

```powershell
New-NetFirewallRule -DisplayName "Command (TCP 4787)" -Direction Inbound -Protocol TCP -LocalPort 4787 -RemoteAddress LocalSubnet -Action Allow
New-NetFirewallRule -DisplayName "Command discovery (UDP 7573)" -Direction Inbound -Protocol UDP -LocalPort 7573 -RemoteAddress LocalSubnet -Action Allow
```

## Android

1. No celular, abra a [release mais recente](https://github.com/playertwo1/Command/releases/latest)
   e baixe o APK, que tem o nome **`Command-vX.Y.Z.apk`** (a versão no lugar de `X.Y.Z`; por
   exemplo, `Command-v1.15.0.apk`). Para conferir o download, compare o SHA-256 do arquivo com o
   valor em **`SHA256SUMS-vX.Y.Z.txt`**, anexado à mesma release.
2. Abra o arquivo e permita a instalação de fontes desconhecidas quando o Android pedir.
3. Abra o **Command** e siga para o [Pareamento](pairing.md).

É preciso ter Android 7.0 ou mais recente. O app usa a câmera só para ler os QR codes de pareamento.
