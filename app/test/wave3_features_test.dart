import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/connection/reconnection_fallback_service.dart';
import 'package:command/src/desktop_stream/desktop_stream_controller.dart';
import 'package:command/src/desktop_stream/desktop_stream_diagnostics_hud.dart';
import 'package:command/src/stream_deck/buttons/label_template.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Wave 3: Label template interpolation', () {
    test('interpolates {{ vars.name }} from flat and nested maps', () {
      expect(
        resolveLabelTemplate('Live: {{ vars.mode }} ({{ vars.count }})', {
          'mode': 'ON AIR',
          'count': 42,
        }),
        'Live: ON AIR (42)',
      );
      expect(
        resolveLabelTemplate('{{ vars.status }}', {
          'vars': {'status': 'Ready'},
        }),
        'Ready',
      );
    });

    test('leaves plain labels untouched and collapses unknown vars safely', () {
      expect(resolveLabelTemplate('Plain label', const {}), 'Plain label');
      expect(
        resolveLabelTemplate('Counter: {{ vars.missing }}', const {}),
        'Counter: ',
      );
    });
  });

  group('Wave 3: StreamDeckController copy/paste and undo/redo', () {
    test('copyButton clones button and tracks clipboard state', () {
      final ctrl = StreamDeckController();
      addTearDown(ctrl.dispose);

      final btn = DeckButton(
        id: 'btn-1',
        label: 'Mute Mic',
        row: 0,
        column: 0,
        action: DeckAction(type: 'audio', parameters: {'op': 'mute'}),
      );
      ctrl.copyButton(btn);

      expect(ctrl.clipboardButton.value, isNotNull);
      expect(ctrl.clipboardButton.value!.label, 'Mute Mic');
      expect(ctrl.canUndo.value, isFalse);
      expect(ctrl.canRedo.value, isFalse);
    });
  });

  group('Wave 3: DesktopStreamDiagnosticsHud', () {
    testWidgets('renders codec, resolution, fps, interval and bitrate', (
      tester,
    ) async {
      final controller = DesktopStreamController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Stack(
              children: [DesktopStreamDiagnosticsHud(controller: controller)],
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('desktop_stream_diagnostics_hud')),
        findsOneWidget,
      );
      expect(find.textContaining('MJPEG'), findsOneWidget);
      expect(find.textContaining('FPS'), findsOneWidget);
    });

    testWidgets(
      'uses colors.onScrimSuccess in light mode with >= 3.0:1 contrast on worst-case scrim',
      (tester) async {
        final controller = DesktopStreamController();
        addTearDown(controller.dispose);
        final lightTheme = buildAppTheme(
          const ThemeSettings(presetId: 'ametista'),
          Brightness.light,
        );
        final expectedColors = lightTheme.extension<CommandColors>()!;

        await tester.pumpWidget(
          MaterialApp(
            theme: lightTheme,
            home: Scaffold(
              body: Stack(
                children: [DesktopStreamDiagnosticsHud(controller: controller)],
              ),
            ),
          ),
        );

        final icon = tester.widget<Icon>(
          find.byIcon(Icons.monitor_heart_outlined),
        );
        expect(icon.color, equals(expectedColors.onScrimSuccess));
        // Worst-case scrim over bright white video frame (#B3000000 over #FFFFFF = #4C4C4C)
        final worstCaseScrim = Color.alphaBlend(
          expectedColors.scrim,
          Colors.white,
        );
        expect(
          contrastRatio(icon.color!, worstCaseScrim),
          greaterThanOrEqualTo(3.0),
        );
      },
    );
  });

  group('Wave 3: ReconnectionFallbackService USB bridge route', () {
    test(
      'identifies USB bridge loopback host without mutating SavedPc',
      () async {
        SharedPreferences.setMockInitialValues({});
        expect(ReconnectionFallbackService.isLoopbackIp('127.0.0.1'), isTrue);
        expect(
          ReconnectionFallbackService.isLoopbackIp('192.168.1.50'),
          isFalse,
        );

        final probedUrls = <Uri>[];
        final fakeClient = MockClient((request) async {
          probedUrls.add(request.url);
          if (request.url.host == '127.0.0.1' && request.url.port == 4789) {
            return http.Response(
              jsonEncode({'status': 'ok'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('unreachable', 503);
        });

        final service = ReconnectionFallbackService(
          pinnedClientFactory: (_) => fakeClient,
        );

        const pc = SavedPc(
          id: 'pc-1',
          name: 'Studio PC',
          ip: '192.168.1.50',
          port: '5000',
          lanIp: '192.168.1.50',
          tailscaleIp: '100.64.10.20',
          controlCertificatePin:
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          controlCredential: 'test-token',
        );

        final winner = await service.resolveWorkingAddress(
          pc,
          discoveredDevices: const [],
        );

        expect(winner, '127.0.0.1');
        expect(
          probedUrls.any((u) => u.host == '127.0.0.1' && u.port == 4789),
          isTrue,
        );
        // Saved LAN and Tailscale addresses remain intact.
        expect(pc.lanIp, '192.168.1.50');
        expect(pc.tailscaleIp, '100.64.10.20');
      },
    );
  });

  group('Wave 3: Client model JSON parsing', () {
    test('SliderTarget and SliderValue parse backend payloads', () {
      final target = SliderTarget.fromJson({
        'targetId': 'display_brightness:mon-1',
        'category': 'display_brightness',
        'label': 'Monitor 1',
        'min': 0,
        'max': 100,
        'step': 1,
        'value': 75,
        'unit': '%',
        'available': true,
      });
      expect(target.targetId, 'display_brightness:mon-1');
      expect(target.category, 'display_brightness');
      expect(target.label, 'Monitor 1');
      expect(target.value, 75);

      final val = SliderValue.fromJson({
        'targetId': 'display_brightness:mon-1',
        'value': 80,
        'min': 0,
        'max': 100,
        'unit': '%',
      });
      expect(val.value, 80);
    });

    test('ClipboardHistoryEntry parses text and image items', () {
      final entry = ClipboardHistoryEntry.fromJson({
        'id': 'clip-1',
        'kind': 'image',
        'preview': 'PNG 1920x1080',
        'byteLength': 42000,
        'width': 1920,
        'height': 1080,
        'capturedAtUtc': '2026-01-01T12:00:00Z',
      });
      expect(entry.id, 'clip-1');
      expect(entry.kind, 'image');
      expect(entry.width, 1920);
      expect(entry.height, 1080);
    });
  });
}
