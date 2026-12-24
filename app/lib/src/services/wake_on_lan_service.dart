import 'dart:io';
import 'dart:typed_data';

import 'package:command/core/core.dart';

/// Função injetável para envio do datagrama UDP (permite testes isolados sem rede real).
typedef WakePacketSender =
    Future<int> Function(Uint8List packet, String targetIp, int port);

/// Verificação limitada da conexão pareada para confirmar que o PC voltou a responder.
typedef WakeConnectionProbe = Future<bool> Function();

enum WakeVerificationStatus {
  idle,
  sending,
  sentWaiting,
  confirmed,
  unconfirmed,
  error,
}

class WakeDiagnosticResult {
  final String readiness; // ready, warning, error
  final String title;
  final String message;
  final List<String> steps;
  final bool isTailscaleWarning;
  final bool isWifiChangeWarning;
  final bool isWifiInterfaceWarning;

  const WakeDiagnosticResult({
    required this.readiness,
    required this.title,
    required this.message,
    this.steps = const [],
    this.isTailscaleWarning = false,
    this.isWifiChangeWarning = false,
    this.isWifiInterfaceWarning = false,
  });

  bool get isBlockingError => readiness == 'error';
}

class WakeVerificationResult {
  final WakeVerificationStatus status;
  final String targetName;
  final String macAddress;
  final String broadcastIp;
  final int port;
  final int attemptsUsed;
  final int maxAttempts;
  final String summary;
  final List<String> troubleshootingSteps;
  final bool cancelled;

  const WakeVerificationResult({
    required this.status,
    required this.targetName,
    required this.macAddress,
    required this.broadcastIp,
    required this.port,
    required this.attemptsUsed,
    required this.maxAttempts,
    required this.summary,
    this.troubleshootingSteps = const [],
    this.cancelled = false,
  });
}

/// Serviço para validação, diagnóstico, envio e verificação de Wake-on-LAN (Magic Packet UDP).
class WakeOnLanService {
  static const int defaultPort = 9;
  static const int defaultMaxAttempts = 5;
  static const Duration defaultPollInterval = Duration(seconds: 3);

  /// Converte string de MAC ("AA:BB:CC:DD:EE:FF" ou "AA-BB-CC-DD-EE-FF") em 6 bytes.
  /// Rejeita formatos inválidos, MAC zerado (00:00:00:00:00:00) e broadcast (FF:FF:FF:FF:FF:FF).
  /// Lança [FormatException] se o endereço não for válido.
  static List<int> parseMacAddress(String mac) {
    final clean = mac.trim();
    final parts = clean.contains(':')
        ? clean.split(':')
        : clean.contains('-')
        ? clean.split('-')
        : <String>[];

    if (parts.length != 6) {
      throw FormatException(
        tr(
          'Endereço MAC inválido (deve conter 6 octetos hexadecimais): "{mac}"',
          {'mac': mac},
        ),
      );
    }

    final bytes = <int>[];
    for (final part in parts) {
      if (part.isEmpty || part.length > 2) {
        throw FormatException(
          tr('Octeto inválido "{part}" no MAC "{mac}"', {
            'part': part,
            'mac': mac,
          }),
        );
      }
      final byteVal = int.tryParse(part, radix: 16);
      if (byteVal == null || byteVal < 0 || byteVal > 255) {
        throw FormatException(
          tr('Valor hex inválido "{part}" no MAC "{mac}"', {
            'part': part,
            'mac': mac,
          }),
        );
      }
      bytes.add(byteVal);
    }

    if (bytes.every((b) => b == 0x00) || bytes.every((b) => b == 0xFF)) {
      throw FormatException(
        tr('Endereço MAC reservado ou inválido para Wake-on-LAN: "{mac}"', {
          'mac': mac,
        }),
      );
    }

    return bytes;
  }

  /// Valida se [mac] é um endereço MAC utilizável para Wake-on-LAN.
  static bool isValidMacAddress(String? mac) {
    if (mac == null || mac.trim().isEmpty) return false;
    try {
      parseMacAddress(mac);
      return true;
    } on FormatException {
      return false;
    }
  }

  /// Normaliza um MAC válido para o formato canônico `AA:BB:CC:DD:EE:FF`.
  static String normalizeMacAddress(String mac) {
    final bytes = parseMacAddress(mac);
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
  }

  /// Constrói o Magic Packet padrão IEEE (102 bytes = 6x 0xFF + 16x MAC).
  static Uint8List buildMagicPacket(String macAddress) {
    final macBytes = parseMacAddress(macAddress);

    // 6 bytes com 0xFF seguidos de 16 repetições do MAC (6 + 16 * 6 = 102 bytes)
    final packet = Uint8List(102);

    for (int i = 0; i < 6; i++) {
      packet[i] = 0xFF;
    }

    for (int i = 0; i < 16; i++) {
      final offset = 6 + (i * 6);
      for (int j = 0; j < 6; j++) {
        packet[offset + j] = macBytes[j];
      }
    }

    return packet;
  }

  /// Identifica IPs da faixa CGNAT/Tailscale (100.64.0.0/10), que não transportam broadcast LAN.
  static bool isTailscaleOrCgnatIp(String? ip) {
    if (ip == null || ip.trim().isEmpty) return false;
    final parts = ip.trim().split('.');
    if (parts.length != 4) return false;
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((o) => o == null || o < 0 || o > 255)) return false;
    return octets[0] == 100 && octets[1]! >= 64 && octets[1]! <= 127;
  }

  /// Verifica se dois endereços IPv4 estão no mesmo segmento /24 (diagnóstico de mudança de Wi-Fi).
  static bool isSameLanSubnet(String? ipA, String? ipB) {
    if (ipA == null || ipB == null) return true;
    final partsA = ipA.trim().split('.');
    final partsB = ipB.trim().split('.');
    if (partsA.length != 4 || partsB.length != 4) return true;
    if (partsA.any((p) => int.tryParse(p) == null) ||
        partsB.any((p) => int.tryParse(p) == null)) {
      return true;
    }
    return partsA[0] == partsB[0] &&
        partsA[1] == partsB[1] &&
        partsA[2] == partsB[2];
  }

  /// Passos práticos de diagnóstico quando o despertar falha ou fica sem confirmação.
  /// Nunca promete despertar por Wi-Fi, notebook fora da tomada, hibernação ou PC desligado.
  static List<String> defaultTroubleshootingSteps({
    bool tailscaleDetected = false,
    bool wifiChanged = false,
    bool wifiInterface = false,
  }) {
    final steps = <String>[];
    if (tailscaleDetected) {
      steps.add(
        tr(
          'Tailscale não transporta broadcast do segmento LAN. Conecte o celular na mesma rede local conhecida do PC.',
        ),
      );
    }
    if (wifiChanged) {
      steps.add(
        tr(
          'O celular parece estar em outra rede Wi-Fi/sub-rede diferente do PC salvo. Volte ao Wi-Fi da LAN do PC e tente novamente.',
        ),
      );
    }
    if (wifiInterface) {
      steps.add(
        tr(
          'O MAC salvo é de uma interface Wi-Fi. Prefira cabo Ethernet: despertar por Wi-Fi depende do hardware e nem sempre funciona.',
        ),
      );
    } else {
      steps.add(
        tr(
          'Confira se o PC está conectado via cabo Ethernet e na mesma rede local conhecida.',
        ),
      );
    }
    steps.add(
      tr(
        'Confira na BIOS/UEFI se Wake-on-LAN / PME está habilitado (e se ErP não corta energia da placa de rede).',
      ),
    );
    steps.add(
      tr(
        'Confira a placa de rede e o driver no Windows (Gerenciamento de Energia > permitir Magic Packet).',
      ),
    );
    steps.add(
      tr(
        'Confira o estado de energia suportado: teste primeiro em repouso (S3) na tomada. Despertar por Wi-Fi, notebook fora da tomada, hibernação ou PC desligado depende do hardware e configuração.',
      ),
    );
    return steps;
  }

  /// Avalia pré-condições e produz diagnóstico claro para o PC-alvo antes ou depois do envio.
  static WakeDiagnosticResult diagnoseTarget({
    required String targetName,
    String? macAddress,
    String? targetIp,
    String? broadcastIp,
    int port = defaultPort,
    String? interfaceType,
    String? currentClientIp,
    NetworkWakeInfo? wakeInfo,
  }) {
    final effectiveMac = (macAddress ?? wakeInfo?.macAddress ?? '').trim();
    if (effectiveMac.isEmpty) {
      return WakeDiagnosticResult(
        readiness: 'error',
        title: tr('Wake-on-LAN não configurado'),
        message: tr(
          'Nenhum endereço MAC salvo para "{targetName}". Valide a interface e confirme o MAC antes de tentar acordar este PC.',
          {'targetName': targetName},
        ),
        steps: defaultTroubleshootingSteps(),
      );
    }

    if (!isValidMacAddress(effectiveMac)) {
      return WakeDiagnosticResult(
        readiness: 'error',
        title: tr('MAC inválido'),
        message: tr(
          'O endereço MAC "{mac}" de "{targetName}" é inválido. Use 6 octetos hexadecimais (ex.: 02:1A:2B:3C:4D:5E).',
          {'mac': effectiveMac, 'targetName': targetName},
        ),
        steps: defaultTroubleshootingSteps(),
      );
    }

    if (port < 1 || port > 65535) {
      return WakeDiagnosticResult(
        readiness: 'error',
        title: tr('Porta WoL inválida'),
        message: tr(
          'A porta UDP {port} é inválida. Use uma porta entre 1 e 65535 (padrão: 9).',
          {'port': port},
        ),
        steps: defaultTroubleshootingSteps(),
      );
    }

    final effectiveTargetIp = (targetIp ?? wakeInfo?.localIp ?? '').trim();
    final effectiveInterfaceType =
        (interfaceType ?? wakeInfo?.interfaceType ?? '').toLowerCase();

    final isTailscale =
        (wakeInfo?.isTailscaleOrVpn == true) ||
        isTailscaleOrCgnatIp(effectiveTargetIp) ||
        isTailscaleOrCgnatIp(broadcastIp) ||
        isTailscaleOrCgnatIp(currentClientIp);

    if (isTailscale) {
      return WakeDiagnosticResult(
        readiness: 'warning',
        title: tr('Rede Tailscale / VPN detectada'),
        message: tr(
          'Tailscale não transporta broadcast Wake-on-LAN do segmento local. O pacote pode não alcançar "{targetName}" fora da LAN conhecida.',
          {'targetName': targetName},
        ),
        steps: defaultTroubleshootingSteps(tailscaleDetected: true),
        isTailscaleWarning: true,
      );
    }

    final wifiChanged =
        currentClientIp != null &&
        currentClientIp.isNotEmpty &&
        effectiveTargetIp.isNotEmpty &&
        !isSameLanSubnet(currentClientIp, effectiveTargetIp);

    if (wifiChanged) {
      return WakeDiagnosticResult(
        readiness: 'warning',
        title: tr('Possível mudança de Wi-Fi'),
        message: tr(
          'O IP atual do celular ({currentClientIp}) está em uma sub-rede diferente da LAN salva de "{targetName}" ({effectiveTargetIp}).',
          {
            'currentClientIp': currentClientIp,
            'targetName': targetName,
            'effectiveTargetIp': effectiveTargetIp,
          },
        ),
        steps: defaultTroubleshootingSteps(wifiChanged: true),
        isWifiChangeWarning: true,
      );
    }

    final isWifiInterface =
        effectiveInterfaceType == 'wifi' ||
        (wakeInfo != null &&
            !wakeInfo.isEthernet &&
            wakeInfo.interfaceType == 'wifi');

    if (isWifiInterface) {
      return WakeDiagnosticResult(
        readiness: 'warning',
        title: tr('Interface Wi-Fi detectada'),
        message: tr(
          'O MAC de "{targetName}" pertence a uma interface Wi-Fi. Wake-on-LAN sem fio depende do hardware/driver; Ethernet é mais confiável.',
          {'targetName': targetName},
        ),
        steps: defaultTroubleshootingSteps(wifiInterface: true),
        isWifiInterfaceWarning: true,
      );
    }

    return WakeDiagnosticResult(
      readiness: 'ready',
      title: tr('Pronto na LAN conhecida'),
      message: tr('MAC {mac} validado para "{targetName}" na rede local.', {
        'mac': normalizeMacAddress(effectiveMac),
        'targetName': targetName,
      }),
      steps: defaultTroubleshootingSteps(),
    );
  }

  /// Tenta identificar o IPv4 local atual do dispositivo (sem escanear a rede).
  static Future<String?> detectLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !isTailscaleOrCgnatIp(addr.address)) {
            return addr.address;
          }
        }
      }
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) return addr.address;
        }
      }
    } catch (_) {
      // Silencioso em ambientes restritos/testes
    }
    return null;
  }

  /// Dispara o pacote Wake-on-LAN via UDP (ou via [sender] injetado em testes).
  static Future<bool> sendWakeOnLan({
    required String macAddress,
    String broadcastIp = '255.255.255.255',
    int port = defaultPort,
    WakePacketSender? sender,
  }) async {
    if (port < 1 || port > 65535) {
      throw RangeError.range(port, 1, 65535, 'port');
    }

    final packet = buildMagicPacket(macAddress);

    if (sender != null) {
      final sentBytes = await sender(packet, broadcastIp, port);
      return sentBytes == packet.length;
    }

    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final targetAddress = InternetAddress(broadcastIp);
      final sentBytes = socket.send(packet, targetAddress, port);
      return sentBytes == packet.length;
    } catch (_) {
      return false;
    } finally {
      socket?.close();
    }
  }

  /// Envia o Magic Packet e executa verificação limitada da conexão pareada,
  /// diferenciando: pedido enviado, PC voltou a responder e sem confirmação.
  static Future<WakeVerificationResult> wakeAndVerify({
    required String targetName,
    required String macAddress,
    String broadcastIp = '255.255.255.255',
    int port = defaultPort,
    String? targetIp,
    String? interfaceType,
    String? currentClientIp,
    WakePacketSender? sender,
    WakeConnectionProbe? probeConnection,
    int maxAttempts = defaultMaxAttempts,
    Duration pollInterval = defaultPollInterval,
    bool Function()? isCancelled,
    void Function(
      WakeVerificationStatus status,
      int attempt,
      int maxAttempts,
      String message,
    )?
    onStatusChanged,
  }) async {
    final diagnostic = diagnoseTarget(
      targetName: targetName,
      macAddress: macAddress,
      targetIp: targetIp,
      broadcastIp: broadcastIp,
      port: port,
      interfaceType: interfaceType,
      currentClientIp: currentClientIp,
    );

    if (diagnostic.isBlockingError) {
      onStatusChanged?.call(
        WakeVerificationStatus.error,
        0,
        maxAttempts,
        diagnostic.message,
      );
      return WakeVerificationResult(
        status: WakeVerificationStatus.error,
        targetName: targetName,
        macAddress: macAddress,
        broadcastIp: broadcastIp,
        port: port,
        attemptsUsed: 0,
        maxAttempts: maxAttempts,
        summary: diagnostic.message,
        troubleshootingSteps: diagnostic.steps,
      );
    }

    final normalizedMac = normalizeMacAddress(macAddress);
    onStatusChanged?.call(
      WakeVerificationStatus.sending,
      0,
      maxAttempts,
      tr('Enviando pedido Wake-on-LAN para {targetName} ({mac})...', {
        'targetName': targetName,
        'mac': normalizedMac,
      }),
    );

    bool sent;
    try {
      sent = await sendWakeOnLan(
        macAddress: normalizedMac,
        broadcastIp: broadcastIp,
        port: port,
        sender: sender,
      );
    } catch (e) {
      final msg = tr(
        'Falha ao enviar Magic Packet para {targetName}: {error}',
        {'targetName': targetName, 'error': e},
      );
      onStatusChanged?.call(WakeVerificationStatus.error, 0, maxAttempts, msg);
      return WakeVerificationResult(
        status: WakeVerificationStatus.error,
        targetName: targetName,
        macAddress: normalizedMac,
        broadcastIp: broadcastIp,
        port: port,
        attemptsUsed: 0,
        maxAttempts: maxAttempts,
        summary: msg,
        troubleshootingSteps: diagnostic.steps,
      );
    }

    if (!sent) {
      final msg = tr(
        'Não foi possível enviar o pacote Wake-on-LAN pela rede atual.',
      );
      onStatusChanged?.call(WakeVerificationStatus.error, 0, maxAttempts, msg);
      return WakeVerificationResult(
        status: WakeVerificationStatus.error,
        targetName: targetName,
        macAddress: normalizedMac,
        broadcastIp: broadcastIp,
        port: port,
        attemptsUsed: 0,
        maxAttempts: maxAttempts,
        summary: msg,
        troubleshootingSteps: diagnostic.steps,
      );
    }

    if (isCancelled?.call() == true) {
      return WakeVerificationResult(
        status: WakeVerificationStatus.idle,
        targetName: targetName,
        macAddress: normalizedMac,
        broadcastIp: broadcastIp,
        port: port,
        attemptsUsed: 0,
        maxAttempts: maxAttempts,
        summary: tr('Verificação cancelada.'),
        cancelled: true,
      );
    }

    final sentNotice = tr(
      'Pedido enviado para {targetName} ({mac}). Aguardando o PC voltar a responder...',
      {'targetName': targetName, 'mac': normalizedMac},
    );
    onStatusChanged?.call(
      WakeVerificationStatus.sentWaiting,
      0,
      maxAttempts,
      sentNotice,
    );

    // Se não há cliente/probe pareado para verificar, nunca declarar sucesso falso:
    // informar explicitamente "sem confirmação".
    if (probeConnection == null || maxAttempts <= 0) {
      final noProbeMsg = tr(
        'Pedido enviado para {targetName}, mas sem confirmação automática da conexão pareada.',
        {'targetName': targetName},
      );
      onStatusChanged?.call(
        WakeVerificationStatus.unconfirmed,
        0,
        maxAttempts,
        noProbeMsg,
      );
      return WakeVerificationResult(
        status: WakeVerificationStatus.unconfirmed,
        targetName: targetName,
        macAddress: normalizedMac,
        broadcastIp: broadcastIp,
        port: port,
        attemptsUsed: 0,
        maxAttempts: maxAttempts,
        summary: noProbeMsg,
        troubleshootingSteps: diagnostic.steps,
      );
    }

    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      if (isCancelled?.call() == true) {
        return WakeVerificationResult(
          status: WakeVerificationStatus.idle,
          targetName: targetName,
          macAddress: normalizedMac,
          broadcastIp: broadcastIp,
          port: port,
          attemptsUsed: attempt - 1,
          maxAttempts: maxAttempts,
          summary: tr('Verificação cancelada ao trocar de alvo.'),
          cancelled: true,
        );
      }

      if (pollInterval > Duration.zero) {
        await Future<void>.delayed(pollInterval);
      }

      if (isCancelled?.call() == true) {
        return WakeVerificationResult(
          status: WakeVerificationStatus.idle,
          targetName: targetName,
          macAddress: normalizedMac,
          broadcastIp: broadcastIp,
          port: port,
          attemptsUsed: attempt - 1,
          maxAttempts: maxAttempts,
          summary: tr('Verificação cancelada ao trocar de alvo.'),
          cancelled: true,
        );
      }

      onStatusChanged?.call(
        WakeVerificationStatus.sentWaiting,
        attempt,
        maxAttempts,
        tr(
          'Pedido enviado — verificando resposta de {targetName} ({attempt}/{maxAttempts})...',
          {
            'targetName': targetName,
            'attempt': attempt,
            'maxAttempts': maxAttempts,
          },
        ),
      );

      bool responded = false;
      try {
        responded = await probeConnection();
      } catch (_) {
        responded = false;
      }

      if (isCancelled?.call() == true) {
        return WakeVerificationResult(
          status: WakeVerificationStatus.idle,
          targetName: targetName,
          macAddress: normalizedMac,
          broadcastIp: broadcastIp,
          port: port,
          attemptsUsed: attempt,
          maxAttempts: maxAttempts,
          summary: tr('Verificação cancelada ao trocar de alvo.'),
          cancelled: true,
        );
      }

      if (responded) {
        final okMsg = tr(
          '{targetName} voltou a responder na conexão pareada.',
          {'targetName': targetName},
        );
        onStatusChanged?.call(
          WakeVerificationStatus.confirmed,
          attempt,
          maxAttempts,
          okMsg,
        );
        return WakeVerificationResult(
          status: WakeVerificationStatus.confirmed,
          targetName: targetName,
          macAddress: normalizedMac,
          broadcastIp: broadcastIp,
          port: port,
          attemptsUsed: attempt,
          maxAttempts: maxAttempts,
          summary: okMsg,
        );
      }
    }

    final timeoutMsg = tr(
      'Pedido enviado para {targetName}, mas sem confirmação após {maxAttempts} verificações. Enviar o pacote não garante que o PC acordou.',
      {'targetName': targetName, 'maxAttempts': maxAttempts},
    );
    onStatusChanged?.call(
      WakeVerificationStatus.unconfirmed,
      maxAttempts,
      maxAttempts,
      timeoutMsg,
    );
    return WakeVerificationResult(
      status: WakeVerificationStatus.unconfirmed,
      targetName: targetName,
      macAddress: normalizedMac,
      broadcastIp: broadcastIp,
      port: port,
      attemptsUsed: maxAttempts,
      maxAttempts: maxAttempts,
      summary: timeoutMsg,
      troubleshootingSteps: diagnostic.steps,
    );
  }
}
