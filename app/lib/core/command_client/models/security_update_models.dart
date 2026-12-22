/// Modelos de dados para Segurança, Controle de Acesso RBAC, Backup Criptografado e Atualizações (Ondas P0, P1 e P2).
library;

import 'json_parse_helpers.dart';
import 'starter_template_models.dart';

class DevicePermissionModel {
  final String deviceId;
  final String role;
  final String updatedAtUtc;

  const DevicePermissionModel({
    required this.deviceId,
    required this.role,
    required this.updatedAtUtc,
  });

  factory DevicePermissionModel.fromJson(Map<String, dynamic> json) {
    return DevicePermissionModel(
      deviceId: (json['deviceId'] ?? json['DeviceId'] ?? '').toString(),
      role: (json['role'] ?? json['Role'] ?? 'operator').toString(),
      updatedAtUtc: (json['updatedAtUtc'] ?? json['UpdatedAtUtc'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'deviceId': deviceId,
      'role': role,
      'updatedAtUtc': updatedAtUtc,
    };
  }

  DevicePermissionModel copyWith({
    String? deviceId,
    String? role,
    String? updatedAtUtc,
  }) {
    return DevicePermissionModel(
      deviceId: deviceId ?? this.deviceId,
      role: role ?? this.role,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }
}

class SecurityAuditEntryModel {
  final String id;
  final String deviceId;
  final String actionType;
  final bool allowed;
  final String? reason;
  final String timestampUtc;

  const SecurityAuditEntryModel({
    required this.id,
    required this.deviceId,
    required this.actionType,
    required this.allowed,
    this.reason,
    required this.timestampUtc,
  });

  factory SecurityAuditEntryModel.fromJson(Map<String, dynamic> json) {
    return SecurityAuditEntryModel(
      id: (json['id'] ?? json['Id'] ?? '').toString(),
      deviceId: (json['deviceId'] ?? json['DeviceId'] ?? '').toString(),
      actionType: (json['actionType'] ?? json['ActionType'] ?? '').toString(),
      allowed: json['allowed'] == true || json['Allowed'] == true,
      reason: json['reason']?.toString() ?? json['Reason']?.toString(),
      timestampUtc: (json['timestampUtc'] ?? json['TimestampUtc'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'deviceId': deviceId,
      'actionType': actionType,
      'allowed': allowed,
      if (reason != null) 'reason': reason,
      'timestampUtc': timestampUtc,
    };
  }
}

class EncryptedBackupEnvelopeModel {
  final int formatVersion;
  final String app;
  final String version;
  final String createdAtUtc;
  final String saltBase64;
  final String nonceBase64;
  final String tagBase64;
  final String ciphertextBase64;
  final String plaintextSha256;

  const EncryptedBackupEnvelopeModel({
    this.formatVersion = 1,
    this.app = 'Command',
    this.version = '1.0.0',
    required this.createdAtUtc,
    required this.saltBase64,
    required this.nonceBase64,
    required this.tagBase64,
    required this.ciphertextBase64,
    required this.plaintextSha256,
  });

  factory EncryptedBackupEnvelopeModel.fromJson(Map<String, dynamic> json) {
    return EncryptedBackupEnvelopeModel(
      formatVersion: parseJsonInt(
        json['formatVersion'] ?? json['FormatVersion'],
        fallback: 1,
      ),
      app: (json['app'] ?? json['App'] ?? 'Command').toString(),
      version: (json['version'] ?? json['Version'] ?? '1.0.0').toString(),
      createdAtUtc: (json['createdAtUtc'] ?? json['CreatedAtUtc'] ?? '').toString(),
      saltBase64: (json['saltBase64'] ?? json['SaltBase64'] ?? '').toString(),
      nonceBase64: (json['nonceBase64'] ?? json['NonceBase64'] ?? '').toString(),
      tagBase64: (json['tagBase64'] ?? json['TagBase64'] ?? '').toString(),
      ciphertextBase64: (json['ciphertextBase64'] ?? json['CiphertextBase64'] ?? '').toString(),
      plaintextSha256: (json['plaintextSha256'] ?? json['PlaintextSha256'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'formatVersion': formatVersion,
      'app': app,
      'version': version,
      'createdAtUtc': createdAtUtc,
      'saltBase64': saltBase64,
      'nonceBase64': nonceBase64,
      'tagBase64': tagBase64,
      'ciphertextBase64': ciphertextBase64,
      'plaintextSha256': plaintextSha256,
    };
  }
}

class EncryptedBackupRestoreResultModel {
  final bool success;
  final int restoredProfilesCount;
  final int restoredRoutinesCount;
  final int restoredPermissionsCount;
  final int strippedPrivilegedCount;
  final bool canStripPrivileged;
  final int privilegedCount;
  final int safeButtonCount;
  final List<String> privilegedButtons;
  final List<SkippedImportItem> skippedActions;
  final String? errorCode;
  final String? errorMessage;

  const EncryptedBackupRestoreResultModel({
    required this.success,
    this.restoredProfilesCount = 0,
    this.restoredRoutinesCount = 0,
    this.restoredPermissionsCount = 0,
    this.strippedPrivilegedCount = 0,
    this.canStripPrivileged = false,
    this.privilegedCount = 0,
    this.safeButtonCount = 0,
    this.privilegedButtons = const [],
    this.skippedActions = const [],
    this.errorCode,
    this.errorMessage,
  });

  factory EncryptedBackupRestoreResultModel.fromJson(Map<String, dynamic> json) {
    final rawPrivilegedButtons =
        (json['privilegedButtons'] ?? json['PrivilegedButtons']) as List? ??
            const [];
    final rawSkipped =
        (json['skippedActions'] ?? json['SkippedActions']) as List? ?? const [];
    return EncryptedBackupRestoreResultModel(
      success: json['success'] == true || json['Success'] == true,
      restoredProfilesCount: parseJsonInt(
        json['restoredProfilesCount'] ?? json['RestoredProfilesCount'],
      ),
      restoredRoutinesCount: parseJsonInt(
        json['restoredRoutinesCount'] ?? json['RestoredRoutinesCount'],
      ),
      restoredPermissionsCount: parseJsonInt(
        json['restoredPermissionsCount'] ?? json['RestoredPermissionsCount'],
      ),
      strippedPrivilegedCount: parseJsonInt(
        json['strippedPrivilegedCount'] ?? json['StrippedPrivilegedCount'],
      ),
      canStripPrivileged: json['canStripPrivileged'] == true ||
          json['CanStripPrivileged'] == true,
      privilegedCount: parseJsonInt(
        json['privilegedCount'] ?? json['PrivilegedCount'],
      ),
      safeButtonCount: parseJsonInt(
        json['safeButtonCount'] ?? json['SafeButtonCount'],
      ),
      privilegedButtons: rawPrivilegedButtons
          .where((e) => e != null)
          .map((e) => e.toString())
          .toList(),
      skippedActions: rawSkipped
          .whereType<Map>()
          .map((m) => SkippedImportItem.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      errorCode: json['errorCode']?.toString() ?? json['ErrorCode']?.toString(),
      errorMessage:
          json['errorMessage']?.toString() ?? json['ErrorMessage']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'restoredProfilesCount': restoredProfilesCount,
      'restoredRoutinesCount': restoredRoutinesCount,
      'restoredPermissionsCount': restoredPermissionsCount,
      'strippedPrivilegedCount': strippedPrivilegedCount,
      'canStripPrivileged': canStripPrivileged,
      'privilegedCount': privilegedCount,
      'safeButtonCount': safeButtonCount,
      if (privilegedButtons.isNotEmpty) 'privilegedButtons': privilegedButtons,
      if (skippedActions.isNotEmpty)
        'skippedActions': skippedActions.map((e) => e.toJson()).toList(),
      if (errorCode != null) 'errorCode': errorCode,
      if (errorMessage != null) 'errorMessage': errorMessage,
    };
  }
}

class UpdateStatusModel {
  final String currentVersion;
  final String channel;
  final bool updateAvailable;
  final String? latestVersion;
  final bool isVelopackReady;
  final String? binarySha256;
  final String checkedAtUtc;

  const UpdateStatusModel({
    required this.currentVersion,
    required this.channel,
    required this.updateAvailable,
    this.latestVersion,
    this.isVelopackReady = false,
    this.binarySha256,
    required this.checkedAtUtc,
  });

  factory UpdateStatusModel.fromJson(Map<String, dynamic> json) {
    return UpdateStatusModel(
      currentVersion: (json['currentVersion'] ?? json['CurrentVersion'] ?? '').toString(),
      channel: (json['channel'] ?? json['Channel'] ?? 'stable').toString(),
      updateAvailable: json['updateAvailable'] == true || json['UpdateAvailable'] == true,
      latestVersion: json['latestVersion']?.toString() ?? json['LatestVersion']?.toString(),
      isVelopackReady: json['isVelopackReady'] == true || json['IsVelopackReady'] == true,
      binarySha256: json['binarySha256']?.toString() ?? json['BinarySha256']?.toString(),
      checkedAtUtc: (json['checkedAtUtc'] ?? json['CheckedAtUtc'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'currentVersion': currentVersion,
      'channel': channel,
      'updateAvailable': updateAvailable,
      if (latestVersion != null) 'latestVersion': latestVersion,
      'isVelopackReady': isVelopackReady,
      if (binarySha256 != null) 'binarySha256': binarySha256,
      'checkedAtUtc': checkedAtUtc,
    };
  }
}

class SystemStabilityModel {
  final double workingSetMb;
  final int handleCount;
  final int threadCount;
  final double bridgeUptimeSeconds;
  final String healthStatus;
  final String timestampUtc;

  const SystemStabilityModel({
    required this.workingSetMb,
    required this.handleCount,
    required this.threadCount,
    required this.bridgeUptimeSeconds,
    required this.healthStatus,
    required this.timestampUtc,
  });

  factory SystemStabilityModel.fromJson(Map<String, dynamic> json) {
    return SystemStabilityModel(
      workingSetMb: parseJsonDouble(
        json['workingSetMb'] ?? json['WorkingSetMb'],
      ),
      handleCount: parseJsonInt(json['handleCount'] ?? json['HandleCount']),
      threadCount: parseJsonInt(json['threadCount'] ?? json['ThreadCount']),
      bridgeUptimeSeconds: parseJsonDouble(
        json['bridgeUptimeSeconds'] ?? json['BridgeUptimeSeconds'],
      ),
      healthStatus: (json['healthStatus'] ?? json['HealthStatus'] ?? 'Healthy').toString(),
      timestampUtc: (json['timestampUtc'] ?? json['TimestampUtc'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'workingSetMb': workingSetMb,
      'handleCount': handleCount,
      'threadCount': threadCount,
      'bridgeUptimeSeconds': bridgeUptimeSeconds,
      'healthStatus': healthStatus,
      'timestampUtc': timestampUtc,
    };
  }
}

class PairedDeviceModel {
  final String deviceId;
  final String? deviceName;
  final String? platform;
  final String role;
  final String createdAtUtc;
  final String? lastSeenAtUtc;
  final bool isSessionActive;
  final bool isConnected;

  const PairedDeviceModel({
    required this.deviceId,
    this.deviceName,
    this.platform,
    required this.role,
    required this.createdAtUtc,
    this.lastSeenAtUtc,
    this.isSessionActive = false,
    this.isConnected = false,
  });

  factory PairedDeviceModel.fromJson(Map<String, dynamic> json) {
    final rawName = json['deviceName'] ?? json['DeviceName'];
    final rawPlatform = json['platform'] ?? json['Platform'];
    final rawLastSeen = json['lastSeenAtUtc'] ?? json['LastSeenAtUtc'];
    return PairedDeviceModel(
      deviceId: (json['deviceId'] ?? json['DeviceId'] ?? '').toString(),
      deviceName: rawName != null && rawName.toString().trim().isNotEmpty
          ? rawName.toString().trim()
          : null,
      platform: rawPlatform != null && rawPlatform.toString().trim().isNotEmpty
          ? rawPlatform.toString().trim()
          : null,
      role: (json['role'] ?? json['Role'] ?? 'FullControl').toString(),
      createdAtUtc:
          (json['createdAtUtc'] ?? json['CreatedAtUtc'] ?? '').toString(),
      lastSeenAtUtc:
          rawLastSeen != null && rawLastSeen.toString().trim().isNotEmpty
              ? rawLastSeen.toString().trim()
              : null,
      isSessionActive:
          json['isSessionActive'] == true || json['IsSessionActive'] == true,
      isConnected:
          json['isConnected'] == true || json['IsConnected'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'deviceId': deviceId,
      if (deviceName != null) 'deviceName': deviceName,
      if (platform != null) 'platform': platform,
      'role': role,
      'createdAtUtc': createdAtUtc,
      if (lastSeenAtUtc != null) 'lastSeenAtUtc': lastSeenAtUtc,
      'isSessionActive': isSessionActive,
      'isConnected': isConnected,
    };
  }

  PairedDeviceModel copyWith({
    String? deviceId,
    String? deviceName,
    String? platform,
    String? role,
    String? createdAtUtc,
    String? lastSeenAtUtc,
    bool? isSessionActive,
    bool? isConnected,
  }) {
    return PairedDeviceModel(
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      platform: platform ?? this.platform,
      role: role ?? this.role,
      createdAtUtc: createdAtUtc ?? this.createdAtUtc,
      lastSeenAtUtc: lastSeenAtUtc ?? this.lastSeenAtUtc,
      isSessionActive: isSessionActive ?? this.isSessionActive,
      isConnected: isConnected ?? this.isConnected,
    );
  }

  String get displayName {
    if (deviceName != null && deviceName!.trim().isNotEmpty) {
      return deviceName!.trim();
    }
    final shortId = deviceId.length > 8 ? deviceId.substring(0, 8) : deviceId;
    final parsed = DateTime.tryParse(createdAtUtc)?.toLocal();
    if (parsed != null) {
      final yyyy = parsed.year.toString().padLeft(4, '0');
      final mm = parsed.month.toString().padLeft(2, '0');
      final dd = parsed.day.toString().padLeft(2, '0');
      return 'Dispositivo $shortId ($yyyy-$mm-$dd)';
    }
    return 'Dispositivo $shortId';
  }
}
