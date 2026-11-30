import 'action_schema.dart';

/// Pure picker rules, shared by the dialog and its regression tests.
class InstalledAppPickerLogic {
  static const _accentGroups = <String, String>{
    'a': 'àáâãäåāăąǎ',
    'c': 'çćĉċč',
    'd': 'ďđ',
    'e': 'èéêëēĕėęě',
    'g': 'ĝğġģ',
    'h': 'ĥħ',
    'i': 'ìíîïĩīĭįǐ',
    'j': 'ĵ',
    'k': 'ķ',
    'l': 'ĺļľŀł',
    'n': 'ñńņň',
    'o': 'òóôõöōŏőǒ',
    'r': 'ŕŗř',
    's': 'śŝşš',
    't': 'ţťŧ',
    'u': 'ùúûüũūŭůűųǔ',
    'w': 'ŵ',
    'y': 'ýÿŷ',
    'z': 'źżž',
    'ae': 'æ',
    'oe': 'œ',
    'ss': 'ß',
  };
  static final _accentMap = <String, String>{
    for (final group in _accentGroups.entries)
      for (final letter in group.value.split('')) letter: group.key,
  };
  static final _accentPattern = RegExp('[${_accentMap.keys.join()}]');

  static String normalize(String value) => value.toLowerCase().replaceAllMapped(
    _accentPattern,
    (match) => _accentMap[match.group(0)]!,
  );

  static List<FieldOption> search(Iterable<FieldOption> apps, String query) {
    final q = normalize(query.trim());
    final matches = apps
        .where((app) => normalize(app.label).contains(q))
        .toList();
    int rank(String value) =>
        value == q ? 0 : (q.isNotEmpty && value.startsWith(q) ? 1 : 2);
    matches.sort((a, b) {
      final aa = normalize(a.label), bb = normalize(b.label);
      final byRank = rank(aa).compareTo(rank(bb));
      if (byRank != 0) return byRank;
      final byName = aa.compareTo(bb);
      return byName != 0 ? byName : a.value.compareTo(b.value);
    });
    return matches;
  }

  static Map<String, List<FieldOption>> groups(
    List<FieldOption> results,
    Set<String> favorites,
    List<String> recents, {
    required String favoritesTitle,
    required String recentTitle,
    required String allTitle,
  }) {
    final unique = <String, FieldOption>{};
    for (final app in results) {
      unique.putIfAbsent(app.value, () => app);
    }
    final apps = unique.values.toList();
    final favoriteApps = apps
        .where((a) => favorites.contains(a.value))
        .toList();
    final recentApps = apps
        .where((a) => recents.contains(a.value) && !favorites.contains(a.value))
        .toList();
    final otherApps = apps
        .where(
          (a) => !favorites.contains(a.value) && !recents.contains(a.value),
        )
        .toList();
    return {
      if (favoriteApps.isNotEmpty) favoritesTitle: favoriteApps,
      if (recentApps.isNotEmpty) recentTitle: recentApps,
      if (otherApps.isNotEmpty) allTitle: otherApps,
    };
  }

  static int moveCursor(int current, int delta, int count) =>
      count <= 0 ? 0 : (current + delta).clamp(0, count - 1).toInt();
}
