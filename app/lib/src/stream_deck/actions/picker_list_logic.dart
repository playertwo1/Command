/// Pure accent-insensitive normalization and keyboard cursor helpers shared
/// across searchable picker dialogs.
class PickerListLogic {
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

  static final _combiningMarks = RegExp(r'[\u0300-\u036f]');

  /// Normalizes [value] for accent- and case-insensitive substring matching.
  static String normalize(String value) => value
      .toLowerCase()
      .replaceAllMapped(_accentPattern, (match) => _accentMap[match.group(0)]!)
      .replaceAll(_combiningMarks, '');

  /// Moves a 0-based selection cursor by [delta] within `[0, count - 1]`.
  static int moveCursor(int current, int delta, int count) =>
      count <= 0 ? 0 : (current + delta).clamp(0, count - 1).toInt();
}
