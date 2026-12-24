import 'dart:async';
import 'dart:io';

import 'package:command/core/core.dart';
import 'package:command/src/home/audio_page.dart';
import 'package:command/src/home/home_controller.dart';
import 'package:command/src/home/home_page.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

class FakeAudioCommandClient extends CommandClient {
  int getOutputsCalls = 0;
  int getInputsCalls = 0;
  Future<List<MixerEntity>> Function()? onGetOutputs;
  Future<List<MixerEntity>> Function()? onGetInputs;
  Future<MixerMaster> Function(String id, MixerData data)? onSetOutput;

  FakeAudioCommandClient() : super(baseUrl: 'http://localhost:4787');

  @override
  Future<List<MixerEntity>> getOutputs() {
    getOutputsCalls++;
    return onGetOutputs != null ? onGetOutputs!() : Future.value([]);
  }

  @override
  Future<List<MixerEntity>> getInputs() {
    getInputsCalls++;
    return onGetInputs != null ? onGetInputs!() : Future.value([]);
  }

  @override
  Future<MixerMaster> setOutput(String id, MixerData data) {
    return onSetOutput != null
        ? onSetOutput!(id, data)
        : Future.value(
            MixerMaster(id: id, title: 'Device', volume: 50, mute: false),
          );
  }

  @override
  Future<List<MediaSession>> getMediaSessions({
    bool includeThumbnails = true,
  }) async => [];

  @override
  Future<List<DeckProfile>> getProfiles() async => [];

  @override
  Future<void> saveLayout(int rows, int columns) async {}
}

MixerEntity _device(String id, String title) => MixerEntity(
  id: id,
  volume: 50,
  mute: false,
  config: MixerConfig(),
  device: MixerMaster(id: id, title: title, volume: 50, mute: false),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HomeController loading, commandError separation, and retry', () {
    test('isLoading permanece true até outputs e inputs terminarem', () async {
      final outputsCompleter = Completer<List<MixerEntity>>();
      final inputsCompleter = Completer<List<MixerEntity>>();
      final client = FakeAudioCommandClient();
      client.onGetOutputs = () => outputsCompleter.future;
      client.onGetInputs = () => inputsCompleter.future;
      final signalR = SignalRService();
      final controller = HomeController(client: client, signalR: signalR);

      final f1 = controller.fetchOutputs();
      final f2 = controller.fetchInputs();
      expect(controller.isLoading.value, isTrue);

      outputsCompleter.complete([_device('out-1', 'Alto-falantes')]);
      await f1;
      // inputs ainda está em andamento
      expect(controller.isLoading.value, isTrue);

      inputsCompleter.complete([_device('in-1', 'Microfone')]);
      await f2;
      expect(controller.isLoading.value, isFalse);

      controller.dispose();
    });

    test(
      'erros de volume/mute vão para commandError e não sobrescrevem error',
      () async {
        final client = FakeAudioCommandClient()
          ..onSetOutput = (_, __) async =>
              throw const SocketException('Connection refused');
        final signalR = SignalRService();
        final controller = HomeController(client: client, signalR: signalR);

        expect(controller.error.value, isNull);
        expect(controller.commandError.value, isNull);

        await controller.setVolume('out-1', 75);
        expect(controller.error.value, isNull);
        expect(controller.commandError.value, contains('O PC não respondeu'));
        expect(
          controller.commandError.value,
          isNot(contains('SocketException')),
        );

        controller.clearCommandError();
        expect(controller.commandError.value, isNull);

        await controller.toggleMute('out-1', false);
        expect(controller.error.value, isNull);
        expect(controller.commandError.value, contains('O PC não respondeu'));

        controller.clearCommandError();
        await controller.setChannelVolume('out-1', 1, 50);
        expect(controller.error.value, isNull);
        expect(controller.commandError.value, contains('O PC não respondeu'));

        controller.clearCommandError();
        await controller.toggleChannelMute('out-1', 1, false);
        expect(controller.error.value, isNull);
        expect(controller.commandError.value, contains('O PC não respondeu'));

        controller.dispose();
      },
    );

    test('refreshAudio recarrega outputs e inputs', () async {
      final client = FakeAudioCommandClient();
      final signalR = SignalRService();
      final controller = HomeController(client: client, signalR: signalR);

      await controller.refreshAudio();
      expect(client.getOutputsCalls, 1);
      expect(client.getInputsCalls, 1);

      controller.dispose();
    });
  });

  group('AudioPage and HomePage error & loading UI', () {
    testWidgets(
      'AudioPage exibe commandError separadamente e permite dispensar',
      (tester) async {
        final client = FakeAudioCommandClient();
        final signalR = SignalRService();
        final controller = HomeController(client: client, signalR: signalR);
        controller.outputs.value = [_device('out-1', 'Headset')];
        controller.commandError.value =
            'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.';

        await tester.pumpWidget(
          MaterialApp(
            home: AudioPage(
              controller: controller,
              isFullscreen: false,
              onToggleFullscreen: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('audio_command_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('O PC não respondeu'), findsOneWidget);
        expect(find.byType(MaterialBanner), findsNothing);

        final dismissSize = tester.getSize(
          find.byKey(const Key('btn_dismiss_audio_command_error')),
        );
        expect(dismissSize.width, greaterThanOrEqualTo(24.0));
        expect(dismissSize.height, greaterThanOrEqualTo(24.0));

        await tester.tap(
          find.byKey(const Key('btn_dismiss_audio_command_error')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('audio_command_error_banner')),
          findsNothing,
        );
        controller.dispose();
      },
    );

    testWidgets(
      'btn_dismiss_audio_command_error keeps >= 24x24dp hit target without overflow in narrow and wide layouts',
      (tester) async {
        final client = FakeAudioCommandClient();
        final signalR = SignalRService();
        final controller = HomeController(client: client, signalR: signalR);
        controller.outputs.value = [_device('out-1', 'Headset')];
        controller.commandError.value =
            'O PC não respondeu. Confira se o Command está aberto nele e se os dois estão na mesma rede.';

        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          controller.dispose();
        });

        for (final viewport in const [Size(390, 844), Size(900, 600)]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            MaterialApp(
              home: AudioPage(
                controller: controller,
                isFullscreen: false,
                onToggleFullscreen: () {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final bannerRect = tester.getRect(
            find.byKey(const Key('audio_command_error_banner')),
          );
          final dismissBtn = find.byKey(
            const Key('btn_dismiss_audio_command_error'),
          );
          expect(dismissBtn, findsOneWidget);
          final dismissRect = tester.getRect(dismissBtn);
          expect(dismissRect.width, greaterThanOrEqualTo(24.0));
          expect(dismissRect.height, greaterThanOrEqualTo(24.0));
          expect(dismissRect.left, greaterThanOrEqualTo(bannerRect.left));
          expect(dismissRect.right, lessThanOrEqualTo(bannerRect.right));
          expect(dismissRect.top, greaterThanOrEqualTo(bannerRect.top));
          expect(dismissRect.bottom, lessThanOrEqualTo(bannerRect.bottom));
        }
      },
    );

    testWidgets(
      'HomePage considera inputs no isAudioLoading e retry atualiza outputs e inputs',
      (tester) async {
        await GetIt.I.reset();
        final client = FakeAudioCommandClient();
        final signalR = SignalRService();
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        addTearDown(GetIt.I.reset);

        final controller = HomeController(client: client, signalR: signalR);

        // outputs vazio, mas inputs preenchido e isLoading true -> não deve bloquear com spinner
        controller.isLoading.value = true;
        controller.outputs.value = [];
        controller.inputs.value = [_device('in-1', 'Microfone USB')];
        controller.error.value = 'connection error';

        await tester.pumpWidget(
          MaterialApp(home: HomePage(controller: controller)),
        );
        await tester.pump();

        // Navega para a aba Áudio (índice 2)
        await tester.tap(find.text('Áudio'));
        await tester.pumpAndSettle();

        expect(find.text('Microfone USB'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(MaterialBanner), findsOneWidget);

        await tester.tap(find.text('Tentar novamente'));
        await tester.pumpAndSettle();

        expect(client.getOutputsCalls, 1);
        expect(client.getInputsCalls, 1);

        controller.dispose();
      },
    );

    testWidgets(
      'HomePage exibe banner inline de certificado TLS e navega para /config ao tocar Refazer pareamento',
      (tester) async {
        await GetIt.I.reset();
        final client = FakeAudioCommandClient();
        final signalR = SignalRService();
        signalR.isCertMismatch.value = true;
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        addTearDown(GetIt.I.reset);

        final controller = HomeController(client: client, signalR: signalR);
        addTearDown(controller.dispose);

        var navigatedToConfig = false;
        await tester.pumpWidget(
          MaterialApp(
            routes: {
              '/config': (_) {
                navigatedToConfig = true;
                return const Scaffold(body: Text('Config Page'));
              },
            },
            home: HomePage(controller: controller, signalRService: signalR),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('tls_cert_mismatch_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('certificado TLS'), findsOneWidget);
        expect(
          find.byKey(const Key('btn_repair_tls_mismatch')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('btn_repair_tls_mismatch')));
        await tester.pumpAndSettle();

        expect(navigatedToConfig, isTrue);
        expect(find.text('Config Page'), findsOneWidget);
      },
    );

    testWidgets(
      'HomePage exibe banner inline quando controller.error reporta HandshakeException e oculta ao limpar',
      (tester) async {
        await GetIt.I.reset();
        final client = FakeAudioCommandClient();
        final signalR = SignalRService();
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        addTearDown(GetIt.I.reset);

        final controller = HomeController(client: client, signalR: signalR);
        addTearDown(controller.dispose);

        controller.error.value =
            'HandshakeException: Handshake error in client (CERTIFICATE_VERIFY_FAILED)';

        await tester.pumpWidget(
          MaterialApp(
            routes: {
              '/config': (_) => const Scaffold(body: Text('Config Page')),
            },
            home: HomePage(controller: controller, signalRService: signalR),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('tls_cert_mismatch_banner')),
          findsOneWidget,
        );
        expect(find.text('Refazer pareamento'), findsOneWidget);

        // Clearing error hides the inline TLS banner.
        controller.error.value = null;
        await tester.pump();

        expect(find.byKey(const Key('tls_cert_mismatch_banner')), findsNothing);
      },
    );

    testWidgets(
      'HomePage deduplicates SystemChrome.setEnabledSystemUIMode and marks TLS mismatch banner as live region',
      (tester) async {
        await GetIt.I.reset();
        final client = FakeAudioCommandClient();
        final signalR = SignalRService();
        GetIt.I.registerSingleton<CommandClient>(client);
        GetIt.I.registerSingleton<SignalRService>(signalR);
        addTearDown(GetIt.I.reset);

        final systemUiCalls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
                systemUiCalls.add(call.arguments.toString());
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final controller = HomeController(client: client, signalR: signalR);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: HomePage(controller: controller, signalRService: signalR),
          ),
        );
        await tester.pump();

        expect(systemUiCalls, hasLength(1));

        // Mutating audio outputs does not re-invoke SystemChrome
        controller.outputs.value = [_device('out-1', 'Headset')];
        await tester.pump();
        controller.outputs.value = [_device('out-2', 'Speakers')];
        await tester.pump();
        expect(systemUiCalls, hasLength(1));

        // Toggling fullscreen invokes SystemChrome once per actual transition
        controller.toggleFullscreen();
        await tester.pump();
        expect(systemUiCalls, hasLength(2));

        // TLS mismatch banner is wrapped in AccessibleStatusRegion (live region)
        controller.error.value = 'CERTIFICATE_VERIFY_FAILED';
        await tester.pump();
        expect(
          find.byKey(const Key('tls_cert_mismatch_banner')),
          findsOneWidget,
        );
        expect(
          find.ancestor(
            of: find.byKey(const Key('tls_cert_mismatch_banner')),
            matching: find.byType(AccessibleStatusRegion),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
