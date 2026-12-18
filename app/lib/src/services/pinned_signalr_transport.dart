import 'package:command/core/command_client/pinned_tls_client.dart';
import 'package:logging/logging.dart';
import 'package:signalr_netcore/signalr_client.dart';

import 'pinned_signalr_transport_stub.dart'
    if (dart.library.io) 'pinned_signalr_transport_io.dart'
    as impl;

/// Creates SignalR [HttpConnectionOptions] backed by a pinned TLS HTTP client
/// (for `/deckHub/negotiate`) and a pinned TLS WebSocket transport (for `wss://`).
/// Returns `null` on platforms without `dart:io` (web).
HttpConnectionOptions? createPinnedSignalROptions(
  PinnedTlsConfig config, {
  AccessTokenFactory? accessTokenFactory,
  Logger? logger,
}) => impl.createPinnedSignalROptions(
  config,
  accessTokenFactory: accessTokenFactory,
  logger: logger,
);
