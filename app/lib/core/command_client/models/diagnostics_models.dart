import 'json_parse_helpers.dart';

/// Modelos de dados para diagnósticos de sistema (Serviços e Top Processos - S3/S5)
class WindowsServiceItem {
  final String name;
  final String displayName;
  final String status;
  final bool isRunning;

  const WindowsServiceItem({
    required this.name,
    required this.displayName,
    required this.status,
    required this.isRunning,
  });

  factory WindowsServiceItem.fromJson(Map<String, dynamic> json) {
    return WindowsServiceItem(
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      displayName: (json['displayName'] ?? json['DisplayName'] ?? '')
          .toString(),
      status: (json['status'] ?? json['Status'] ?? 'Unknown').toString(),
      isRunning: json['isRunning'] == true || json['IsRunning'] == true,
    );
  }
}

class TopProcessItem {
  final int pid;
  final String name;
  final double memoryMb;
  final double? cpuPercent;
  final DateTime? startTimeUtc;
  final bool isProtected;

  const TopProcessItem({
    required this.pid,
    required this.name,
    required this.memoryMb,
    this.cpuPercent,
    this.startTimeUtc,
    this.isProtected = false,
  });

  factory TopProcessItem.fromJson(Map<String, dynamic> json) {
    final rawStart = json['startTimeUtc'] ?? json['StartTimeUtc'];
    return TopProcessItem(
      pid: parseJsonInt(json['pid'] ?? json['Pid']),
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      memoryMb: parseJsonDouble(
        json['memoryMB'] ?? json['MemoryMB'] ?? json['memoryMb'],
      ),
      cpuPercent: parseJsonNullableDouble(
        json['cpuPercent'] ?? json['CpuPercent'],
      ),
      startTimeUtc: rawStart is String && rawStart.isNotEmpty
          ? DateTime.tryParse(rawStart)?.toUtc()
          : null,
      isProtected: json['isProtected'] == true || json['IsProtected'] == true,
    );
  }
}

class ProcessTerminateResult {
  final bool success;
  final String? status;
  final String? errorCode;
  final String? errorMessage;
  final int? statusCode;

  const ProcessTerminateResult({
    required this.success,
    this.status,
    this.errorCode,
    this.errorMessage,
    this.statusCode,
  });
}

class TopProcessesData {
  final List<TopProcessItem> byMemory;
  final List<TopProcessItem> byCpu;

  const TopProcessesData({this.byMemory = const [], this.byCpu = const []});

  factory TopProcessesData.fromJson(Map<String, dynamic> json) {
    List<TopProcessItem> parseList(dynamic raw) {
      if (raw is List) {
        return raw
            .whereType<Map<String, dynamic>>()
            .map(TopProcessItem.fromJson)
            .toList();
      }
      return const [];
    }

    return TopProcessesData(
      byMemory: parseList(json['byMemory'] ?? json['ByMemory']),
      byCpu: parseList(json['byCpu'] ?? json['ByCpu']),
    );
  }
}

/// Resultado do ping de diagnóstico de rede e latência (S8)
class PingResult {
  final String hostName;
  final String status;
  final DateTime serverTimeUtc;
  final int latencyMs;

  const PingResult({
    required this.hostName,
    required this.status,
    required this.serverTimeUtc,
    required this.latencyMs,
  });

  factory PingResult.fromJson(Map<String, dynamic> json, int latencyMs) {
    return PingResult(
      hostName: (json['hostName'] ?? json['HostName'] ?? '').toString(),
      status: (json['status'] ?? json['Status'] ?? 'ok').toString(),
      serverTimeUtc:
          DateTime.tryParse(
            (json['serverTimeUtc'] ?? json['ServerTimeUtc'] ?? '').toString(),
          ) ??
          DateTime.now().toUtc(),
      latencyMs: latencyMs,
    );
  }
}

/// Estado de um listener (HTTP/HTTPS/mDNS) retornado por `/api/v1/diagnostics/network`.
class PcListenerDiagnostic {
  final String id;
  final String protocol;
  final int port;
  final bool listening;
  final String detail;

  const PcListenerDiagnostic({
    required this.id,
    required this.protocol,
    required this.port,
    required this.listening,
    required this.detail,
  });

  factory PcListenerDiagnostic.fromJson(Map<String, dynamic> json) {
    return PcListenerDiagnostic(
      id: (json['id'] ?? json['Id'] ?? '').toString(),
      protocol: (json['protocol'] ?? json['Protocol'] ?? '').toString(),
      port: parseJsonInt(json['port'] ?? json['Port']),
      listening: json['listening'] == true || json['Listening'] == true,
      detail: (json['detail'] ?? json['Detail'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'protocol': protocol,
    'port': port,
    'listening': listening,
    'detail': detail,
  };
}

/// Adaptador de rede ativo retornado por `/api/v1/diagnostics/network`.
class PcAdapterDiagnostic {
  final String name;
  final String category;
  final bool hasGateway;
  final String maskedIp;
  final bool isPrivate;

  const PcAdapterDiagnostic({
    required this.name,
    required this.category,
    required this.hasGateway,
    required this.maskedIp,
    required this.isPrivate,
  });

  factory PcAdapterDiagnostic.fromJson(Map<String, dynamic> json) {
    return PcAdapterDiagnostic(
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      category: (json['category'] ?? json['Category'] ?? '').toString(),
      hasGateway: json['hasGateway'] == true || json['HasGateway'] == true,
      maskedIp: (json['maskedIp'] ?? json['MaskedIp'] ?? '').toString(),
      isPrivate: json['isPrivate'] == true || json['IsPrivate'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'category': category,
    'hasGateway': hasGateway,
    'maskedIp': maskedIp,
    'isPrivate': isPrivate,
  };
}

/// Regra do Firewall do Windows retornada por `/api/v1/diagnostics/network`.
class PcFirewallRuleDiagnostic {
  final String name;
  final String protocol;
  final int port;
  final bool present;

  const PcFirewallRuleDiagnostic({
    required this.name,
    required this.protocol,
    required this.port,
    required this.present,
  });

  factory PcFirewallRuleDiagnostic.fromJson(Map<String, dynamic> json) {
    return PcFirewallRuleDiagnostic(
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      protocol: (json['protocol'] ?? json['Protocol'] ?? '').toString(),
      port: parseJsonInt(json['port'] ?? json['Port']),
      present: json['present'] == true || json['Present'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'protocol': protocol,
    'port': port,
    'present': present,
  };
}

/// Resumo de regras do Firewall do Windows em `/api/v1/diagnostics/network`.
class PcFirewallDiagnostic {
  final bool allRulesPresent;
  final List<PcFirewallRuleDiagnostic> rules;

  const PcFirewallDiagnostic({
    required this.allRulesPresent,
    this.rules = const [],
  });

  factory PcFirewallDiagnostic.fromJson(Map<String, dynamic> json) {
    final rawRules = json['rules'] ?? json['Rules'];
    final rules = rawRules is List
        ? rawRules
              .whereType<Map<String, dynamic>>()
              .map(PcFirewallRuleDiagnostic.fromJson)
              .toList()
        : const <PcFirewallRuleDiagnostic>[];
    return PcFirewallDiagnostic(
      allRulesPresent:
          json['allRulesPresent'] == true || json['AllRulesPresent'] == true,
      rules: rules,
    );
  }

  Map<String, dynamic> toJson() => {
    'allRulesPresent': allRulesPresent,
    'rules': rules.map((r) => r.toJson()).toList(),
  };
}

/// Verificação individual de rede executada na Bridge Windows.
class PcNetworkCheckDiagnostic {
  final String id;
  final String title;
  final String status;
  final String summary;
  final String? remediation;

  const PcNetworkCheckDiagnostic({
    required this.id,
    required this.title,
    required this.status,
    required this.summary,
    this.remediation,
  });

  factory PcNetworkCheckDiagnostic.fromJson(Map<String, dynamic> json) {
    final rawRemediation = json['remediation'] ?? json['Remediation'];
    return PcNetworkCheckDiagnostic(
      id: (json['id'] ?? json['Id'] ?? '').toString(),
      title: (json['title'] ?? json['Title'] ?? '').toString(),
      status: (json['status'] ?? json['Status'] ?? '').toString(),
      summary: (json['summary'] ?? json['Summary'] ?? '').toString(),
      remediation: rawRemediation?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'status': status,
    'summary': summary,
    if (remediation != null) 'remediation': remediation,
  };
}

/// Relatório estruturado retornado por `GET /api/v1/diagnostics/network`.
class PcNetworkDiagnosticsReport {
  final DateTime generatedAtUtc;
  final String hostName;
  final String overallStatus;
  final List<PcListenerDiagnostic> listeners;
  final List<PcAdapterDiagnostic> adapters;
  final PcFirewallDiagnostic firewall;
  final List<PcNetworkCheckDiagnostic> checks;

  const PcNetworkDiagnosticsReport({
    required this.generatedAtUtc,
    required this.hostName,
    required this.overallStatus,
    this.listeners = const [],
    this.adapters = const [],
    this.firewall = const PcFirewallDiagnostic(allRulesPresent: false),
    this.checks = const [],
  });

  factory PcNetworkDiagnosticsReport.fromJson(Map<String, dynamic> json) {
    List<T> parseList<T>(
      dynamic raw,
      T Function(Map<String, dynamic>) fromJson,
    ) {
      if (raw is List) {
        return raw.whereType<Map<String, dynamic>>().map(fromJson).toList();
      }
      return const [];
    }

    final rawFirewall = json['firewall'] ?? json['Firewall'];
    return PcNetworkDiagnosticsReport(
      generatedAtUtc:
          DateTime.tryParse(
            (json['generatedAtUtc'] ?? json['GeneratedAtUtc'] ?? '').toString(),
          ) ??
          DateTime.now().toUtc(),
      hostName: (json['hostName'] ?? json['HostName'] ?? '').toString(),
      overallStatus:
          (json['overallStatus'] ?? json['OverallStatus'] ?? 'unknown')
              .toString(),
      listeners: parseList(
        json['listeners'] ?? json['Listeners'],
        PcListenerDiagnostic.fromJson,
      ),
      adapters: parseList(
        json['adapters'] ?? json['Adapters'],
        PcAdapterDiagnostic.fromJson,
      ),
      firewall: rawFirewall is Map<String, dynamic>
          ? PcFirewallDiagnostic.fromJson(rawFirewall)
          : const PcFirewallDiagnostic(allRulesPresent: false),
      checks: parseList(
        json['checks'] ?? json['Checks'],
        PcNetworkCheckDiagnostic.fromJson,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'generatedAtUtc': generatedAtUtc.toIso8601String(),
    'hostName': hostName,
    'overallStatus': overallStatus,
    'listeners': listeners.map((l) => l.toJson()).toList(),
    'adapters': adapters.map((a) => a.toJson()).toList(),
    'firewall': firewall.toJson(),
    'checks': checks.map((c) => c.toJson()).toList(),
  };
}

/// Entrada individual de log do servidor retornada por `GET /api/v1/diagnostics/logs`.
class PcServerLogEntry {
  final String? timestamp;
  final String level;
  final String? logger;
  final String message;
  final String? exception;

  const PcServerLogEntry({
    this.timestamp,
    required this.level,
    this.logger,
    required this.message,
    this.exception,
  });

  factory PcServerLogEntry.fromJson(Map<String, dynamic> json) {
    final rawTs = json['timestamp'] ?? json['Timestamp'];
    final rawLogger = json['logger'] ?? json['Logger'];
    final rawEx = json['exception'] ?? json['Exception'];
    return PcServerLogEntry(
      timestamp: rawTs?.toString(),
      level: (json['level'] ?? json['Level'] ?? 'Info').toString(),
      logger: rawLogger?.toString(),
      message: (json['message'] ?? json['Message'] ?? '').toString(),
      exception: rawEx?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    if (timestamp != null) 'timestamp': timestamp,
    'level': level,
    if (logger != null) 'logger': logger,
    'message': message,
    if (exception != null) 'exception': exception,
  };
}

/// Resposta de tail de logs do servidor retornada por `GET /api/v1/diagnostics/logs`.
class PcServerLogsResponse {
  final DateTime generatedAtUtc;
  final String source;
  final bool sanitized;
  final bool truncated;
  final int totalMatched;
  final List<PcServerLogEntry> entries;

  const PcServerLogsResponse({
    required this.generatedAtUtc,
    required this.source,
    required this.sanitized,
    required this.truncated,
    required this.totalMatched,
    this.entries = const [],
  });

  factory PcServerLogsResponse.fromJson(Map<String, dynamic> json) {
    final rawEntries = json['entries'] ?? json['Entries'];
    final entries = rawEntries is List
        ? rawEntries
              .whereType<Map<String, dynamic>>()
              .map(PcServerLogEntry.fromJson)
              .toList()
        : const <PcServerLogEntry>[];
    return PcServerLogsResponse(
      generatedAtUtc:
          DateTime.tryParse(
            (json['generatedAtUtc'] ?? json['GeneratedAtUtc'] ?? '').toString(),
          ) ??
          DateTime.now().toUtc(),
      source: (json['source'] ?? json['Source'] ?? 'Command.log').toString(),
      sanitized: json['sanitized'] == true || json['Sanitized'] == true,
      truncated: json['truncated'] == true || json['Truncated'] == true,
      totalMatched: parseJsonInt(json['totalMatched'] ?? json['TotalMatched']),
      entries: entries,
    );
  }

  Map<String, dynamic> toJson() => {
    'generatedAtUtc': generatedAtUtc.toIso8601String(),
    'source': source,
    'sanitized': sanitized,
    'truncated': truncated,
    'totalMatched': totalMatched,
    'entries': entries.map((e) => e.toJson()).toList(),
  };
}
