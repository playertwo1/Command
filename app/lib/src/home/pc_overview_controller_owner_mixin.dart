import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/widgets.dart';

import '../connection/pc_store.dart';
import '../connection/reconnection_fallback_service.dart';
import '../services/health_alert_service.dart';
import '../services/signalr_service.dart';
import 'pc_overview_controller.dart';

/// Shared [State] mixin for home screens that accept an optional external
/// [PcOverviewController] and otherwise create, initialize, and dispose an
/// owned instance.
mixin PcOverviewControllerOwnerMixin<T extends StatefulWidget> on State<T> {
  PcOverviewController? _ownedController;

  /// External controller injected by the widget, if any.
  PcOverviewController? get externalOverviewController;

  /// Optional overrides used when creating an owned [PcOverviewController].
  SignalRService? get overviewSignalRService => null;
  CommandClient? get overviewClient => null;
  CommandClient Function(SavedPc pc)? get overviewClientForPc => null;
  HealthAlertService? get overviewHealthAlertService => null;
  ReconnectionFallbackService? get overviewFallbackService => null;

  /// Whether the mixin should automatically call [PcOverviewController.initialize]
  /// on a newly created owned controller during [initState].
  ///
  /// Override to `false` when the state coordinates initialization itself
  /// (for example, awaiting `overviewController.initialize()` in an async hook).
  bool get autoInitializeOwnedController => true;

  /// The active [PcOverviewController] — either the externally provided
  /// instance or the owned instance created during [initState].
  PcOverviewController get overviewController =>
      externalOverviewController ?? _ownedController!;

  /// Whether this state owns (and will dispose) the active controller.
  bool get ownsOverviewController => _ownedController != null;

  /// Optional hook invoked during [initState] when an external controller was
  /// provided instead of creating an owned one.
  void onExternalOverviewControllerAttached(PcOverviewController controller) {}

  @override
  void initState() {
    super.initState();
    final external = externalOverviewController;
    if (external == null) {
      _ownedController = PcOverviewController(
        signalRServiceOverride: overviewSignalRService,
        clientOverride: overviewClient,
        clientForPc: overviewClientForPc,
        healthAlertService: overviewHealthAlertService,
        fallbackServiceOverride: overviewFallbackService,
      );
      if (autoInitializeOwnedController) {
        unawaited(_ownedController!.initialize());
      }
    } else {
      onExternalOverviewControllerAttached(external);
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    _ownedController = null;
    super.dispose();
  }
}
