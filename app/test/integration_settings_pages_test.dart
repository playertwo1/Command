import 'dart:async';
import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/config/account_integration_page.dart';
import 'package:command/src/config/discord_settings_page.dart';
import 'package:command/src/config/integration_settings_widgets.dart';
import 'package:command/src/config/obs_settings_page.dart';
import 'package:command/src/config/soundboard_settings_page.dart';
import 'package:command/src/config/tuya_settings_page.dart';
import 'package:command/src/home/friendly_pc_error.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

class _MockCommandClient extends Mock implements CommandClient {}

class _MockIntegrationsClient extends Mock implements IntegrationsClient {}

class _FakeAdapter implements HttpClientAdapter {
  final ResponseBody Function(RequestOptions options) handler;

  _FakeAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }
}

DioException _offlineError([String path = '/api/test']) => DioException(
  requestOptions: RequestOptions(path: path),
  type: DioExceptionType.connectionError,
);

DioException _httpError(
  int statusCode, {
  Object? data,
  String path = '/api/test',
}) {
  final req = RequestOptions(path: path);
  return DioException(
    requestOptions: req,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: req, statusCode: statusCode, data: data),
  );
}

Widget _app(Widget home) => MaterialApp(home: home);

Future<void> _clearSnackBars(WidgetTester tester) async {
  ScaffoldMessenger.of(tester.element(find.byType(Scaffold))).clearSnackBars();
  await tester.pumpAndSettle();
}

void main() {
  group('IntegrationsClient and SoundboardClient typed errors', () {
    test(
      'state getters preserve null/empty defaults and rethrow when throwOnError is true',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://pc.local'));
        dio.httpClientAdapter = _FakeAdapter(
          (options) => throw _offlineError(options.path),
        );
        final client = CommandClient(baseUrl: 'http://pc.local', dio: dio);

        expect(await client.getDiscordState(), isNull);
        expect(await client.getObsState(), isNull);
        expect(await client.getTuyaState(), isNull);
        expect(await client.getSoundDevices(), isEmpty);
        expect(await client.getSoundboardConfig(), isNull);

        await expectLater(
          client.getDiscordState(throwOnError: true),
          throwsA(isA<DioException>()),
        );
        await expectLater(
          client.getObsState(throwOnError: true),
          throwsA(isA<DioException>()),
        );
        await expectLater(
          client.getTuyaState(throwOnError: true),
          throwsA(isA<DioException>()),
        );
        await expectLater(
          client.getSoundDevices(throwOnError: true),
          throwsA(isA<DioException>()),
        );
        await expectLater(
          client.getSoundboardConfig(throwOnError: true),
          throwsA(isA<DioException>()),
        );
      },
    );

    test(
      'action methods preserve DioException for HTTP 410 backend error and network failures, and throw StateError for bare HTTP errors',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'http://pc.local'));
        dio.httpClientAdapter = _FakeAdapter((options) {
          if (options.path == '/api/tuya/pair/poll') {
            return ResponseBody.fromString(
              jsonEncode({'error': 'QR expirado — gere outro.'}),
              410,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (options.path == '/api/discord/connect') {
            return ResponseBody.fromString('', 502);
          }
          if (options.path == '/api/obs/connect') {
            throw _offlineError(options.path);
          }
          return ResponseBody.fromString('', 500);
        });
        final client = CommandClient(baseUrl: 'http://pc.local', dio: dio);

        try {
          await client.pollTuyaPairing();
          fail('Expected DioException');
        } catch (e) {
          expect(e, isA<DioException>());
          expect(friendlyPcError(e), 'QR expirado — gere outro.');
        }

        try {
          await client.connectDiscord();
          fail('Expected StateError');
        } catch (e) {
          expect(e, isA<StateError>());
          expect(
            friendlyPcError(e),
            tr('Falha ao conectar — o Discord está aberto no PC?'),
          );
          expect(friendlyPcError(e), isNot(contains('Exception:')));
        }

        try {
          await client.connectObs();
          fail('Expected DioException');
        } catch (e) {
          expect(e, isA<DioException>());
          expect(friendlyPcError(e), contains('O PC não respondeu'));
        }
      },
    );
  });

  group('TuyaSettingsPage', () {
    late SignalRService signalR;
    late _MockCommandClient client;

    setUp(() async {
      await GetIt.I.reset();
      signalR = SignalRService();
      client = _MockCommandClient();
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<CommandClient>(client);
    });

    tearDown(() async => GetIt.I.reset());

    testWidgets(
      'shows loading then retryable error SectionStateView when offline, and recovers on retry',
      (tester) async {
        final firstCall = Completer<Map<String, dynamic>?>();
        var calls = 0;
        when(() => client.getTuyaState(throwOnError: true)).thenAnswer((_) {
          calls++;
          if (calls == 1) return firstCall.future;
          return Future.value({
            'paired': false,
            'push': false,
            'devices': const [],
            'userCode': 'ABC123',
          });
        });

        await tester.pumpWidget(_app(const TuyaSettingsPage()));
        expect(
          tester.widget<SectionStateView>(find.byType(SectionStateView)).kind,
          SectionStateKind.loading,
        );

        firstCall.completeError(_offlineError('/api/tuya/state'));
        await tester.pumpAndSettle();

        expect(
          tester.widget<SectionStateView>(find.byType(SectionStateView)).kind,
          SectionStateKind.error,
        );
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);

        await tester.tap(find.text('Tentar novamente'));
        await tester.pumpAndSettle();

        expect(find.byType(SectionStateView), findsNothing);
        expect(find.byType(LabeledTextField), findsOneWidget);
        expect(find.text('ABC123'), findsOneWidget);
      },
    );

    testWidgets(
      'shows friendlyPcError SnackBars on pairing, polling (HTTP 410), refresh, and revoke failures',
      (tester) async {
        when(() => client.getTuyaState(throwOnError: true)).thenAnswer(
          (_) async => {
            'paired': false,
            'push': false,
            'devices': const [],
            'userCode': 'USER1',
          },
        );
        when(() => client.startTuyaPairing('USER1')).thenThrow(
          _httpError(
            500,
            data: {'error': 'Código inválido na Tuya'},
            path: '/api/tuya/pair/start',
          ),
        );

        await tester.pumpWidget(_app(const TuyaSettingsPage()));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Gerar QR'));
        await tester.pumpAndSettle();
        expect(find.text('Código inválido na Tuya'), findsOneWidget);
        expect(find.textContaining('Exception:'), findsNothing);
        await _clearSnackBars(tester);

        // Now succeed startTuyaPairing and fail pollTuyaPairing with HTTP 410.
        when(() => client.startTuyaPairing('USER1')).thenAnswer(
          (_) async => {'qrPng': 'not-base64', 'expiresInSeconds': 30},
        );
        when(() => client.pollTuyaPairing()).thenThrow(
          _httpError(
            410,
            data: {'error': 'QR expirado — gere outro.'},
            path: '/api/tuya/pair/poll',
          ),
        );

        await tester.tap(find.text('Gerar QR'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('QR expirado — gere outro.'), findsOneWidget);
        await _clearSnackBars(tester);

        // Paired state: test refresh and revoke failures.
        signalR.tuyaState.value = {
          'paired': true,
          'push': true,
          'devices': const [],
        };
        await tester.pumpAndSettle();

        when(
          () => client.refreshTuyaDevices(),
        ).thenThrow(_offlineError('/api/tuya/devices/refresh'));
        await tester.tap(find.byIcon(Icons.refresh));
        await tester.pumpAndSettle();
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);
        await _clearSnackBars(tester);

        when(
          () => client.revokeTuyaAccount(),
        ).thenThrow(StateError('Falha ao desvincular conta'));
        await tester.scrollUntilVisible(
          find.text('Desvincular conta'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Desvincular conta'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Desvincular'));
        await tester.pumpAndSettle();
        expect(find.text('Falha ao desvincular conta'), findsOneWidget);
        expect(find.textContaining('Exception:'), findsNothing);
      },
    );
  });

  group('DiscordSettingsPage', () {
    late SignalRService signalR;
    late _MockCommandClient client;

    setUp(() async {
      await GetIt.I.reset();
      signalR = SignalRService();
      client = _MockCommandClient();
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<CommandClient>(client);
    });

    tearDown(() async => GetIt.I.reset());

    testWidgets(
      'handles offline initial load with retry, uses LabeledTextField + IntegrationSecretField, and shows friendlyPcError on save/connect failure',
      (tester) async {
        var calls = 0;
        when(() => client.getDiscordState(throwOnError: true)).thenAnswer((_) {
          calls++;
          if (calls == 1) {
            return Future.error(_offlineError('/api/discord/state'));
          }
          return Future.value({
            'configured': false,
            'connected': false,
            'clientId': '123456',
          });
        });

        await tester.pumpWidget(_app(const DiscordSettingsPage()));
        await tester.pumpAndSettle();

        expect(
          tester.widget<SectionStateView>(find.byType(SectionStateView)).kind,
          SectionStateKind.error,
        );
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);

        await tester.tap(find.text('Tentar novamente'));
        await tester.pumpAndSettle();

        expect(find.byType(LabeledTextField), findsNWidgets(2));
        expect(find.byType(IntegrationSecretField), findsOneWidget);
        expect(find.byType(AccessibleIconButton), findsOneWidget);

        // Fill secret and trigger save failure.
        await tester.enterText(find.byType(TextField).last, 'my-secret');
        when(
          () => client.setDiscordConfig('123456', 'my-secret'),
        ).thenThrow(_offlineError('/api/discord/config'));

        await tester.scrollUntilVisible(
          find.text('Salvar credenciais'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Salvar credenciais'));
        await tester.pumpAndSettle();
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);
        await _clearSnackBars(tester);

        // Trigger connect failure with StateError.
        when(() => client.connectDiscord()).thenThrow(
          StateError('Falha ao conectar — o Discord está aberto no PC?'),
        );
        await tester.tap(find.text('Conectar'));
        await tester.pumpAndSettle();
        expect(
          find.text('Falha ao conectar — o Discord está aberto no PC?'),
          findsOneWidget,
        );
        expect(find.textContaining('Exception:'), findsNothing);
      },
    );
  });

  group('ObsSettingsPage', () {
    late SignalRService signalR;
    late _MockCommandClient client;

    setUp(() async {
      await GetIt.I.reset();
      signalR = SignalRService();
      client = _MockCommandClient();
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<CommandClient>(client);
    });

    tearDown(() async => GetIt.I.reset());

    testWidgets(
      'handles offline initial load with retry, uses LabeledTextField + IntegrationSecretField, and shows friendlyPcError on save/connect failure',
      (tester) async {
        var calls = 0;
        when(() => client.getObsState(throwOnError: true)).thenAnswer((_) {
          calls++;
          if (calls == 1) {
            return Future.error(_offlineError('/api/obs/state'));
          }
          return Future.value({'connected': false});
        });

        await tester.pumpWidget(_app(const ObsSettingsPage()));
        await tester.pumpAndSettle();

        expect(
          tester.widget<SectionStateView>(find.byType(SectionStateView)).kind,
          SectionStateKind.error,
        );
        await tester.tap(find.text('Tentar novamente'));
        await tester.pumpAndSettle();

        expect(find.byType(LabeledTextField), findsNWidgets(3));
        expect(find.byType(IntegrationSecretField), findsOneWidget);

        when(
          () => client.setObsConfig('localhost', 4455, null),
        ).thenThrow(_offlineError('/api/obs/config'));
        await tester.scrollUntilVisible(
          find.text('Salvar'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Salvar'));
        await tester.pumpAndSettle();
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);
        await _clearSnackBars(tester);

        when(() => client.connectObs()).thenThrow(
          StateError('Falha ao conectar no OBS (obs-websocket ativo?)'),
        );
        await tester.tap(find.text('Conectar'));
        await tester.pumpAndSettle();
        expect(
          find.text('Falha ao conectar no OBS (obs-websocket ativo?)'),
          findsOneWidget,
        );
        expect(find.textContaining('Exception:'), findsNothing);
      },
    );
  });

  group('SoundboardSettingsPage', () {
    late _MockCommandClient client;

    setUp(() async {
      await GetIt.I.reset();
      client = _MockCommandClient();
      GetIt.I.registerSingleton<CommandClient>(client);
    });

    tearDown(() async => GetIt.I.reset());

    testWidgets(
      'uses SectionStateView for loading/error/retry, LabeledDropdownFormField for devices, and shows friendlyPcError on save and stopSounds failures',
      (tester) async {
        final firstDevices = Completer<List<Map<String, String>>>();
        var calls = 0;
        when(() => client.getSoundDevices(throwOnError: true)).thenAnswer((_) {
          calls++;
          if (calls == 1) return firstDevices.future;
          return Future.value([
            {'id': 'cable-1', 'name': 'CABLE Input'},
          ]);
        });
        when(() => client.getSoundboardConfig(throwOnError: true)).thenAnswer(
          (_) async => {
            'cableDeviceId': 'cable-1',
            'monitorDeviceId': null,
            'monitorEnabled': false,
            'volume': 80,
          },
        );

        await tester.pumpWidget(_app(const SoundboardSettingsPage()));
        expect(
          tester.widget<SectionStateView>(find.byType(SectionStateView)).kind,
          SectionStateKind.loading,
        );

        firstDevices.completeError(_offlineError('/api/Soundboard/devices'));
        await tester.pumpAndSettle();

        expect(
          tester.widget<SectionStateView>(find.byType(SectionStateView)).kind,
          SectionStateKind.error,
        );
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);

        await tester.tap(find.text('Tentar novamente'));
        await tester.pumpAndSettle();

        expect(find.byType(SectionStateView), findsNothing);
        expect(find.byType(LabeledDropdownFormField<String?>), findsOneWidget);

        when(
          () => client.saveSoundboardConfig(
            cableDeviceId: any(named: 'cableDeviceId'),
            monitorDeviceId: any(named: 'monitorDeviceId'),
            monitorEnabled: any(named: 'monitorEnabled'),
            volume: any(named: 'volume'),
          ),
        ).thenThrow(_offlineError('/api/Soundboard/config'));

        await tester.scrollUntilVisible(
          find.text('Salvar'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Salvar'));
        await tester.pumpAndSettle();
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);
        await _clearSnackBars(tester);

        when(() => client.stopSounds()).thenThrow(
          _httpError(
            500,
            data: {'error': 'Falha ao parar áudio'},
            path: '/api/Soundboard/stop',
          ),
        );
        await tester.tap(find.text('Parar tudo'));
        await tester.pumpAndSettle();
        expect(find.text('Falha ao parar áudio'), findsOneWidget);
      },
    );
  });

  group('AccountIntegrationPage', () {
    late SignalRService signalR;
    late _MockCommandClient client;
    late _MockIntegrationsClient integrations;

    setUp(() async {
      await GetIt.I.reset();
      signalR = SignalRService();
      client = _MockCommandClient();
      integrations = _MockIntegrationsClient();
      when(() => client.integrations).thenReturn(integrations);
      GetIt.I.registerSingleton<SignalRService>(signalR);
      GetIt.I.registerSingleton<CommandClient>(client);
    });

    tearDown(() async => GetIt.I.reset());

    testWidgets(
      'handles offline initial load with retry, uses LabeledTextField + IntegrationSecretField, and shows friendlyPcError on connect and logout failures',
      (tester) async {
        var calls = 0;
        when(
          () => integrations.getAccountIntegration('homeassistant'),
        ).thenAnswer((_) {
          calls++;
          if (calls == 1) {
            return Future.error(
              _offlineError('/api/integrations/homeassistant'),
            );
          }
          return Future.value(
            const AccountIntegrationStatus(
              configured: true,
              connected: true,
              account: 'Casa',
              fields: {'url': 'http://ha.local:8123'},
            ),
          );
        });

        await tester.pumpWidget(
          _app(const AccountIntegrationPage(spec: homeAssistantSpec)),
        );
        await tester.pumpAndSettle();

        expect(
          tester.widget<SectionStateView>(find.byType(SectionStateView)).kind,
          SectionStateKind.error,
        );
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);

        await tester.tap(find.text('Tentar novamente'));
        await tester.pumpAndSettle();

        expect(find.byType(LabeledTextField), findsNWidgets(2));
        expect(find.byType(IntegrationSecretField), findsOneWidget);
        expect(find.byType(AccessibleIconButton), findsOneWidget);

        when(
          () =>
              integrations.configureAccountIntegration('homeassistant', any()),
        ).thenThrow(
          _httpError(
            400,
            data: {'error': 'Token inválido no Home Assistant'},
            path: '/api/integrations/homeassistant',
          ),
        );

        await tester.scrollUntilVisible(
          find.text('Conectar de novo'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Conectar de novo'));
        await tester.pumpAndSettle();
        expect(find.text('Token inválido no Home Assistant'), findsOneWidget);
        await _clearSnackBars(tester);

        when(
          () => integrations.logoutAccountIntegration('homeassistant'),
        ).thenThrow(_offlineError('/api/integrations/homeassistant'));
        await tester.tap(find.text('Desconectar'));
        await tester.pumpAndSettle();
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);
      },
    );
  });
}
