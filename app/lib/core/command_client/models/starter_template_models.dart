class StarterTemplateButtonPreview {
  final String label;
  final String? iconName;
  final String? backgroundColor;
  final String? actionType;
  final String? dynamicType;

  const StarterTemplateButtonPreview({
    required this.label,
    this.iconName,
    this.backgroundColor,
    this.actionType,
    this.dynamicType,
  });

  factory StarterTemplateButtonPreview.fromJson(Map<String, dynamic> json) {
    return StarterTemplateButtonPreview(
      label: json['label'] as String? ?? '',
      iconName: json['iconName'] as String?,
      backgroundColor: json['backgroundColor'] as String?,
      actionType: json['actionType'] as String?,
      dynamicType: json['dynamicType'] as String?,
    );
  }
}

class StarterTemplateSummary {
  final String id;
  final String name;
  final String description;
  final String category;
  final String icon;
  final int rows;
  final int columns;
  final int buttonCount;
  final List<String> autoSwitchApps;
  final String? requiredIntegration;
  final List<StarterTemplateButtonPreview> previewButtons;

  const StarterTemplateSummary({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.icon,
    required this.rows,
    required this.columns,
    required this.buttonCount,
    this.autoSwitchApps = const [],
    this.requiredIntegration,
    required this.previewButtons,
  });

  factory StarterTemplateSummary.fromJson(Map<String, dynamic> json) {
    final rawButtons = json['previewButtons'] as List? ?? const [];
    final rawAutoSwitch = json['autoSwitchApps'] as List? ?? const [];
    final rawIntegration = json['requiredIntegration'] as String?;
    return StarterTemplateSummary(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      category: json['category'] as String? ?? '',
      icon: json['icon'] as String? ?? 'extension',
      rows: (json['rows'] as num?)?.toInt() ?? 3,
      columns: (json['columns'] as num?)?.toInt() ?? 4,
      buttonCount: (json['buttonCount'] as num?)?.toInt() ?? rawButtons.length,
      autoSwitchApps: rawAutoSwitch
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      requiredIntegration:
          rawIntegration != null && rawIntegration.trim().isNotEmpty
          ? rawIntegration.trim()
          : null,
      previewButtons: rawButtons
          .whereType<Map>()
          .map(
            (m) => StarterTemplateButtonPreview.fromJson(
              Map<String, dynamic>.from(m),
            ),
          )
          .toList(),
    );
  }
}

class SkippedImportItem {
  final String profileName;
  final String buttonLabel;
  final String actionType;
  final String reason;

  const SkippedImportItem({
    required this.profileName,
    required this.buttonLabel,
    required this.actionType,
    required this.reason,
  });

  factory SkippedImportItem.fromJson(Map<String, dynamic> json) {
    return SkippedImportItem(
      profileName: (json['profileName'] ?? json['ProfileName'] ?? '')
          .toString(),
      buttonLabel: (json['buttonLabel'] ?? json['ButtonLabel'] ?? '')
          .toString(),
      actionType: (json['actionType'] ?? json['ActionType'] ?? '').toString(),
      reason: (json['reason'] ?? json['Reason'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'profileName': profileName,
      'buttonLabel': buttonLabel,
      'actionType': actionType,
      'reason': reason,
    };
  }
}

class BackupImportResult {
  final int imported;
  final String format;
  final int convertedButtons;
  final int strippedPrivileged;
  final List<SkippedImportItem> skippedActions;
  final String? safetySnapshotId;

  const BackupImportResult({
    required this.imported,
    this.format = 'command',
    this.convertedButtons = 0,
    this.strippedPrivileged = 0,
    this.skippedActions = const [],
    this.safetySnapshotId,
  });

  factory BackupImportResult.fromJson(Map<String, dynamic> json) {
    final rawSkipped = json['skippedActions'] as List? ?? const [];
    final rawSafetyId = json['safetySnapshotId'] ?? json['SafetySnapshotId'];
    return BackupImportResult(
      imported: (json['imported'] as num?)?.toInt() ?? 0,
      format: json['format'] as String? ?? 'command',
      convertedButtons: (json['convertedButtons'] as num?)?.toInt() ?? 0,
      strippedPrivileged: (json['strippedPrivileged'] as num?)?.toInt() ?? 0,
      skippedActions: rawSkipped
          .whereType<Map>()
          .map((m) => SkippedImportItem.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      safetySnapshotId:
          rawSafetyId != null && rawSafetyId.toString().trim().isNotEmpty
          ? rawSafetyId.toString().trim()
          : null,
    );
  }
}

class PrivilegedImportBlockedException implements Exception {
  final String message;
  final bool canStripPrivileged;
  final int privilegedCount;
  final int safeButtonCount;
  final List<String> privilegedButtons;

  const PrivilegedImportBlockedException({
    required this.message,
    required this.canStripPrivileged,
    required this.privilegedCount,
    required this.safeButtonCount,
    required this.privilegedButtons,
  });

  @override
  String toString() => message;
}
