import 'package:command/src/config/control_pairing_credential.dart';
import 'package:command/src/config/pairing_flow.dart';
import 'package:command/src/config/qr_scan_page.dart';
import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/welcome/welcome_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Widget app({WelcomePage? page}) => MaterialApp(
    routes: {
      '/': (_) => page ?? const WelcomePage(),
      '/config': (_) => const Scaffold(body: Text('tela de pareamento')),
      '/home': (_) => const Scaffold(body: Text('tela inicial')),
    },
  );

  testWidgets('mostra o endereço do site para digitar no PC', (tester) async {
    await tester.pumpWidget(app());

    expect(find.text(Constants.siteDisplay), findsOneWidget);
    expect(find.text('Enviar link'), findsOneWidget);
  });

  testWidgets('no primeiro uso, "parear" abre diretamente o scanner de QR', (
    tester,
  ) async {
    await tester.pumpWidget(app());

    await tester.ensureVisible(find.text('Já instalei no PC: parear'));
    await tester.tap(find.text('Já instalei no PC: parear'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(QrScanPage), findsOneWidget);
    expect(find.text('tela de pareamento'), findsNothing);
  });

  testWidgets(
    'no primeiro uso mobile, oculta link de IP manual e mantém pareamento por QR como ação principal',
    (tester) async {
      await tester.pumpWidget(app());

      expect(find.text('Configurar IP manualmente'), findsNothing);
      expect(find.text('Voltar'), findsNothing);
      expect(find.byType(BackButton), findsNothing);
      expect(find.text('Já instalei no PC: parear'), findsOneWidget);
      expect(find.text('Ver o site neste celular'), findsOneWidget);
    },
  );

  testWidgets('aberta pela configuração, oculta IP manual e permite voltar', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const WelcomePage())),
              child: const Text('configuração'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('configuração'));
    await tester.pumpAndSettle();
    expect(find.text('Configurar IP manualmente'), findsNothing);
    expect(find.byType(BackButton), findsOneWidget);

    await tester.ensureVisible(find.text('Voltar'));
    await tester.tap(find.text('Voltar'));
    await tester.pumpAndSettle();

    expect(find.text('configuração'), findsOneWidget);
    expect(find.byType(WelcomePage), findsNothing);
  });

  testWidgets('escanear QR unificado a partir do WelcomePage navega para /home', (
    tester,
  ) async {
    final pin = List.filled(64, 'c').join();
    final unifiedQr =
        'command://control-pair?ip=192.168.1.50&httpPort=4787&port=4788&ticket=Ticket_12345678901234567890&pin=$pin';

    await tester.pumpWidget(
      app(
        page: WelcomePage(
          scanQr: (_) async => unifiedQr,
          pairingFlow: PairingFlow(
            exchangeTicket: (_) async => const ControlPairingCredential(
              deviceId: '11111111-2222-3333-4444-555555555555',
              credential: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
              apiKey: 'unified-api-key-001',
            ),
            fetchName: (_) async {},
            applyConnection: (_, __, {certificatePin}) async {},
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.text('Já instalei no PC: parear'));
    await tester.tap(find.text('Já instalei no PC: parear'));
    await tester.pumpAndSettle();

    expect(find.text('tela inicial'), findsOneWidget);
    final pcs = await PcStore.load();
    expect(pcs, hasLength(1));
    expect(pcs.single.apiKey, 'unified-api-key-001');
    expect(pcs.single.controlDeviceId, '11111111-2222-3333-4444-555555555555');
    expect(pcs.single.controlCertificatePin, pin);
    expect(
      pcs.single.controlCredential,
      'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
    );
  });

  test('o link do site aponta para a versão em português', () {
    expect(Constants.siteUrl, startsWith('https://${Constants.siteDisplay}/'));
    expect(Constants.siteUrl, contains('lang=pt'));
  });
}
