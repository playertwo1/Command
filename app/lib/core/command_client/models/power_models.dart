import 'json_parse_helpers.dart';

/// Modelos de dados para energia, sessão e Wake-on-LAN (Onda v0.6 - W0/W1)
class WakeNetworkInterface {
  final String name;
  final String description;
  final String interfaceType; // ethernet, wifi, virtual, unknown
  final String macAddress;
  final String localIp;
  final String subnetMask;
  final String broadcastIp;
  final bool isEthernet;
  final bool isTailscaleOrVpn;
  final bool recommended;
  final String? warning;

  const WakeNetworkInterface({
    required this.name,
    this.description = '',
    this.interfaceType = 'unknown',
    required this.macAddress,
    this.localIp = '',
    this.subnetMask = '',
    this.broadcastIp = '255.255.255.255',
    this.isEthernet = false,
    this.isTailscaleOrVpn = false,
    this.recommended = false,
    this.warning,
  });

  factory WakeNetworkInterface.fromJson(Map<String, dynamic> json) {
    return WakeNetworkInterface(
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      description: (json['description'] ?? json['Description'] ?? '')
          .toString(),
      interfaceType:
          (json['interfaceType'] ?? json['InterfaceType'] ?? 'unknown')
              .toString(),
      macAddress: (json['macAddress'] ?? json['MacAddress'] ?? '').toString(),
      localIp: (json['localIp'] ?? json['LocalIp'] ?? '').toString(),
      subnetMask: (json['subnetMask'] ?? json['SubnetMask'] ?? '').toString(),
      broadcastIp:
          (json['broadcastIp'] ?? json['BroadcastIp'] ?? '255.255.255.255')
              .toString(),
      isEthernet: json['isEthernet'] == true || json['IsEthernet'] == true,
      isTailscaleOrVpn:
          json['isTailscaleOrVpn'] == true || json['IsTailscaleOrVpn'] == true,
      recommended: json['recommended'] == true || json['Recommended'] == true,
      warning: (json['warning'] ?? json['Warning'])?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'description': description,
      'interfaceType': interfaceType,
      'macAddress': macAddress,
      'localIp': localIp,
      'subnetMask': subnetMask,
      'broadcastIp': broadcastIp,
      'isEthernet': isEthernet,
      'isTailscaleOrVpn': isTailscaleOrVpn,
      'recommended': recommended,
      if (warning != null) 'warning': warning,
    };
  }
}

class WakeOnLanConfig {
  final String macAddress;
  final String broadcastIp;
  final int wolPort;
  final String? interfaceName;
  final String? interfaceType;
  final String? expectedLocalIp;
  final DateTime? confirmedAt;

  const WakeOnLanConfig({
    required this.macAddress,
    this.broadcastIp = '255.255.255.255',
    this.wolPort = 9,
    this.interfaceName,
    this.interfaceType,
    this.expectedLocalIp,
    this.confirmedAt,
  });

  bool get isConfigured => macAddress.trim().isNotEmpty;

  factory WakeOnLanConfig.fromJson(Map<String, dynamic> json) {
    final portRaw = json['wolPort'];
    final port = portRaw is int
        ? portRaw
        : portRaw is num
        ? portRaw.toInt()
        : int.tryParse('$portRaw') ?? 9;
    return WakeOnLanConfig(
      macAddress: (json['macAddress'] ?? '').toString(),
      broadcastIp: (json['broadcastIp'] ?? '255.255.255.255').toString(),
      wolPort: port,
      interfaceName: json['interfaceName'] as String?,
      interfaceType: json['interfaceType'] as String?,
      expectedLocalIp: json['expectedLocalIp'] as String?,
      confirmedAt: json['confirmedAt'] != null
          ? DateTime.tryParse('${json['confirmedAt']}')
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'macAddress': macAddress,
      'broadcastIp': broadcastIp,
      'wolPort': wolPort,
      if (interfaceName != null) 'interfaceName': interfaceName,
      if (interfaceType != null) 'interfaceType': interfaceType,
      if (expectedLocalIp != null) 'expectedLocalIp': expectedLocalIp,
      if (confirmedAt != null) 'confirmedAt': confirmedAt!.toIso8601String(),
    };
  }

  WakeOnLanConfig copyWith({
    String? macAddress,
    String? broadcastIp,
    int? wolPort,
    String? interfaceName,
    String? interfaceType,
    String? expectedLocalIp,
    DateTime? confirmedAt,
  }) {
    return WakeOnLanConfig(
      macAddress: macAddress ?? this.macAddress,
      broadcastIp: broadcastIp ?? this.broadcastIp,
      wolPort: wolPort ?? this.wolPort,
      interfaceName: interfaceName ?? this.interfaceName,
      interfaceType: interfaceType ?? this.interfaceType,
      expectedLocalIp: expectedLocalIp ?? this.expectedLocalIp,
      confirmedAt: confirmedAt ?? this.confirmedAt,
    );
  }
}

class NetworkWakeInfo {
  final String hostName;
  final String macAddress;
  final String localIp;
  final String subnetMask;
  final String broadcastIp;
  final int wolPort;
  final bool supportsWakeOnLan;
  final String interfaceName;
  final String interfaceDescription;
  final String interfaceType;
  final bool isEthernet;
  final bool isTailscaleOrVpn;
  final String readiness; // ready, warning, unsupported
  final String diagnosticMessage;
  final List<String> diagnosticSteps;
  final List<WakeNetworkInterface> candidateInterfaces;

  const NetworkWakeInfo({
    required this.hostName,
    required this.macAddress,
    required this.localIp,
    this.subnetMask = '',
    this.broadcastIp = '255.255.255.255',
    this.wolPort = 9,
    this.supportsWakeOnLan = true,
    this.interfaceName = '',
    this.interfaceDescription = '',
    this.interfaceType = 'unknown',
    this.isEthernet = false,
    this.isTailscaleOrVpn = false,
    this.readiness = 'ready',
    this.diagnosticMessage = '',
    this.diagnosticSteps = const [],
    this.candidateInterfaces = const [],
  });

  factory NetworkWakeInfo.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['diagnosticSteps'] ?? json['DiagnosticSteps'];
    final steps = rawSteps is List
        ? rawSteps.map((e) => e.toString()).toList()
        : const <String>[];

    final rawCandidates =
        json['candidateInterfaces'] ?? json['CandidateInterfaces'];
    final candidates = rawCandidates is List
        ? rawCandidates
              .whereType<Map>()
              .map(
                (e) =>
                    WakeNetworkInterface.fromJson(Map<String, dynamic>.from(e)),
              )
              .toList()
        : const <WakeNetworkInterface>[];

    final supports =
        json['supportsWakeOnLan'] != false &&
        json['SupportsWakeOnLan'] != false;

    return NetworkWakeInfo(
      hostName: (json['hostName'] ?? json['HostName'] ?? '').toString(),
      macAddress: (json['macAddress'] ?? json['MacAddress'] ?? '').toString(),
      localIp: (json['localIp'] ?? json['LocalIp'] ?? '').toString(),
      subnetMask: (json['subnetMask'] ?? json['SubnetMask'] ?? '').toString(),
      broadcastIp:
          (json['broadcastIp'] ?? json['BroadcastIp'] ?? '255.255.255.255')
              .toString(),
      wolPort: parseJsonInt(json['wolPort'] ?? json['WolPort'], fallback: 9),
      supportsWakeOnLan: supports,
      interfaceName: (json['interfaceName'] ?? json['InterfaceName'] ?? '')
          .toString(),
      interfaceDescription:
          (json['interfaceDescription'] ?? json['InterfaceDescription'] ?? '')
              .toString(),
      interfaceType:
          (json['interfaceType'] ?? json['InterfaceType'] ?? 'unknown')
              .toString(),
      isEthernet: json['isEthernet'] == true || json['IsEthernet'] == true,
      isTailscaleOrVpn:
          json['isTailscaleOrVpn'] == true || json['IsTailscaleOrVpn'] == true,
      readiness:
          (json['readiness'] ??
                  json['Readiness'] ??
                  (supports ? 'ready' : 'unsupported'))
              .toString(),
      diagnosticMessage:
          (json['diagnosticMessage'] ?? json['DiagnosticMessage'] ?? '')
              .toString(),
      diagnosticSteps: steps,
      candidateInterfaces: candidates,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'hostName': hostName,
      'macAddress': macAddress,
      'localIp': localIp,
      'subnetMask': subnetMask,
      'broadcastIp': broadcastIp,
      'wolPort': wolPort,
      'supportsWakeOnLan': supportsWakeOnLan,
      'interfaceName': interfaceName,
      'interfaceDescription': interfaceDescription,
      'interfaceType': interfaceType,
      'isEthernet': isEthernet,
      'isTailscaleOrVpn': isTailscaleOrVpn,
      'readiness': readiness,
      'diagnosticMessage': diagnosticMessage,
      'diagnosticSteps': diagnosticSteps,
      'candidateInterfaces': candidateInterfaces
          .map((c) => c.toJson())
          .toList(),
    };
  }

  NetworkWakeInfo copyWith({
    String? hostName,
    String? macAddress,
    String? localIp,
    String? subnetMask,
    String? broadcastIp,
    int? wolPort,
    bool? supportsWakeOnLan,
    String? interfaceName,
    String? interfaceDescription,
    String? interfaceType,
    bool? isEthernet,
    bool? isTailscaleOrVpn,
    String? readiness,
    String? diagnosticMessage,
    List<String>? diagnosticSteps,
    List<WakeNetworkInterface>? candidateInterfaces,
  }) {
    return NetworkWakeInfo(
      hostName: hostName ?? this.hostName,
      macAddress: macAddress ?? this.macAddress,
      localIp: localIp ?? this.localIp,
      subnetMask: subnetMask ?? this.subnetMask,
      broadcastIp: broadcastIp ?? this.broadcastIp,
      wolPort: wolPort ?? this.wolPort,
      supportsWakeOnLan: supportsWakeOnLan ?? this.supportsWakeOnLan,
      interfaceName: interfaceName ?? this.interfaceName,
      interfaceDescription: interfaceDescription ?? this.interfaceDescription,
      interfaceType: interfaceType ?? this.interfaceType,
      isEthernet: isEthernet ?? this.isEthernet,
      isTailscaleOrVpn: isTailscaleOrVpn ?? this.isTailscaleOrVpn,
      readiness: readiness ?? this.readiness,
      diagnosticMessage: diagnosticMessage ?? this.diagnosticMessage,
      diagnosticSteps: diagnosticSteps ?? this.diagnosticSteps,
      candidateInterfaces: candidateInterfaces ?? this.candidateInterfaces,
    );
  }
}

class PowerActionResult {
  final bool success;
  final String action;
  final String status;
  final String? jobId;
  final String? errorCode;
  final String? errorMessage;
  final String? message;

  const PowerActionResult({
    required this.success,
    required this.action,
    required this.status,
    this.jobId,
    this.errorCode,
    this.errorMessage,
    this.message,
  });

  factory PowerActionResult.fromJson(Map<String, dynamic> json) {
    return PowerActionResult(
      success: json['success'] == true || json['Success'] == true,
      action: (json['action'] ?? json['Action'] ?? '').toString(),
      status: (json['status'] ?? json['Status'] ?? 'unknown').toString(),
      jobId: json['jobId']?.toString() ?? json['JobId']?.toString(),
      errorCode: json['errorCode']?.toString() ?? json['ErrorCode']?.toString(),
      errorMessage:
          json['errorMessage']?.toString() ?? json['ErrorMessage']?.toString(),
      message: json['message']?.toString() ?? json['Message']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'action': action,
      'status': status,
      if (jobId != null) 'jobId': jobId,
      if (errorCode != null) 'errorCode': errorCode,
      if (errorMessage != null) 'errorMessage': errorMessage,
      if (message != null) 'message': message,
    };
  }
}

class LidPowerPolicyStatus {
  final bool lidPresent;
  final bool canModify;
  final String state;
  final String? activeSchemeGuid;
  final String? activeSchemeName;
  final int? acActionIndex;
  final int? dcActionIndex;
  final String? acActionLabel;
  final String? dcActionLabel;
  final bool keepAwakeOnAc;
  final bool managedByCommand;
  final bool canUndo;
  final int? previousAcActionIndex;
  final String? previousAcActionLabel;
  final bool requiresLocalIntervention;
  final String? warningMessage;
  final String? errorCode;
  final String? errorMessage;
  final String? jobId;

  const LidPowerPolicyStatus({
    this.lidPresent = false,
    this.canModify = false,
    this.state = 'inactive',
    this.activeSchemeGuid,
    this.activeSchemeName,
    this.acActionIndex,
    this.dcActionIndex,
    this.acActionLabel,
    this.dcActionLabel,
    this.keepAwakeOnAc = false,
    this.managedByCommand = false,
    this.canUndo = false,
    this.previousAcActionIndex,
    this.previousAcActionLabel,
    this.requiresLocalIntervention = false,
    this.warningMessage,
    this.errorCode,
    this.errorMessage,
    this.jobId,
  });

  bool get hasError => errorCode != null && errorCode!.isNotEmpty;

  factory LidPowerPolicyStatus.fromJson(Map<String, dynamic> json) {
    int? parseOptInt(dynamic val) {
      if (val == null) return null;
      if (val is int) return val;
      if (val is num) return val.toInt();
      return int.tryParse('$val');
    }

    return LidPowerPolicyStatus(
      lidPresent: json['lidPresent'] == true || json['LidPresent'] == true,
      canModify: json['canModify'] == true || json['CanModify'] == true,
      state: (json['state'] ?? json['State'] ?? 'inactive').toString(),
      activeSchemeGuid: (json['activeSchemeGuid'] ?? json['ActiveSchemeGuid'])
          ?.toString(),
      activeSchemeName: (json['activeSchemeName'] ?? json['ActiveSchemeName'])
          ?.toString(),
      acActionIndex: parseOptInt(
        json['acActionIndex'] ?? json['AcActionIndex'],
      ),
      dcActionIndex: parseOptInt(
        json['dcActionIndex'] ?? json['DcActionIndex'],
      ),
      acActionLabel: (json['acActionLabel'] ?? json['AcActionLabel'])
          ?.toString(),
      dcActionLabel: (json['dcActionLabel'] ?? json['DcActionLabel'])
          ?.toString(),
      keepAwakeOnAc:
          json['keepAwakeOnAc'] == true || json['KeepAwakeOnAc'] == true,
      managedByCommand:
          json['managedByCommand'] == true || json['ManagedByCommand'] == true,
      canUndo: json['canUndo'] == true || json['CanUndo'] == true,
      previousAcActionIndex: parseOptInt(
        json['previousAcActionIndex'] ?? json['PreviousAcActionIndex'],
      ),
      previousAcActionLabel:
          (json['previousAcActionLabel'] ?? json['PreviousAcActionLabel'])
              ?.toString(),
      requiresLocalIntervention:
          json['requiresLocalIntervention'] == true ||
          json['RequiresLocalIntervention'] == true,
      warningMessage: (json['warningMessage'] ?? json['WarningMessage'])
          ?.toString(),
      errorCode: (json['errorCode'] ?? json['ErrorCode'])?.toString(),
      errorMessage: (json['errorMessage'] ?? json['ErrorMessage'])?.toString(),
      jobId: (json['jobId'] ?? json['JobId'])?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'lidPresent': lidPresent,
      'canModify': canModify,
      'state': state,
      if (activeSchemeGuid != null) 'activeSchemeGuid': activeSchemeGuid,
      if (activeSchemeName != null) 'activeSchemeName': activeSchemeName,
      if (acActionIndex != null) 'acActionIndex': acActionIndex,
      if (dcActionIndex != null) 'dcActionIndex': dcActionIndex,
      if (acActionLabel != null) 'acActionLabel': acActionLabel,
      if (dcActionLabel != null) 'dcActionLabel': dcActionLabel,
      'keepAwakeOnAc': keepAwakeOnAc,
      'managedByCommand': managedByCommand,
      'canUndo': canUndo,
      if (previousAcActionIndex != null)
        'previousAcActionIndex': previousAcActionIndex,
      if (previousAcActionLabel != null)
        'previousAcActionLabel': previousAcActionLabel,
      'requiresLocalIntervention': requiresLocalIntervention,
      if (warningMessage != null) 'warningMessage': warningMessage,
      if (errorCode != null) 'errorCode': errorCode,
      if (errorMessage != null) 'errorMessage': errorMessage,
      if (jobId != null) 'jobId': jobId,
    };
  }
}
