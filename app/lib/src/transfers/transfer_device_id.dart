import 'package:command/core/core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Chave em [SharedPreferences] para o identificador persistido do dispositivo
/// usado no cabeçalho `X-Device-Id` das sessões de upload por streaming.
const String transferDeviceIdPrefsKey = 'transfer_device_id';

/// Lê ou gera um UUID v4 persistido em [SharedPreferences] para o cabeçalho
/// `X-Device-Id` exigido por `/api/transfers/upload/session`.
///
/// Se o valor salvo estiver ausente ou não for um GUID hifenizado válido,
/// um novo UUID v4 é gerado e persistido.
Future<String> getOrCreateTransferDeviceId({
  SharedPreferences? preferences,
  Uuid uuid = const Uuid(),
}) async {
  final prefs = preferences ?? await SharedPreferences.getInstance();
  final existing = prefs.getString(transferDeviceIdPrefsKey);
  if (existing != null &&
      TransferUploadCoordinator.isValidStreamGuid(existing)) {
    return existing;
  }
  final generated = uuid.v4();
  await prefs.setString(transferDeviceIdPrefsKey, generated);
  return generated;
}
