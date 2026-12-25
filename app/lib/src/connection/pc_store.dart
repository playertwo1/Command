import 'dart:convert';

import 'package:command/core/command_client/models/power_models.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Active transport used to reach a paired Command PC.
enum ConnectionTransport { lan, tailscale, usb }

/// Resolves the active [ConnectionTransport] from [targetIp], [pc], or [baseUrl].
ConnectionTransport resolveConnectionTransport({
  SavedPc? pc,
  String? targetIp,
  String? baseUrl,
}) {
  var host = targetIp?.trim();
  if (host == null || host.isEmpty) {
    host = pc?.ip.trim();
  }
  if ((host == null || host.isEmpty) && baseUrl != null && baseUrl.isNotEmpty) {
    host = Uri.tryParse(baseUrl)?.host.trim();
  }
  if (host != null && host.isNotEmpty) {
    if (ReconnectionFallbackService.isLoopbackIp(host)) {
      return ConnectionTransport.usb;
    }
    if (ReconnectionFallbackService.isTailscaleIp(host)) {
      return ConnectionTransport.tailscale;
    }
  }
  return ConnectionTransport.lan;
}

/// Um PC pareado com este celular (Perfil de PC - Command v0.2 Fase S7).
class SavedPc {
  final String id;
  final String name;
  final String ip;
  final String port;
  final String? lanIp;
  final String? tailscaleIp;
  final String controlPort;
  final String? apiKey;
  final String? controlDeviceId;
  final String? controlCertificatePin;
  final String? controlCredential;
  final DateTime? lastConnectedAt;
  final WakeOnLanConfig? wolConfig;

  const SavedPc({
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
    this.lanIp,
    this.tailscaleIp,
    this.controlPort = Constants.defaultControlPort,
    this.apiKey,
    this.controlDeviceId,
    this.controlCertificatePin,
    this.controlCredential,
    this.lastConnectedAt,
    this.wolConfig,
  });

  String get host => ip;
  bool get hasPinnedControl =>
      (controlCertificatePin?.isNotEmpty ?? false) &&
      (controlCredential?.isNotEmpty ?? false);
  bool get isUsbLoopback => ReconnectionFallbackService.isLoopbackIp(ip);
  ConnectionTransport get transport => resolveConnectionTransport(pc: this);
  String get effectiveControlPort =>
      isUsbLoopback ? Constants.defaultUsbControlPort : controlPort;
  String get controlBaseUrl => 'https://$ip:$effectiveControlPort';
  String get baseUrl => hasPinnedControl ? controlBaseUrl : 'http://$ip:$port';
  bool get hasWakeOnLan => wolConfig != null && wolConfig!.isConfigured;

  SavedPc copyWith({
    String? name,
    String? ip,
    String? port,
    String? lanIp,
    String? tailscaleIp,
    bool clearLanIp = false,
    bool clearTailscaleIp = false,
    String? controlPort,
    String? apiKey,
    String? controlDeviceId,
    String? controlCertificatePin,
    String? controlCredential,
    DateTime? lastConnectedAt,
    WakeOnLanConfig? wolConfig,
    bool clearWolConfig = false,
  }) => SavedPc(
    id: id,
    name: name ?? this.name,
    ip: ip ?? this.ip,
    port: port ?? this.port,
    lanIp: clearLanIp ? null : (lanIp ?? this.lanIp),
    tailscaleIp: clearTailscaleIp ? null : (tailscaleIp ?? this.tailscaleIp),
    controlPort: controlPort ?? this.controlPort,
    apiKey: apiKey ?? this.apiKey,
    controlDeviceId: controlDeviceId ?? this.controlDeviceId,
    controlCertificatePin: controlCertificatePin ?? this.controlCertificatePin,
    controlCredential: controlCredential ?? this.controlCredential,
    lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
    wolConfig: clearWolConfig ? null : (wolConfig ?? this.wolConfig),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'ip': ip,
    'port': port,
    if (lanIp != null && lanIp!.isNotEmpty) 'lanIp': lanIp,
    if (tailscaleIp != null && tailscaleIp!.isNotEmpty)
      'tailscaleIp': tailscaleIp,
    'controlPort': controlPort,
    'apiKey': apiKey,
    if (controlDeviceId != null) 'controlDeviceId': controlDeviceId,
    if (controlCertificatePin != null)
      'controlCertificatePin': controlCertificatePin,
    if (lastConnectedAt != null)
      'lastConnectedAt': lastConnectedAt!.toIso8601String(),
    if (wolConfig != null) 'wolConfig': wolConfig!.toJson(),
  };

  factory SavedPc.fromJson(Map<String, dynamic> j) {
    final ip = '${j['ip']}'.trim();
    final rawLanIp = (j['lanIp'] as String?)?.trim();
    final rawTailscaleIp = (j['tailscaleIp'] as String?)?.trim();
    String? lanIp =
        (rawLanIp != null &&
            rawLanIp.isNotEmpty &&
            !ReconnectionFallbackService.isLoopbackIp(rawLanIp))
        ? rawLanIp
        : null;
    String? tailscaleIp =
        (rawTailscaleIp != null &&
            rawTailscaleIp.isNotEmpty &&
            !ReconnectionFallbackService.isLoopbackIp(rawTailscaleIp))
        ? rawTailscaleIp
        : null;

    if (ip.isNotEmpty && !ReconnectionFallbackService.isLoopbackIp(ip)) {
      if (ReconnectionFallbackService.isTailscaleIp(ip)) {
        tailscaleIp ??= ip;
      } else {
        lanIp ??= ip;
      }
    }

    return SavedPc(
      id: '${j['id']}',
      name: '${j['name'] ?? 'PC'}',
      ip: ip,
      port: '${j['port'] ?? Constants.defaultPort}',
      lanIp: lanIp,
      tailscaleIp: tailscaleIp,
      controlPort: '${j['controlPort'] ?? Constants.defaultControlPort}',
      apiKey: j['apiKey'] as String?,
      controlDeviceId: j['controlDeviceId'] as String?,
      controlCertificatePin: j['controlCertificatePin'] as String?,
      lastConnectedAt: j['lastConnectedAt'] != null
          ? DateTime.tryParse('${j['lastConnectedAt']}')
          : null,
      wolConfig: j['wolConfig'] is Map
          ? WakeOnLanConfig.fromJson(
              Map<String, dynamic>.from(j['wolConfig'] as Map),
            )
          : null,
    );
  }
}

/// Alias oficial de Perfil de PC (Command v0.2 - S7).
typedef PcProfile = SavedPc;

/// PCs pareados e qual está em uso. O PC atual também fica nas chaves antigas
/// (IP, porta, chave), que o resto do app lê; o cache do deck é separado por PC.
class PcStore {
  static const _listKey = 'pcs';
  static const _currentKey = 'pc_current';
  static const _secureStorage = FlutterSecureStorage();
  static String _controlCredentialKey(String pcId) =>
      'command_control_credential_$pcId';

  /// Id do PC em uso, carregado na abertura do app ([load]).
  static String? currentId;

  static Future<List<SavedPc>> load() async {
    final prefs = await SharedPreferences.getInstance();
    var list = _decode(prefs.getString(_listKey));
    if (list.isEmpty) {
      // Versões antigas guardavam um PC só, direto nas chaves de conexão.
      final ip = prefs.getString(Constants.ipAddrKey);
      if (ip != null && ip.isNotEmpty) {
        final cleanIp = ip.contains(':')
            ? ip.substring(0, ip.indexOf(':'))
            : ip;
        final isTs = ReconnectionFallbackService.isTailscaleIp(cleanIp);
        final pc = SavedPc(
          id: _newId(),
          name: 'PC',
          ip: cleanIp,
          port: prefs.getString(Constants.portKey) ?? Constants.defaultPort,
          lanIp: isTs ? null : cleanIp,
          tailscaleIp: isTs ? cleanIp : null,
          apiKey: prefs.getString(Constants.apiKeyKey),
          lastConnectedAt: DateTime.now(),
        );
        list = [pc];
        await prefs.setString(_listKey, _encode(list));
        await prefs.setString(_currentKey, pc.id);
        // O deck guardado passa a ser o deste PC.
        for (final key in ['deck_cache', 'deck_last_profile']) {
          final v = prefs.getString(key);
          if (v != null) await prefs.setString(scoped(key, pc.id), v);
        }
      }
    }
    currentId =
        prefs.getString(_currentKey) ??
        (list.isNotEmpty ? list.first.id : null);
    return [
      for (final pc in list)
        pc.copyWith(controlCredential: await _readCredentialSafe(pc.id)),
    ];
  }

  static Future<String?> _readCredentialSafe(String pcId) async {
    try {
      return await _secureStorage.read(key: _controlCredentialKey(pcId));
    } catch (_) {
      // Keystore pode falhar após atualização ou restore de backup; não deve travar o startup.
      return null;
    }
  }

  static Future<SavedPc?> current() async {
    final list = await load();
    for (final pc in list) {
      if (pc.id == currentId) return pc;
    }
    return list.isEmpty ? null : list.first;
  }

  /// Guarda um PC (o mesmo IP e porta atualiza o existente) e o deixa em uso.
  static Future<SavedPc> upsert({
    required String ip,
    required String port,
    String? lanIp,
    String? tailscaleIp,
    String? controlPort,
    String? apiKey,
    String? name,
  }) async {
    final normalizedIp = ip.trim();
    final isTailscale = ReconnectionFallbackService.isTailscaleIp(normalizedIp);
    final explicitLan = _normalizeOptionalIp(lanIp);
    final explicitTailscale = _normalizeOptionalIp(tailscaleIp);
    final resolvedLanIp =
        (explicitLan != null &&
            !ReconnectionFallbackService.isTailscaleIp(explicitLan))
        ? explicitLan
        : (isTailscale ? null : normalizedIp);
    final resolvedTailscaleIp =
        (explicitTailscale != null &&
            ReconnectionFallbackService.isTailscaleIp(explicitTailscale))
        ? explicitTailscale
        : (isTailscale ? normalizedIp : null);

    final list = await load();
    final index = list.indexWhere(
      (p) =>
          (p.ip == normalizedIp ||
              p.lanIp == normalizedIp ||
              p.tailscaleIp == normalizedIp) &&
          p.port == port,
    );
    final SavedPc pc;
    if (index >= 0) {
      pc = SavedPc(
        id: list[index].id,
        name: name ?? list[index].name,
        ip: normalizedIp,
        port: port,
        lanIp: resolvedLanIp ?? list[index].lanIp,
        tailscaleIp: resolvedTailscaleIp ?? list[index].tailscaleIp,
        controlPort: controlPort ?? list[index].controlPort,
        apiKey: apiKey ?? list[index].apiKey,
        controlDeviceId: list[index].controlDeviceId,
        controlCertificatePin: list[index].controlCertificatePin,
        controlCredential: list[index].controlCredential,
        lastConnectedAt: DateTime.now(),
        wolConfig: list[index].wolConfig,
      );
      list[index] = pc;
    } else {
      pc = SavedPc(
        id: _newId(),
        name: name ?? normalizedIp,
        ip: normalizedIp,
        port: port,
        lanIp: resolvedLanIp,
        tailscaleIp: resolvedTailscaleIp,
        controlPort: controlPort ?? Constants.defaultControlPort,
        apiKey: apiKey,
        lastConnectedAt: DateTime.now(),
      );
      list.add(pc);
    }
    await _save(list);
    await select(pc);
    return pc;
  }

  static Future<void> rename(String id, String name) async {
    final list = await load();
    await _save([
      for (final p in list) p.id == id ? p.copyWith(name: name) : p,
    ]);
  }

  /// Salva ou limpa os parâmetros de Wake-on-LAN exclusivamente para o PC [pcId].
  /// Trocar entre notebook e desktop não altera o alvo ou MAC de outro dispositivo.
  static Future<bool> setWakeOnLanConfig(
    String pcId,
    WakeOnLanConfig? config,
  ) async {
    final list = await load();
    final index = list.indexWhere((pc) => pc.id == pcId);
    if (index < 0) return false;
    list[index] = config == null
        ? list[index].copyWith(clearWolConfig: true)
        : list[index].copyWith(wolConfig: config);
    await _save(list);
    return true;
  }

  static Future<void> remove(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final list = (await load()).where((p) => p.id != id).toList();
    final credentialKey = _controlCredentialKey(id);
    final credential = await _secureStorage.read(key: credentialKey);
    await _secureStorage.delete(key: credentialKey);
    try {
      await _save(list);
    } catch (_) {
      if (credential != null) {
        await _secureStorage.write(key: credentialKey, value: credential);
      }
      rethrow;
    }
    await prefs.remove(scoped('deck_cache', id));
    await prefs.remove(scoped('deck_last_profile', id));
    await prefs.remove(scoped('android_shortcut_routine_id', id));
    await prefs.remove(scoped('android_shortcut_routine_name', id));
    await prefs.remove(
      scoped('android_shortcut_routine_requires_confirmation', id),
    );
    if (currentId == id) {
      if (list.isNotEmpty) {
        await select(list.first);
      } else {
        currentId = null;
        await prefs.remove(_currentKey);
        await prefs.remove(Constants.ipAddrKey);
        await prefs.remove(Constants.apiKeyKey);
        await NotificationMirroringService.syncActivePcTarget(null);
      }
    }
  }

  /// Stores the control credential only in Android/system secure storage.
  static Future<bool> setControlCredential({
    required String pcId,
    required String deviceId,
    required String certificatePin,
    required String credential,
    String? controlPort,
  }) async {
    final list = await load();
    final index = list.indexWhere((pc) => pc.id == pcId);
    if (index < 0) return false;

    final key = _controlCredentialKey(pcId);
    final previous = await _secureStorage.read(key: key);
    await _secureStorage.write(key: key, value: credential);
    list[index] = list[index].copyWith(
      controlPort: controlPort ?? list[index].controlPort,
      controlDeviceId: deviceId,
      controlCertificatePin: certificatePin,
      controlCredential: credential,
    );
    try {
      await _save(list);
    } catch (_) {
      if (previous == null) {
        await _secureStorage.delete(key: key);
      } else {
        await _secureStorage.write(key: key, value: previous);
      }
      rethrow;
    }
    if (currentId == pcId) {
      await NotificationMirroringService.syncActivePcTarget(list[index]);
    }
    return true;
  }

  /// Atualiza o endereço IP ativo de um PC pareado (LAN ou Tailscale) preservando o
  /// slot complementar ([lanIp] / [tailscaleIp]).
  /// Exige validação estrita de identidade: o [certPin] deve coincidir com
  /// [controlCertificatePin] do perfil salvo; se o perfil não tiver pin (pareamento antigo)
  /// ou o pin divergir, a alteração é sumariamente rejeitada para impedir sequestro de perfil.
  static Future<bool> updateIpIfIdentityMatches({
    required String pcId,
    required String newIp,
    required String? certPin,
  }) async {
    final cleanIp = newIp.trim();
    if (cleanIp.isEmpty || certPin == null || certPin.isEmpty) return false;

    final list = await load();
    final index = list.indexWhere((pc) => pc.id == pcId);
    if (index < 0) return false;

    final targetPc = list[index];

    // Validação estrita: exige correspondência criptográfica da identidade
    if (targetPc.controlCertificatePin == null ||
        targetPc.controlCertificatePin!.toLowerCase() !=
            certPin.toLowerCase()) {
      return false;
    }

    final isLoopback = ReconnectionFallbackService.isLoopbackIp(cleanIp);
    final isTailscale = ReconnectionFallbackService.isTailscaleIp(cleanIp);
    String? nextLanIp;
    String? nextTailscaleIp;
    if (isLoopback) {
      // Ponte USB em loopback nunca sobrescreve lanIp nem tailscaleIp.
      // Preserva também o IP sem fio anterior se o slot correspondente ainda estiver vazio.
      final existingLan =
          (targetPc.lanIp != null &&
              !ReconnectionFallbackService.isLoopbackIp(targetPc.lanIp!))
          ? targetPc.lanIp
          : (!ReconnectionFallbackService.isTailscaleIp(targetPc.ip) &&
                !ReconnectionFallbackService.isLoopbackIp(targetPc.ip))
          ? targetPc.ip
          : null;
      final existingTs =
          (targetPc.tailscaleIp != null &&
              ReconnectionFallbackService.isTailscaleIp(targetPc.tailscaleIp!))
          ? targetPc.tailscaleIp
          : ReconnectionFallbackService.isTailscaleIp(targetPc.ip)
          ? targetPc.ip
          : null;
      nextLanIp = existingLan;
      nextTailscaleIp = existingTs;
    } else {
      nextLanIp = isTailscale ? targetPc.lanIp : cleanIp;
      nextTailscaleIp = isTailscale ? cleanIp : targetPc.tailscaleIp;
    }

    if (targetPc.ip == cleanIp &&
        targetPc.lanIp == nextLanIp &&
        targetPc.tailscaleIp == nextTailscaleIp) {
      return true; // já está atualizado
    }

    list[index] = targetPc.copyWith(
      ip: cleanIp,
      lanIp: nextLanIp,
      tailscaleIp: nextTailscaleIp,
    );
    await _save(list);

    final prefs = await SharedPreferences.getInstance();
    if (currentId == pcId) {
      await prefs.setString(Constants.ipAddrKey, cleanIp);
      await NotificationMirroringService.syncActivePcTarget(list[index]);
    }

    return true;
  }

  /// Atualiza os endereços conhecidos ([lanIp] e/ou [tailscaleIp]) de um PC pareado
  /// sem alterar o endereço ativo [SavedPc.ip] nem limpar o slot complementar.
  /// Exige validação estrita de identidade via [certPin].
  static Future<bool> refreshAddressesIfIdentityMatches({
    required String pcId,
    required String? certPin,
    String? lanIp,
    String? tailscaleIp,
  }) async {
    final cleanLan = _normalizeOptionalIp(lanIp);
    final cleanTailscale = _normalizeOptionalIp(tailscaleIp);
    final validLan =
        cleanLan != null &&
            !ReconnectionFallbackService.isTailscaleIp(cleanLan) &&
            !ReconnectionFallbackService.isLoopbackIp(cleanLan)
        ? cleanLan
        : null;
    final validTailscale =
        cleanTailscale != null &&
            ReconnectionFallbackService.isTailscaleIp(cleanTailscale)
        ? cleanTailscale
        : null;
    if (validLan == null && validTailscale == null) return false;
    if (certPin == null || certPin.isEmpty) return false;

    final list = await load();
    final index = list.indexWhere((pc) => pc.id == pcId);
    if (index < 0) return false;

    final targetPc = list[index];
    if (targetPc.controlCertificatePin == null ||
        targetPc.controlCertificatePin!.toLowerCase() !=
            certPin.toLowerCase()) {
      return false;
    }

    final nextLanIp = validLan ?? targetPc.lanIp;
    final nextTailscaleIp = validTailscale ?? targetPc.tailscaleIp;
    if (nextLanIp == targetPc.lanIp &&
        nextTailscaleIp == targetPc.tailscaleIp) {
      return true;
    }

    list[index] = targetPc.copyWith(
      lanIp: nextLanIp,
      tailscaleIp: nextTailscaleIp,
    );
    await _save(list);
    return true;
  }

  /// Atualiza ou limpa os endereços [lanIp] e [tailscaleIp] de um PC pareado,
  /// promovendo o endereço remanescente para [SavedPc.ip] se a rota ativa for removida.
  /// Exige validação estrita de identidade via [certPin] e pelo menos um endereço válido.
  static Future<bool> updateAddressesIfIdentityMatches({
    required String pcId,
    required String? certPin,
    String? lanIp,
    String? tailscaleIp,
    bool clearLanIp = false,
    bool clearTailscaleIp = false,
  }) async {
    if (certPin == null || certPin.isEmpty) return false;

    final list = await load();
    final index = list.indexWhere((pc) => pc.id == pcId);
    if (index < 0) return false;

    final targetPc = list[index];
    if (targetPc.controlCertificatePin == null ||
        targetPc.controlCertificatePin!.toLowerCase() !=
            certPin.toLowerCase()) {
      return false;
    }

    String? nextLanIp;
    if (clearLanIp) {
      nextLanIp = null;
    } else if (lanIp != null) {
      final cleanLan = _normalizeOptionalIp(lanIp);
      if (cleanLan == null) {
        nextLanIp = null;
      } else if (ReconnectionFallbackService.isTailscaleIp(cleanLan)) {
        return false;
      } else {
        nextLanIp = cleanLan;
      }
    } else {
      nextLanIp = targetPc.lanIp;
    }

    String? nextTailscaleIp;
    if (clearTailscaleIp) {
      nextTailscaleIp = null;
    } else if (tailscaleIp != null) {
      final cleanTailscale = _normalizeOptionalIp(tailscaleIp);
      if (cleanTailscale == null) {
        nextTailscaleIp = null;
      } else if (!ReconnectionFallbackService.isTailscaleIp(cleanTailscale)) {
        return false;
      } else {
        nextTailscaleIp = cleanTailscale;
      }
    } else {
      nextTailscaleIp = targetPc.tailscaleIp;
    }

    if (nextLanIp == null && nextTailscaleIp == null) {
      return false;
    }

    final activeWasTailscale = ReconnectionFallbackService.isTailscaleIp(
      targetPc.ip,
    );
    final nextIp = activeWasTailscale
        ? (nextTailscaleIp ?? nextLanIp!)
        : (nextLanIp ?? nextTailscaleIp!);

    if (targetPc.ip == nextIp &&
        targetPc.lanIp == nextLanIp &&
        targetPc.tailscaleIp == nextTailscaleIp) {
      return true;
    }

    list[index] = targetPc.copyWith(
      ip: nextIp,
      lanIp: nextLanIp,
      tailscaleIp: nextTailscaleIp,
      clearLanIp: nextLanIp == null,
      clearTailscaleIp: nextTailscaleIp == null,
    );
    await _save(list);

    if (currentId == pcId) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(Constants.ipAddrKey, nextIp);
      await NotificationMirroringService.syncActivePcTarget(list[index]);
    }

    return true;
  }

  static String? _normalizeOptionalIp(String? ip) {
    final clean = ip?.trim();
    if (clean == null || clean.isEmpty) return null;
    return clean;
  }

  /// Passa a usar este PC: grava nas chaves de conexão que o app lê ao abrir.
  static Future<void> select(SavedPc pc) async {
    final prefs = await SharedPreferences.getInstance();
    currentId = pc.id;
    await prefs.setString(_currentKey, pc.id);
    await prefs.setString(Constants.ipAddrKey, pc.ip);
    await prefs.setString(Constants.portKey, pc.port);
    await prefs.setString(Constants.controlPortKey, pc.controlPort);
    if (pc.apiKey != null) {
      await prefs.setString(Constants.apiKeyKey, pc.apiKey!);
    } else {
      await prefs.remove(Constants.apiKeyKey);
    }

    final rawList = _decode(prefs.getString(_listKey));
    final now = DateTime.now();
    final updated = [
      for (final p in rawList)
        p.id == pc.id ? p.copyWith(lastConnectedAt: now) : p,
    ];
    await _save(updated);

    final latestPc = updated.where((p) => p.id == pc.id).firstOrNull ?? pc;
    final credential = pc.controlCredential ?? await _readCredentialSafe(pc.id);
    await NotificationMirroringService.syncActivePcTarget(
      latestPc.copyWith(controlCredential: credential),
    );
  }

  /// Chave de preferência separada por PC (cache do deck, último perfil).
  static String scoped(String key, [String? pcId]) {
    final id = pcId ?? currentId;
    return id == null ? key : '${key}_$id';
  }

  static Future<void> _save(List<SavedPc> list) async =>
      (await SharedPreferences.getInstance()).setString(
        _listKey,
        _encode(list),
      );

  static String _encode(List<SavedPc> list) =>
      jsonEncode(list.map((p) => p.toJson()).toList());

  static List<SavedPc> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => SavedPc.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static int _seq = 0;

  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++).toRadixString(36)}';
}
