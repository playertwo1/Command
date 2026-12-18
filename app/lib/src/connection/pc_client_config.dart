import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';

/// Configures an existing [CommandClient] for [pc], using pinned HTTPS with
/// `Authorization: Bearer <controlCredential>` whenever pinned credentials exist.
void configureCommandClientForPc(CommandClient client, SavedPc pc) {
  if (pc.hasPinnedControl) {
    client.configurePinnedHttps(
      baseUrl: pc.baseUrl,
      bearerToken: pc.controlCredential!,
      certificatePin: pc.controlCertificatePin!,
    );
  } else {
    client.setBaseUrl(pc.baseUrl);
    client.setCertificatePin(null);
    client.setBearerToken(null);
    client.setApiKey(pc.apiKey);
  }
}

/// Creates a new [CommandClient] configured for [pc].
CommandClient createCommandClientForPc(SavedPc pc) {
  final client = CommandClient(baseUrl: pc.baseUrl);
  configureCommandClientForPc(client, pc);
  return client;
}
