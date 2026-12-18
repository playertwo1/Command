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
      'disks': stats?.disks
              .map((d) => {
                    'name': d.name,
                    'label': d.label,
                    'totalGb': d.totalGb,
                    'availableGb': d.availableGb,
                    'usagePercent': d.usagePercent,
                  })
              .toList() ??
          [],
      'services': const <Map<String, dynamic>>[],
      'topProcesses': {
        'byMemory': input.topProcesses?.byMemory
                .map((p) => {
                      'pid': p.pid,
                      'name': p.name,
                      'memoryMb': p.memoryMb,
                      'cpuPercent': p.cpuPercent,
                    })
                .toList() ??
            [],
        'byCpu': input.topProcesses?.byCpu
                .map((p) => {
                      'pid': p.pid,
                      'name': p.name,
                      'memoryMb': p.memoryMb,
                      'cpuPercent': p.cpuPercent,
                    })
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
    sb.writeln('- **${tr('Gerado em:')}** ${input.generatedAt.toIso8601String()}');
    sb.writeln('- **${tr('Computador:')}** ${pc?.name ?? tr('Desconhecido')}');
    sb.writeln('- **${tr('Endereço:')}** $pcHost:${pc?.port ?? "N/A"}');
    if (input.latencyMs != null) {
      final jitterStr = input.jitterMs != null ? ' (±${input.jitterMs} ms)' : '';
      sb.writeln('- **${tr('Latência RTT:')}** ${input.latencyMs} ms$jitterStr');
    }
    sb.writeln(
      '- **${tr('Modo:')}** ${sanitize ? tr('Sanitizado (Sem credenciais/IPs privados)') : tr('Completo')}',
    );
    sb.writeln();

    sb.writeln('## ${tr('1. Telemetria de Hardware')}');
    sb.writeln();
    sb.writeln('| ${tr('Métrica')} | ${tr('Valor')} |');
    sb.writeln('| :--- | :--- |');
    sb.writeln('| **${tr('CPU Uso')}** | ${stats != null ? "${stats.cpuUsage.toStringAsFixed(1)}%" : "N/A"} |');
    sb.writeln('| **${tr('CPU Temp')}** | ${stats?.cpuTempC != null ? "${stats!.cpuTempC!.toStringAsFixed(1)} °C" : "N/A"} |');
    sb.writeln('| **${tr('RAM Uso')}** | ${stats != null ? "${stats.ramUsedPercent.toStringAsFixed(1)}% (${stats.ramUsedGb.toStringAsFixed(1)} GB / ${stats.ramTotalGb.toStringAsFixed(1)} GB)" : "N/A"} |');
    sb.writeln('| **${tr('GPU Uso')}** | ${stats != null ? "${stats.gpuUsage.toStringAsFixed(1)}%" : "N/A"} |');
    sb.writeln('| **${tr('GPU Temp')}** | ${stats?.gpuTempC != null ? "${stats!.gpuTempC!.toStringAsFixed(1)} °C" : "N/A"} |');
    if (stats != null && stats.hasBattery) {
      sb.writeln('| **${tr('Bateria')}** | ${stats.batteryPercent ?? "N/A"}% (${stats.isCharging == true ? tr('Carregando') : tr('Bateria')}) |');
    }
    sb.writeln('| **${tr('Uptime')}** | ${stats?.formattedUptime ?? "N/A"} |');
    sb.writeln();

    sb.writeln('## ${tr('2. Armazenamento & Volumes')}');
    sb.writeln();
    if (stats != null && stats.disks.isNotEmpty) {
      sb.writeln('| ${tr('Unidade')} | ${tr('Nome')} | ${tr('Total (GB)')} | ${tr('Disponível (GB)')} | ${tr('Uso (%)')} |');
      sb.writeln('| :--- | :--- | :--- | :--- | :--- |');
      for (final disk in stats.disks) {
        sb.writeln('| `${disk.name}` | ${disk.label.isNotEmpty ? disk.label : "-"} | ${disk.totalGb.toStringAsFixed(1)} | ${disk.availableGb.toStringAsFixed(1)} | ${disk.usagePercent.toStringAsFixed(1)}% |');
      }
    } else {
      sb.writeln('_${tr('Nenhum disco detectado ou telemetria indisponível.')}_');
    }
    sb.writeln();

    sb.writeln('## ${tr('3. Top Processos em Execução')}');
    sb.writeln();
    final topMemory = input.topProcesses?.byMemory ?? [];
    if (topMemory.isNotEmpty) {
      sb.writeln('### ${tr('Por Memória (RAM)')}');
      sb.writeln('| PID | ${tr('Processo')} | ${tr('Memória (MB)')} | CPU (%) |');
      sb.writeln('| :--- | :--- | :--- | :--- |');
      for (final p in topMemory) {
        final cpuStr = p.cpuPercent != null ? '${p.cpuPercent!.toStringAsFixed(1)}%' : '-';
        sb.writeln('| `${p.pid}` | `${p.name}` | ${p.memoryMb.toStringAsFixed(1)} | $cpuStr |');
      }
      sb.writeln();
    }

    final topCpu = input.topProcesses?.byCpu ?? [];
    if (topCpu.isNotEmpty) {
      sb.writeln('### ${tr('Por Processador (CPU)')}');
      sb.writeln('| PID | ${tr('Processo')} | ${tr('Memória (MB)')} | CPU (%) |');
      sb.writeln('| :--- | :--- | :--- | :--- |');
      for (final p in topCpu) {
        final cpuStr = p.cpuPercent != null ? '${p.cpuPercent!.toStringAsFixed(1)}%' : '-';
        sb.writeln('| `${p.pid}` | `${p.name}` | ${p.memoryMb.toStringAsFixed(1)} | $cpuStr |');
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

    sb.writeln('---');
    sb.writeln('_${tr('Relatório gerado pelo Command Mobile v0.2.0 · 100% IA-Independente')}_');

    return sb.toString();
  }
}
