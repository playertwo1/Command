import 'package:command/core/command_client/models/json_parse_helpers.dart';

class MetricSample {
  final DateTime timestampUtc;
  final double cpu;
  final double ram;
  final double gpu;
  final double? cpuTempC;
  final double? gpuTempC;

  MetricSample({
    required this.timestampUtc,
    this.cpu = 0,
    this.ram = 0,
    this.gpu = 0,
    this.cpuTempC,
    this.gpuTempC,
  });

  factory MetricSample.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(dynamic val) {
      if (val is String) return DateTime.tryParse(val) ?? DateTime.now();
      return DateTime.now();
    }

    return MetricSample(
      timestampUtc: parseDate(json['timestampUtc'] ?? json['TimestampUtc']),
      cpu: parseJsonDouble(json['cpu'] ?? json['Cpu']),
      ram: parseJsonDouble(json['ram'] ?? json['Ram']),
      gpu: parseJsonDouble(json['gpu'] ?? json['Gpu']),
      cpuTempC: parseJsonNullableDouble(json['cpuTempC'] ?? json['CpuTempC']),
      gpuTempC: parseJsonNullableDouble(json['gpuTempC'] ?? json['GpuTempC']),
    );
  }
}

class DiskVolume {
  final String name;
  final String label;
  final double totalGb;
  final double availableGb;
  final double usagePercent;

  DiskVolume({
    this.name = '',
    this.label = '',
    this.totalGb = 0,
    this.availableGb = 0,
    this.usagePercent = 0,
  });

  factory DiskVolume.fromJson(Map<String, dynamic> json) {
    return DiskVolume(
      name: (json['name'] ?? json['Name'] ?? '').toString(),
      label: (json['label'] ?? json['Label'] ?? '').toString(),
      totalGb: parseJsonDouble(json['totalGB'] ?? json['TotalGB']),
      availableGb: parseJsonDouble(json['availableGB'] ?? json['AvailableGB']),
      usagePercent: parseJsonDouble(
        json['usagePercent'] ?? json['UsagePercent'],
      ),
    );
  }
}

class SystemStats {
  final double cpuUsage; // % (0-100)
  final double ramUsage; // % usada (0-100)
  final double ramTotal; // MB
  final double ramAvailable; // MB
  final double netUp; // KB/s
  final double netDown; // KB/s
  final double gpuUsage; // % (0-100)
  final double diskUsage; // % (0-100)
  final double diskTotalGb; // GB
  final double diskAvailableGb; // GB
  final int uptimeSeconds; // segundos

  // Telemetria v0.2: Térmica, Bateria e Multi-Disco
  final double? cpuTempC;
  final double? gpuTempC;
  final int? batteryPercent;
  final bool? isCharging;
  final bool hasBattery;
  final List<MetricSample> history;
  final List<DiskVolume> disks;

  SystemStats({
    this.cpuUsage = 0,
    this.ramUsage = 0,
    this.ramTotal = 0,
    this.ramAvailable = 0,
    this.netUp = 0,
    this.netDown = 0,
    this.gpuUsage = 0,
    this.diskUsage = 0,
    this.diskTotalGb = 0,
    this.diskAvailableGb = 0,
    this.uptimeSeconds = 0,
    this.cpuTempC,
    this.gpuTempC,
    this.batteryPercent,
    this.isCharging,
    this.hasBattery = false,
    this.history = const [],
    this.disks = const [],
  });

  /// % de RAM em uso (usa o valor do backend; se faltar, calcula de total/disponível).
  double get ramUsedPercent => ramUsage > 0
      ? ramUsage
      : (ramTotal > 0 ? (ramTotal - ramAvailable) / ramTotal * 100 : 0);
  double get ramUsedGb => (ramTotal - ramAvailable) / 1024.0;
  double get ramTotalGb => ramTotal / 1024.0;

  String get formattedUptime {
    if (uptimeSeconds <= 0) return '0m';
    final d = Duration(seconds: uptimeSeconds);
    final days = d.inDays;
    final hours = d.inHours % 24;
    final minutes = d.inMinutes % 60;
    if (days > 0) return '${days}d ${hours}h ${minutes}m';
    if (hours > 0) return '${hours}h ${minutes}m';
    return '${minutes}m';
  }

  SystemStats withHistory(List<MetricSample> history) {
    return SystemStats(
      cpuUsage: cpuUsage,
      ramUsage: ramUsage,
      ramTotal: ramTotal,
      ramAvailable: ramAvailable,
      netUp: netUp,
      netDown: netDown,
      gpuUsage: gpuUsage,
      diskUsage: diskUsage,
      diskTotalGb: diskTotalGb,
      diskAvailableGb: diskAvailableGb,
      uptimeSeconds: uptimeSeconds,
      cpuTempC: cpuTempC,
      gpuTempC: gpuTempC,
      batteryPercent: batteryPercent,
      isCharging: isCharging,
      hasBattery: hasBattery,
      history: history,
      disks: disks,
    );
  }

  factory SystemStats.fromJson(Map<String, dynamic> json) {
    int? parseNullableInt(dynamic val) {
      if (val == null) return null;
      if (val is int) return val;
      if (val is num) return val.toInt();
      if (val is String) return int.tryParse(val);
      return null;
    }

    bool? parseNullableBool(dynamic val) {
      if (val == null) return null;
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return null;
    }

    List<MetricSample> parseHistory(dynamic list) {
      if (list is List) {
        return list
            .whereType<Map<String, dynamic>>()
            .map(MetricSample.fromJson)
            .toList();
      }
      return const [];
    }

    List<DiskVolume> parseDisks(dynamic list) {
      if (list is List) {
        return list
            .whereType<Map<String, dynamic>>()
            .map(DiskVolume.fromJson)
            .toList();
      }
      return const [];
    }

    return SystemStats(
      cpuUsage: parseJsonDouble(json['cpuUsage'] ?? json['CpuUsage']),
      ramUsage: parseJsonDouble(json['ramUsage'] ?? json['RamUsage']),
      ramTotal: parseJsonDouble(json['ramTotal'] ?? json['RamTotal']),
      ramAvailable: parseJsonDouble(
        json['ramAvailable'] ?? json['RamAvailable'],
      ),
      netUp: parseJsonDouble(json['netUpKBps'] ?? json['NetUpKBps']),
      netDown: parseJsonDouble(json['netDownKBps'] ?? json['NetDownKBps']),
      gpuUsage: parseJsonDouble(json['gpuUsage'] ?? json['GpuUsage']),
      diskUsage: parseJsonDouble(json['diskUsage'] ?? json['DiskUsage']),
      diskTotalGb: parseJsonDouble(json['diskTotalGB'] ?? json['DiskTotalGB']),
      diskAvailableGb: parseJsonDouble(
        json['diskAvailableGB'] ?? json['DiskAvailableGB'],
      ),
      uptimeSeconds: parseJsonInt(
        json['uptimeSeconds'] ?? json['UptimeSeconds'],
      ),
      cpuTempC: parseJsonNullableDouble(json['cpuTempC'] ?? json['CpuTempC']),
      gpuTempC: parseJsonNullableDouble(json['gpuTempC'] ?? json['GpuTempC']),
      batteryPercent: parseNullableInt(
        json['batteryPercent'] ?? json['BatteryPercent'],
      ),
      isCharging: parseNullableBool(json['isCharging'] ?? json['IsCharging']),
      hasBattery: json['hasBattery'] == true || json['HasBattery'] == true,
      history: parseHistory(json['history'] ?? json['History']),
      disks: parseDisks(json['disks'] ?? json['Disks']),
    );
  }
}
