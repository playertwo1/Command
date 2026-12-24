import 'dart:collection';

import 'package:command/core/core.dart';

/// Nível de severidade de um evento de conexão/descoberta registrado na sessão.
enum ConnectionEventLevel { info, warning, error }

/// Resultado individual de uma etapa do diagnóstico guiado de conexão.
enum TroubleshootStatus { pending, running, pass, warning, fail }

/// Resultado estruturado de uma verificação de conexão no celular.
class ConnectionCheckResult {
  final String id;
  final String title;
  final TroubleshootStatus status;
  final String summary;
  final String? remediation;
  final int? durationMs;
  final bool requiresRepair;

  const ConnectionCheckResult({
    required this.id,
    required this.title,
    required this.status,
    required this.summary,
    this.remediation,
    this.durationMs,
    this.requiresRepair = false,
  });

  ConnectionCheckResult copyWith({
    String? title,
    TroubleshootStatus? status,
    String? summary,
    String? remediation,
    int? durationMs,
    bool? requiresRepair,
  }) => ConnectionCheckResult(
    id: id,
    title: title ?? this.title,
    status: status ?? this.status,
    summary: summary ?? this.summary,
    remediation: remediation ?? this.remediation,
    durationMs: durationMs ?? this.durationMs,
    requiresRepair: requiresRepair ?? this.requiresRepair,
  );

  Map<String, dynamic> toJson({required bool sanitize}) => {
    'id': id,
    'title': title,
    'status': status.name,
    'summary': sanitize ? ConnectionEventLog.sanitizeText(summary) : summary,
    if (remediation != null)
      'remediation': sanitize
          ? ConnectionEventLog.sanitizeText(remediation!)
          : remediation,
    if (durationMs != null) 'durationMs': durationMs,
    if (requiresRepair) 'requiresRepair': true,
  };
}

/// Entrada individual do buffer circular de eventos de descoberta e conexão.
class ConnectionEventEntry {
  final DateTime timestampUtc;
  final String category;
  final ConnectionEventLevel level;
  final String message;
  final String? targetHost;

  const ConnectionEventEntry({
    required this.timestampUtc,
    required this.category,
    required this.level,
    required this.message,
    this.targetHost,
  });

  Map<String, dynamic> toJson({required bool sanitize}) => {
    'timestampUtc': timestampUtc.toIso8601String(),
    'category': category,
    'level': level.name,
    'message': sanitize ? ConnectionEventLog.sanitizeText(message) : message,
    if (targetHost != null && targetHost!.isNotEmpty)
      'targetHost': sanitize
          ? ConnectionEventLog.maskIp(targetHost)
          : targetHost,
  };
}

/// Buffer circular em memória (máximo de 100 entradas) para eventos recentes
/// de descoberta (mDNS/UDP) e conexão (SignalR, fallback e diagnósticos).
class ConnectionEventLog {
  static const int maxEntries = 100;

  static final ConnectionEventLog instance = ConnectionEventLog();

  final Queue<ConnectionEventEntry> _entries = Queue<ConnectionEventEntry>();
  List<ConnectionCheckResult> _lastChecks = const [];
  DateTime? _lastTroubleshootAtUtc;
  PcNetworkDiagnosticsReport? _lastPcNetworkDiagnostics;

  static final RegExp _ipv4Pattern = RegExp(
    r'\b(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\b',
  );
  static final RegExp _secretQueryPattern = RegExp(
    r'((?:^|[?&\s])(?:access_token|key|ticket|apiKey|api_key|token|secret|password)=)([^&\s]+)',
    caseSensitive: false,
  );
  static final RegExp _apiKeyHeaderPattern = RegExp(
    r'((?:X-API-KEY|api[-_]?key)\s*[:=]\s*"?)([^"\s,&;]+)',
    caseSensitive: false,
  );
  static final RegExp _bearerPattern = RegExp(
    r'(Bearer\s+)([^\s]+)',
    caseSensitive: false,
  );

  /// Entradas mais recentes (da mais antiga para a mais nova), limitadas a 100.
  List<ConnectionEventEntry> get entries => List.unmodifiable(_entries);

  /// Últimos resultados do Connection Troubleshooter executados na sessão.
  List<ConnectionCheckResult> get lastChecks => List.unmodifiable(_lastChecks);

  /// Timestamp UTC da última execução do Connection Troubleshooter.
  DateTime? get lastTroubleshootAtUtc => _lastTroubleshootAtUtc;

  /// Último payload de `/api/v1/diagnostics/network` capturado pela sessão.
  PcNetworkDiagnosticsReport? get lastPcNetworkDiagnostics =>
      _lastPcNetworkDiagnostics;

  /// Registra um evento removendo automaticamente credenciais da mensagem.
  void record({
    required String category,
    required String message,
    ConnectionEventLevel level = ConnectionEventLevel.info,
    String? targetHost,
    DateTime? timestampUtc,
  }) {
    final cleaned = stripSecrets(message);
    if (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(
      ConnectionEventEntry(
        timestampUtc: (timestampUtc ?? DateTime.now()).toUtc(),
        category: category,
        level: level,
        message: cleaned,
        targetHost: targetHost,
      ),
    );
  }

  /// Armazena o resultado da última execução do troubleshooter para exportação.
  void recordTroubleshootResult(
    List<ConnectionCheckResult> checks, {
    DateTime? timestampUtc,
    PcNetworkDiagnosticsReport? pcNetworkDiagnostics,
  }) {
    _lastChecks = List.unmodifiable(checks);
    _lastTroubleshootAtUtc = (timestampUtc ?? DateTime.now()).toUtc();
    if (pcNetworkDiagnostics != null) {
      _lastPcNetworkDiagnostics = pcNetworkDiagnostics;
    }
  }

  /// Armazena o último diagnóstico de rede do PC obtido da Bridge.
  void recordPcNetworkDiagnostics(PcNetworkDiagnosticsReport? report) {
    _lastPcNetworkDiagnostics = report;
  }

  /// Limpa todas as entradas e o último resultado (útil em testes).
  void clear() {
    _entries.clear();
    _lastChecks = const [];
    _lastTroubleshootAtUtc = null;
    _lastPcNetworkDiagnostics = null;
  }

  /// Mascara IPv4 preservando apenas os dois primeiros octetos.
  static String maskIp(String? ip) {
    if (ip == null || ip.isEmpty) return 'N/A';
    final parts = ip.trim().split('.');
    if (parts.length == 4) {
      return '${parts[0]}.${parts[1]}.*.***';
    }
    return '***.***.***.***';
  }

  /// Remove tokens/chaves/tickets de qualquer texto antes de armazenar ou exportar.
  static String stripSecrets(String text) {
    var out = text.replaceAllMapped(
      _secretQueryPattern,
      (m) => '${m.group(1)}***',
    );
    out = out.replaceAllMapped(_apiKeyHeaderPattern, (m) => '${m.group(1)}***');
    out = out.replaceAllMapped(_bearerPattern, (m) => '${m.group(1)}***');
    return out;
  }

  /// Sanitiza texto para exportação: remove credenciais e mascara endereços IPv4.
  static String sanitizeText(String text) {
    final withoutSecrets = stripSecrets(text);
    return withoutSecrets.replaceAllMapped(
      _ipv4Pattern,
      (m) => '${m.group(1)}.${m.group(2)}.*.***',
    );
  }
}
