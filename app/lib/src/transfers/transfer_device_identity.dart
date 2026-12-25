import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// SharedPreferences key for the persisted client streaming transfer device ID.
const String kTransferDeviceIdPrefsKey = 'transfer_device_id';

final RegExp _hyphenatedGuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

const String _zeroGuid = '00000000-0000-0000-0000-000000000000';

/// Returns true when [value] is a valid, non-zero hyphenated GUID ("D" format)
/// accepted by CommandPC's `Guid.TryParseExact(..., "D", ...)`.
bool isValidNonZeroHyphenatedGuid(String? value) {
  if (value == null) return false;
  final trimmed = value.trim();
  if (trimmed.length != 36 || trimmed == _zeroGuid) return false;
  return _hyphenatedGuidPattern.hasMatch(trimmed);
}

/// Reads the persisted UUID v4 transfer device ID from [SharedPreferences],
/// regenerating and persisting a fresh UUID v4 if missing or malformed.
/// Falls back to an in-memory UUID v4 when preferences are unavailable.
Future<String> getOrCreateTransferDeviceId({String? inMemoryFallback}) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(kTransferDeviceIdPrefsKey)?.trim();
    if (isValidNonZeroHyphenatedGuid(existing)) {
      return existing!;
    }
    final created = const Uuid().v4();
    await prefs.setString(kTransferDeviceIdPrefsKey, created);
    return created;
  } catch (_) {
    if (isValidNonZeroHyphenatedGuid(inMemoryFallback)) {
      return inMemoryFallback!.trim();
    }
    return const Uuid().v4();
  }
}
