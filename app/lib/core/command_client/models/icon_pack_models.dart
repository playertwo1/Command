class IconPackSummary {
  final String id;
  final String name;
  final String? author;
  final String? version;
  final String? description;
  final String sourceFormat;
  final DateTime? importedAtUtc;
  final int iconCount;
  final bool isPersonal;

  const IconPackSummary({
    required this.id,
    required this.name,
    this.author,
    this.version,
    this.description,
    this.sourceFormat = 'zip',
    this.importedAtUtc,
    this.iconCount = 0,
    this.isPersonal = false,
  });

  factory IconPackSummary.fromJson(Map<String, dynamic> json) =>
      IconPackSummary(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        author: json['author']?.toString(),
        version: json['version']?.toString(),
        description: json['description']?.toString(),
        sourceFormat: (json['sourceFormat'] ?? 'zip').toString(),
        importedAtUtc: json['importedAtUtc'] != null
            ? DateTime.tryParse(json['importedAtUtc'].toString())
            : null,
        iconCount: (json['iconCount'] as num?)?.toInt() ?? 0,
        isPersonal: json['isPersonal'] == true,
      );
}

class IconPackIcon {
  final String packId;
  final String packName;
  final String iconId;
  final String name;
  final String contentType;
  final List<String> tags;
  final int sizeBytes;
  final String assetUrl;

  const IconPackIcon({
    required this.packId,
    required this.packName,
    required this.iconId,
    required this.name,
    this.contentType = 'image/png',
    this.tags = const [],
    this.sizeBytes = 0,
    this.assetUrl = '',
  });

  String get cacheKey => '$packId/$iconId';

  factory IconPackIcon.fromJson(Map<String, dynamic> json) => IconPackIcon(
        packId: (json['packId'] ?? '').toString(),
        packName: (json['packName'] ?? '').toString(),
        iconId: (json['iconId'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        contentType: (json['contentType'] ?? 'image/png').toString(),
        tags: (json['tags'] as List?)
                ?.map((e) => e.toString())
                .where((e) => e.isNotEmpty)
                .toList() ??
            const [],
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        assetUrl: (json['assetUrl'] ?? '').toString(),
      );
}

class IconPackDetail {
  final String id;
  final String name;
  final String? author;
  final String? version;
  final String? description;
  final String sourceFormat;
  final DateTime? importedAtUtc;
  final int iconCount;
  final bool isPersonal;
  final List<IconPackIcon> icons;

  const IconPackDetail({
    required this.id,
    required this.name,
    this.author,
    this.version,
    this.description,
    this.sourceFormat = 'zip',
    this.importedAtUtc,
    this.iconCount = 0,
    this.isPersonal = false,
    this.icons = const [],
  });

  factory IconPackDetail.fromJson(Map<String, dynamic> json) => IconPackDetail(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        author: json['author']?.toString(),
        version: json['version']?.toString(),
        description: json['description']?.toString(),
        sourceFormat: (json['sourceFormat'] ?? 'zip').toString(),
        importedAtUtc: json['importedAtUtc'] != null
            ? DateTime.tryParse(json['importedAtUtc'].toString())
            : null,
        iconCount: (json['iconCount'] as num?)?.toInt() ?? 0,
        isPersonal: json['isPersonal'] == true,
        icons: (json['icons'] as List?)
                ?.whereType<Map>()
                .map((e) => IconPackIcon.fromJson(Map<String, dynamic>.from(e)))
                .toList() ??
            const [],
      );
}

class IconPackSearchResult {
  final String query;
  final String? packId;
  final int total;
  final List<IconPackIcon> items;

  const IconPackSearchResult({
    this.query = '',
    this.packId,
    this.total = 0,
    this.items = const [],
  });

  factory IconPackSearchResult.fromJson(Map<String, dynamic> json) =>
      IconPackSearchResult(
        query: (json['query'] ?? '').toString(),
        packId: json['packId']?.toString(),
        total: (json['total'] as num?)?.toInt() ?? 0,
        items: (json['items'] as List?)
                ?.whereType<Map>()
                .map((e) => IconPackIcon.fromJson(Map<String, dynamic>.from(e)))
                .toList() ??
            const [],
      );
}
