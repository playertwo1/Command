import 'action_schema.dart';
import 'picker_list_logic.dart';

/// Pure picker rules, shared by the dialog and its regression tests.
class InstalledAppPickerLogic {
  static String normalize(String value) => PickerListLogic.normalize(value);

  static String displayName(String label) {
    final sep = label.indexOf(' — ');
    return sep > 0 ? label.substring(0, sep) : label;
  }

  static List<FieldOption> search(Iterable<FieldOption> apps, String query) {
    final unique = <String, FieldOption>{};
    for (final app in apps) {
      unique.putIfAbsent(app.value, () => app);
    }
    final q = normalize(query.trim());
    final matches = q.isEmpty
        ? unique.values.toList()
        : unique.values
              .where((app) => normalize(app.label).contains(q))
              .toList();
    int rank(FieldOption app) {
      if (q.isEmpty) return 0;
      final primary = normalize(displayName(app.label));
      if (primary == q) return 0;
      if (primary.startsWith(q)) return 1;
      if (primary.contains(q)) return 2;
      return 3;
    }

    matches.sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      final pa = normalize(displayName(a.label));
      final pb = normalize(displayName(b.label));
      final byPrimary = pa.compareTo(pb);
      if (byPrimary != 0) return byPrimary;
      final fa = normalize(a.label), fb = normalize(b.label);
      final byFull = fa.compareTo(fb);
      if (byFull != 0) return byFull;
      final byCase = a.label.toLowerCase().compareTo(b.label.toLowerCase());
      return byCase != 0 ? byCase : a.value.compareTo(b.value);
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
    final recentApps = <FieldOption>[];
    final seenRecents = <String>{};
    for (final id in recents) {
      if (favorites.contains(id) || !seenRecents.add(id)) continue;
      final match = unique[id];
      if (match != null) recentApps.add(match);
    }
    final otherApps = apps
        .where(
          (a) => !favorites.contains(a.value) && !seenRecents.contains(a.value),
        )
        .toList();
    return {
      if (favoriteApps.isNotEmpty) favoritesTitle: favoriteApps,
      if (recentApps.isNotEmpty) recentTitle: recentApps,
      if (otherApps.isNotEmpty) allTitle: otherApps,
    };
  }

  static int moveCursor(int current, int delta, int count) =>
      PickerListLogic.moveCursor(current, delta, count);
}
