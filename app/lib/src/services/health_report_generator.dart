import 'dart:convert';
import 'package:command/core/core.dart';
import '../connection/connection_event_log.dart';
import '../connection/pc_store.dart';
import 'signalr_service.dart';

/// Dados de entrada para geração do relatório de saúde e diagnósticos (S9)
class HealthReportInput {
  final SavedPc? pc;
  final SystemStats? stats;
  final List<WindowsServiceItem> services;
  final TopProcessesData? topProcesses;
  final int? latencyMs;
  final int? jitterMs;
  final DateTime generatedAt;
  final bool sanitize;
  final List<ConnectionCheckResult> connectionChecks;
  final List<ConnectionEventEntry> connectionEvents;
  final PcNetworkDiagnosticsReport? pcNetworkDiagnostics;
  final bool pcNetworkDiagnosticsFromCache;
  final PcServerLogsResponse? pcServerLogs;
  final bool includePcServerLogs;
  final String? pcDiagnosticsUnavailableReason;

  HealthReportInput({
    this.pc,
    this.stats,
    this.services = const [],
    this.topProcesses,
    this.latencyMs,
    this.jitterMs,
    DateTime? generatedAt,
    this.sanitize = true,
    this.connectionChecks = const [],
    this.connectionEvents = const [],
    this.pcNetworkDiagnostics,
    this.pcNetworkDiagnosticsFromCache = false,
    this.pcServerLogs,
    this.includePcServerLogs = true,
    this.pcDiagnosticsUnavailableReason,
  }) : generatedAt = generatedAt ?? DateTime.now().toUtc();
}

/// Gerador de relatório técnico estruturado em Markdown e JSON com sanitização de segurança (S9)
class HealthReportGenerator {
  /// Mascara endereço IP para proteção de privacidade na rede local
  static String maskIp(String? ip) {
    if (ip == null || ip.isEmpty) return 'N/A';
    final parts = ip.split('.');
    if (parts.length == 4) {
      return '${parts[0]}.${parts[1]}.*.***';
    }
    return '***.***.***.***';
  }

  static String _cleanText(String text, {required bool sanitize}) => sanitize
      ? ConnectionEventLog.sanitizeText(text)
      : ConnectionEventLog.stripSecrets(text);

  static Map<String, dynamic> _buildPcNetworkDiagnosticsJson(
    HealthReportInput input,
  ) {
    final diag = input.pcNetworkDiagnostics;
    final sanitize = input.sanitize;
    if (diag == null) {
      return {
        'available': false,
        if (input.pcDiagnosticsUnavailableReason != null &&
            input.pcDiagnosticsUnavailableReason!.isNotEmpty)
          'reason': _cleanText(
            input.pcDiagnosticsUnavailableReason!,
            sanitize: sanitize,
          ),
      };
    }

    return {
      'available': true,
      'cached': input.pcNetworkDiagnosticsFromCache,
      'generatedAtUtc': diag.generatedAtUtc.toIso8601String(),
      'hostName': diag.hostName,
      'overallStatus': diag.overallStatus,
      'listeners': diag.listeners
          .map(
            (l) => {
              'id': l.id,
              'protocol': l.protocol,
              'port': l.port,
              'listening': l.listening,
              'detail': _cleanText(l.detail, sanitize: sanitize),
            },
          )
          .toList(),
      'adapters': diag.adapters
          .map(
            (a) => {
              'name': a.name,
              'category': a.category,
              'hasGateway': a.hasGateway,
              'maskedIp': sanitize ? maskIp(a.maskedIp) : a.maskedIp,
              'isPrivate': a.isPrivate,
            },
          )
          .toList(),
      'firewall': {
        'allRulesPresent': diag.firewall.allRulesPresent,
        'rules': diag.firewall.rules.map((r) => r.toJson()).toList(),
      },
      'checks': diag.checks
          .map(
            (c) => {
              'id': c.id,
              'title': c.title,
              'status': c.status,
              'summary': _cleanText(c.summary, sanitize: sanitize),
              if (c.remediation != null)
                'remediation': _cleanText(c.remediation!, sanitize: sanitize),
            },
          )
          .toList(),
    };
  }

  static Map<String, dynamic> _buildPcServerLogsJson(HealthReportInput input) {
    if (!input.includePcServerLogs) {
      return {'included': false, 'available': input.pcServerLogs != null};
    }
    final logs = input.pcServerLogs;
    final sanitize = input.sanitize;
    if (logs == null) {
      return {
        'included': true,
        'available': false,
        if (input.pcDiagnosticsUnavailableReason != null &&
            input.pcDiagnosticsUnavailableReason!.isNotEmpty)
          'reason': _cleanText(
            input.pcDiagnosticsUnavailableReason!,
            sanitize: sanitize,
          ),
      };
    }

    return {
      'included': true,
      'available': true,
      'generatedAtUtc': logs.generatedAtUtc.toIso8601String(),
      'source': logs.source,
      'sanitized': sanitize || logs.sanitized,
      'truncated': logs.truncated,
      'totalMatched': logs.totalMatched,
      'entries': logs.entries
          .map(
            (e) => {
              if (e.timestamp != null) 'timestamp': e.timestamp,
              'level': e.level,
              if (e.logger != null)
                'logger': _cleanText(e.logger!, sanitize: sanitize),
              'message': _cleanText(e.message, sanitize: sanitize),
              if (e.exception != null)
                'exception': _cleanText(e.exception!, sanitize: sanitize),
            },
          )
          .toList(),
    };
  }

  /// Gera representação estruturada em Map pronto para exportação JSON
  static Map<String, dynamic> generateJsonMap(HealthReportInput input) {
    final pc = input.pc;
    final stats = input.stats;
    final sanitize = input.sanitize;

    final pcHost = sanitize ? maskIp(pc?.ip) : (pc?.ip ?? 'N/A');

    return {
      'version': '0.2.0',
      'generatedAt': input.generatedAt.toIso8601String(),
      'sanitized': sanitize,
      'pc': {
        'name': pc?.name ?? tr('Desconhecido'),
        'host': pcHost,
        'port': pc?.port ?? 'N/A',
        'latencyMs': input.latencyMs,
        if (input.jitterMs != null) 'jitterMs': input.jitterMs,
      },
      'telemetry': {
        'cpuUsagePercent': stats?.cpuUsage,
        'cpuTempC': stats?.cpuTempC,
        'ramUsagePercent': stats?.ramUsage,
        'ramTotalMb': stats?.ramTotal,
        'ramAvailableMb': stats?.ramAvailable,
        'ramUsedGb': stats?.ramUsedGb,
        'ramTotalGb': stats?.ramTotalGb,
        'gpuUsagePercent': stats?.gpuUsage,
        'gpuTempC': stats?.gpuTempC,
        'batteryPercent': stats?.batteryPercent,
        'isCharging': stats?.isCharging,
        'uptime': stats?.formattedUptime,
        'uptimeSeconds': stats?.uptimeSeconds,
        'netUpKbps': stats?.netUp,
        'netDownKbps': stats?.netDown,
      },
      'disks':
          stats?.disks
              .map(
                (d) => {
                  'name': d.name,
                  'label': d.label,
                  'totalGb': d.totalGb,
                  'availableGb': d.availableGb,
                  'usagePercent': d.usagePercent,
                },
              )
              .toList() ??
          [],
      'services': const <Map<String, dynamic>>[],
      'topProcesses': {
        'byMemory':
            input.topProcesses?.byMemory
                .map(
                  (p) => {
                    'pid': p.pid,
                    'name': p.name,
                    'memoryMb': p.memoryMb,
                    'cpuPercent': p.cpuPercent,
                  },
                )
                .toList() ??
            [],
        'byCpu':
            input.topProcesses?.byCpu
                .map(
                  (p) => {
                    'pid': p.pid,
                    'name': p.name,
                    'memoryMb': p.memoryMb,
                    'cpuPercent': p.cpuPercent,
                  },
                )
                .toList() ??
            [],
      },
      'connectionDiagnostics': {
        'checks': input.connectionChecks
            .map((c) => c.toJson(sanitize: sanitize))
            .toList(),
      },
      'connectionEvents': input.connectionEvents
          .map((e) => e.toJson(sanitize: sanitize))
          .toList(),
      'pcNetworkDiagnostics': _buildPcNetworkDiagnosticsJson(input),
      'pcServerLogs': _buildPcServerLogsJson(input),
    };
  }

  /// Gera string JSON formatada com indentação
  static String generateJson(HealthReportInput input) {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(generateJsonMap(input));
  }

  /// Gera relatório legível formatado em Markdown
  static String generateMarkdown(HealthReportInput input) {
    final pc = input.pc;
    final stats = input.stats;
    final sanitize = input.sanitize;
    final pcHost = sanitize ? maskIp(pc?.ip) : (pc?.ip ?? 'N/A');

    final sb = StringBuffer();
    sb.writeln('# ${tr('Relatório de Saúde do Sistema — Command')}');
    sb.writeln();
    sb.writeln(
      '- **${tr('Gerado em:')}** ${input.generatedAt.toIso8601String()}',
    );
    sb.writeln('- **${tr('Computador:')}** ${pc?.name ?? tr('Desconhecido')}');
    sb.writeln('- **${tr('Endereço:')}** $pcHost:${pc?.port ?? "N/A"}');
    if (input.latencyMs != null) {
      final jitterStr = input.jitterMs != null
          ? ' (±${input.jitterMs} ms)'
          : '';
      sb.writeln(
        '- **${tr('Latência RTT:')}** ${input.latencyMs} ms$jitterStr',
      );
    }
    sb.writeln(
      '- **${tr('Modo:')}** ${sanitize ? tr('Sanitizado (Sem credenciais/IPs privados)') : tr('Completo')}',
    );
    sb.writeln();

    sb.writeln('## ${tr('1. Telemetria de Hardware')}');
    sb.writeln();
    sb.writeln('| ${tr('Métrica')} | ${tr('Valor')} |');
    sb.writeln('| :--- | :--- |');
    sb.writeln(
      '| **${tr('CPU Uso')}** | ${stats != null ? "${stats.cpuUsage.toStringAsFixed(1)}%" : "N/A"} |',
    );
    sb.writeln(
      '| **${tr('CPU Temp')}** | ${stats?.cpuTempC != null ? "${stats!.cpuTempC!.toStringAsFixed(1)} °C" : "N/A"} |',
    );
    sb.writeln(
      '| **${tr('RAM Uso')}** | ${stats != null ? "${stats.ramUsedPercent.toStringAsFixed(1)}% (${stats.ramUsedGb.toStringAsFixed(1)} GB / ${stats.ramTotalGb.toStringAsFixed(1)} GB)" : "N/A"} |',
    );
    sb.writeln(
      '| **${tr('GPU Uso')}** | ${stats != null ? "${stats.gpuUsage.toStringAsFixed(1)}%" : "N/A"} |',
    );
    sb.writeln(
      '| **${tr('GPU Temp')}** | ${stats?.gpuTempC != null ? "${stats!.gpuTempC!.toStringAsFixed(1)} °C" : "N/A"} |',
    );
    if (stats != null && stats.hasBattery) {
      sb.writeln(
        '| **${tr('Bateria')}** | ${stats.batteryPercent ?? "N/A"}% (${stats.isCharging == true ? tr('Carregando') : tr('Bateria')}) |',
      );
    }
    sb.writeln('| **${tr('Uptime')}** | ${stats?.formattedUptime ?? "N/A"} |');
    sb.writeln();

    sb.writeln('## ${tr('2. Armazenamento & Volumes')}');
    sb.writeln();
    if (stats != null && stats.disks.isNotEmpty) {
      sb.writeln(
        '| ${tr('Unidade')} | ${tr('Nome')} | ${tr('Total (GB)')} | ${tr('Disponível (GB)')} | ${tr('Uso (%)')} |',
      );
      sb.writeln('| :--- | :--- | :--- | :--- | :--- |');
      for (final disk in stats.disks) {
        sb.writeln(
          '| `${disk.name}` | ${disk.label.isNotEmpty ? disk.label : "-"} | ${disk.totalGb.toStringAsFixed(1)} | ${disk.availableGb.toStringAsFixed(1)} | ${disk.usagePercent.toStringAsFixed(1)}% |',
        );
      }
    } else {
      sb.writeln(
        '_${tr('Nenhum disco detectado ou telemetria indisponível.')}_',
      );
    }
    sb.writeln();

    sb.writeln('## ${tr('3. Top Processos em Execução')}');
    sb.writeln();
    final topMemory = input.topProcesses?.byMemory ?? [];
    if (topMemory.isNotEmpty) {
      sb.writeln('### ${tr('Por Memória (RAM)')}');
      sb.writeln(
        '| PID | ${tr('Processo')} | ${tr('Memória (MB)')} | CPU (%) |',
      );
      sb.writeln('| :--- | :--- | :--- | :--- |');
      for (final p in topMemory) {
        final cpuStr = p.cpuPercent != null
            ? '${p.cpuPercent!.toStringAsFixed(1)}%'
            : '-';
        sb.writeln(
          '| `${p.pid}` | `${p.name}` | ${p.memoryMb.toStringAsFixed(1)} | $cpuStr |',
        );
      }
      sb.writeln();
    }

    final topCpu = input.topProcesses?.byCpu ?? [];
    if (topCpu.isNotEmpty) {
      sb.writeln('### ${tr('Por Processador (CPU)')}');
      sb.writeln(
        '| PID | ${tr('Processo')} | ${tr('Memória (MB)')} | CPU (%) |',
      );
      sb.writeln('| :--- | :--- | :--- | :--- |');
      for (final p in topCpu) {
        final cpuStr = p.cpuPercent != null
            ? '${p.cpuPercent!.toStringAsFixed(1)}%'
            : '-';
        sb.writeln(
          '| `${p.pid}` | `${p.name}` | ${p.memoryMb.toStringAsFixed(1)} | $cpuStr |',
        );
      }
      sb.writeln();
    }

    sb.writeln('## 4. Diagnóstico de Conexão');
    sb.writeln();
    if (input.connectionChecks.isNotEmpty) {
      sb.writeln('| Verificação | Status | Detalhes |');
      sb.writeln('| :--- | :--- | :--- |');
      for (final check in input.connectionChecks) {
        final summary = sanitize
            ? ConnectionEventLog.sanitizeText(check.summary)
            : check.summary;
        final remediation = check.remediation == null
            ? ''
            : ' — ${sanitize ? ConnectionEventLog.sanitizeText(check.remediation!) : check.remediation!}';
        sb.writeln(
          '| ${check.title} | `${check.status.name.toUpperCase()}` | $summary$remediation |',
        );
      }
    } else {
      sb.writeln('_Nenhuma verificação de conexão executada nesta sessão._');
    }
    sb.writeln();

    sb.writeln('## 5. Eventos Recentes de Conexão');
    sb.writeln();
    if (input.connectionEvents.isNotEmpty) {
      for (final event in input.connectionEvents) {
        final msg = sanitize
            ? ConnectionEventLog.sanitizeText(event.message)
            : event.message;
        final hostSuffix =
            event.targetHost != null && event.targetHost!.isNotEmpty
            ? ' (${sanitize ? maskIp(event.targetHost) : event.targetHost})'
            : '';
        sb.writeln(
          '- `${event.timestampUtc.toIso8601String()}` [${event.level.name.toUpperCase()}] `${event.category}`$hostSuffix: $msg',
        );
      }
    } else {
      sb.writeln('_Nenhum evento de conexão registrado._');
    }
    sb.writeln();

    sb.writeln('## 6. ${tr('Diagnóstico de Rede do PC (Bridge)')}');
    sb.writeln();
    final pcDiag = input.pcNetworkDiagnostics;
    if (pcDiag != null) {
      final cacheNote = input.pcNetworkDiagnosticsFromCache
          ? ' _(${tr('em cache da última verificação')})_'
          : '';
      sb.writeln(
        '- **${tr('Status geral:')}** `${pcDiag.overallStatus.toUpperCase()}`$cacheNote',
      );
      if (pcDiag.hostName.isNotEmpty) {
        sb.writeln('- **Host:** ${pcDiag.hostName}');
      }
      sb.writeln(
        '- **${tr('Firewall do Windows:')}** ${pcDiag.firewall.allRulesPresent ? tr('Todas as regras presentes') : tr('Regras ausentes')}',
      );
      sb.writeln();

      if (pcDiag.listeners.isNotEmpty) {
        sb.writeln('### ${tr('Listeners da Bridge')}');
        sb.writeln(
          '| ID | ${tr('Protocolo')} | ${tr('Porta')} | Status | ${tr('Detalhes')} |',
        );
        sb.writeln('| :--- | :--- | :--- | :--- | :--- |');
        for (final l in pcDiag.listeners) {
          final status = l.listening ? 'PASS' : 'FAIL';
          final detail = _cleanText(l.detail, sanitize: sanitize);
          sb.writeln(
            '| `${l.id}` | ${l.protocol} | ${l.port} | `$status` | $detail |',
          );
        }
        sb.writeln();
      }

      if (pcDiag.firewall.rules.isNotEmpty) {
        sb.writeln('### ${tr('Regras do Firewall do Windows')}');
        sb.writeln(
          '| ${tr('Regra')} | ${tr('Protocolo')} | ${tr('Porta')} | Status |',
        );
        sb.writeln('| :--- | :--- | :--- | :--- |');
        for (final r in pcDiag.firewall.rules) {
          final status = r.present ? 'PASS' : 'MISSING';
          sb.writeln('| ${r.name} | ${r.protocol} | ${r.port} | `$status` |');
        }
        sb.writeln();
      }

      if (pcDiag.checks.isNotEmpty) {
        sb.writeln('### ${tr('Verificações da Bridge')}');
        for (final c in pcDiag.checks) {
          final summary = _cleanText(c.summary, sanitize: sanitize);
          final remediation = c.remediation == null
              ? ''
              : ' — ${_cleanText(c.remediation!, sanitize: sanitize)}';
          sb.writeln(
            '- [${c.status.toUpperCase()}] **${c.title}**: $summary$remediation',
          );
        }
        sb.writeln();
      }
    } else {
      final reason = input.pcDiagnosticsUnavailableReason;
      if (reason != null && reason.isNotEmpty) {
        sb.writeln(
          '_${tr('Diagnóstico de rede do PC indisponível ({reason}).', {'reason': _cleanText(reason, sanitize: sanitize)})}_',
        );
      } else {
        sb.writeln(
          '_${tr('Diagnóstico de rede do PC indisponível (Bridge offline ou versão anterior).')}_',
        );
      }
      sb.writeln();
    }

    sb.writeln('## 7. ${tr('Logs Recentes do Servidor (PC)')}');
    sb.writeln();
    if (!input.includePcServerLogs) {
      sb.writeln('_${tr('Logs do servidor omitidos pelo usuário.')}_');
    } else if (input.pcServerLogs != null) {
      final logs = input.pcServerLogs!;
      final truncatedSuffix = logs.truncated ? ' · ${tr('truncado')}' : '';
      sb.writeln(
        '- **${tr('Origem:')}** `${logs.source}` (${logs.entries.length}/${logs.totalMatched}$truncatedSuffix)',
      );
      sb.writeln();
      if (logs.entries.isEmpty) {
        sb.writeln('_${tr('Nenhuma entrada de log registrada.')}_');
      } else {
        for (final entry in logs.entries) {
          final ts = (entry.timestamp != null && entry.timestamp!.isNotEmpty)
              ? '`${entry.timestamp}` '
              : '';
          final loggerStr = (entry.logger != null && entry.logger!.isNotEmpty)
              ? ' `${_cleanText(entry.logger!, sanitize: sanitize)}`'
              : '';
          final msg = _cleanText(entry.message, sanitize: sanitize);
          sb.writeln('- $ts[${entry.level.toUpperCase()}]$loggerStr: $msg');
          if (entry.exception != null && entry.exception!.isNotEmpty) {
            final exLine = _cleanText(
              entry.exception!,
              sanitize: sanitize,
            ).split(RegExp(r'\r?\n')).first;
            sb.writeln('  - Exception: `$exLine`');
          }
        }
      }
    } else {
      final reason = input.pcDiagnosticsUnavailableReason;
      if (reason != null && reason.isNotEmpty) {
        sb.writeln(
          '_${tr('Logs do servidor indisponíveis ({reason}).', {'reason': _cleanText(reason, sanitize: sanitize)})}_',
        );
      } else {
        sb.writeln(
          '_${tr('Logs do servidor indisponíveis (Bridge offline ou versão anterior).')}_',
        );
      }
    }
    sb.writeln();

    sb.writeln('---');
    sb.writeln(
      '_${tr('Relatório gerado pelo Command Mobile v0.2.0 · 100% IA-Independente')}_',
    );

    return sb.toString();
  }
}
