import 'dart:async';

import 'package:command/core/core.dart';
import 'package:command/src/config/integrations_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeIntegrationsSubClient extends IntegrationsClient {
  final FakeIntegrationsClient _parent;

  _FakeIntegrationsSubClient(this._parent) : super(_parent.transport);

  @override
  Future<List<IntegrationSummary>> getIntegrations() async {
    _parent.getJsonCalls++;
    final raw = await _parent.onGetJson!('/api/integrations');
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => IntegrationSummary.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }
}

class FakeIntegrationsClient extends CommandClient {
  int getJsonCalls = 0;
  Future<dynamic> Function(String path)? onGetJson;

  FakeIntegrationsClient() : super(baseUrl: 'http://localhost:4787');

  late final IntegrationsClient _integrations = _FakeIntegrationsSubClient(
    this,
  );

  @override
  IntegrationsClient get integrations => _integrations;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'IntegrationsPage exibe indicador de carregamento durante _load',
    (tester) async {
      final completer = Completer<List<dynamic>>();
      final client = FakeIntegrationsClient()
        ..onGetJson = (_) => completer.future;

      await tester.pumpWidget(
        MaterialApp(home: IntegrationsPage(client: client)),
      );
      await tester.pump();

      expect(
        find.byKey(const Key('integrations_loading_indicator')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('integrations_error_banner')), findsNothing);

      completer.complete([
        {'name': 'obs', 'connected': true},
      ]);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('integrations_loading_indicator')),
        findsNothing,
      );
      expect(find.text('Conectado'), findsOneWidget);
    },
  );

  testWidgets(
    'IntegrationsPage ignora HTTP 404 para PCs legados sem exibir erro',
    (tester) async {
      final req = RequestOptions(path: '/api/integrations');
      final client = FakeIntegrationsClient()
        ..onGetJson = (_) async => throw DioException(
          requestOptions: req,
          response: Response(requestOptions: req, statusCode: 404),
          type: DioExceptionType.badResponse,
        );

      await tester.pumpWidget(
        MaterialApp(home: IntegrationsPage(client: client)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('integrations_loading_indicator')),
        findsNothing,
      );
      expect(find.byKey(const Key('integrations_error_banner')), findsNothing);
      expect(find.text('OBS Studio'), findsOneWidget);
    },
  );

  testWidgets(
    'IntegrationsPage exibe erro amigável com retry quando o PC não responde',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var shouldFail = true;
      final req = RequestOptions(path: '/api/integrations');
      final client = FakeIntegrationsClient()
        ..onGetJson = (_) async {
          if (shouldFail) {
            throw DioException(
              requestOptions: req,
              type: DioExceptionType.connectionError,
            );
          }
          return [
            {'name': 'discord', 'connected': true},
          ];
        };

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: IntegrationsPage(client: client),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('integrations_error_banner')),
        findsOneWidget,
      );
      expect(find.textContaining('O PC não respondeu'), findsOneWidget);
      expect(find.textContaining('DioException'), findsNothing);

      shouldFail = false;
      await tester.tap(find.byKey(const Key('btn_retry_integrations')));
      await tester.pumpAndSettle();

      expect(client.getJsonCalls, 2);
      expect(find.byKey(const Key('integrations_error_banner')), findsNothing);
      expect(find.text('Conectado'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
