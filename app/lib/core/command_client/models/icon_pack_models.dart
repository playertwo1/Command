/// Models for host-managed icon pack libraries (`/api/icon-packs`).
class IconPackSummary {
  final String id;
  final String name;
  final String author;
  final int iconCount;
  final String? importedAtUtc;

  const IconPackSummary({
    required this.id,
    required this.name,
    required this.author,
    required this.iconCount,
    this.importedAtUtc,
  });

  factory IconPackSummary.fromJson(Map<String, dynamic> json) {
    return IconPackSummary(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      author: (json['author'] as String?) ?? '',
      iconCount: (json['iconCount'] as num?)?.toInt() ?? 0,
      importedAtUtc: json['importedAtUtc'] as String?,
    );
  }
}

class HostIconEntry {
  final String packId;
  final String packName;
  final String iconId;
  final String name;
  final List<String> tags;
  final String mimeType;

  const HostIconEntry({
    required this.packId,
    required this.packName,
    required this.iconId,
    required this.name,
    this.tags = const [],
    this.mimeType = 'image/png',
  });

  factory HostIconEntry.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    return HostIconEntry(
      packId: (json['packId'] as String?) ?? '',
      packName: (json['packName'] as String?) ?? '',
      iconId: (json['iconId'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      tags: rawTags is List
          ? rawTags.map((e) => e.toString()).toList()
          : const [],
      mimeType: (json['mimeType'] as String?) ?? 'image/png',
    );
  }
}
