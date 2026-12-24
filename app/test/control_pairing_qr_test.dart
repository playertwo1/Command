import 'package:command/src/config/control_pairing_qr.dart';
import 'package:command/src/config/control_pairing_transport_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses the control-pair URI and normalizes the certificate pin', () {
    final uppercasePin = List.filled(64, 'A').join();
    final qr = ControlPairingQr.tryParse(
      'droiddeck://control-pair?ip=192.168.1.8&port=4788&ticket=Abc_123-def45678901234567890&pin=$uppercasePin',
    );

    expect(qr, isNotNull);
    expect(qr!.ip, '192.168.1.8');
    expect(qr.port, 4788);
    expect(qr.httpPort, 4787);
    expect(qr.ticket, 'Abc_123-def45678901234567890');
    expect(qr.pin, List.filled(64, 'a').join());
  });

  test('parses unified command://control-pair URI with explicit httpPort', () {
    final pin = List.filled(64, 'b').join();
    final qr = ControlPairingQr.tryParse(
      'command://control-pair?ip=192.168.1.42&httpPort=4787&port=4788&ticket=Abc_123-def45678901234567890&pin=$pin',
    );

    expect(qr, isNotNull);
    expect(qr!.ip, '192.168.1.42');
    expect(qr.httpPort, 4787);
    expect(qr.port, 4788);
    expect(qr.ticket, 'Abc_123-def45678901234567890');
    expect(qr.pin, pin);
    expect(qr.tailscaleIp, isNull);
  });

  test(
    'parses optional tsIp query parameter when in Tailscale 100.64.0.0/10 range',
    () {
      final pin = List.filled(64, 'c').join();
      final qr = ControlPairingQr.tryParse(
        'command://control-pair?ip=192.168.1.42&httpPort=4787&port=4788&ticket=Abc_123-def45678901234567890&pin=$pin&tsIp=100.88.12.34',
      );

      expect(qr, isNotNull);
      expect(qr!.ip, '192.168.1.42');
      expect(qr.tailscaleIp, '100.88.12.34');

      final nonTailscaleTsIp = ControlPairingQr.tryParse(
        'command://control-pair?ip=192.168.1.42&httpPort=4787&port=4788&ticket=Abc_123-def45678901234567890&pin=$pin&tsIp=192.168.1.99',
      );
      expect(nonTailscaleTsIp, isNotNull);
      expect(nonTailscaleTsIp!.tailscaleIp, isNull);
    },
  );

  test(
    'rejects wrong scheme, port, malformed pin, invalid httpPort and duplicate parameters',
    () {
      const ticket = 'Abc_123-def45678901234567890';
      const pin =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      expect(
        ControlPairingQr.tryParse(
          'http://control-pair?ip=192.168.1.8&port=4788&ticket=$ticket&pin=$pin',
        ),
        isNull,
      );
      expect(
        ControlPairingQr.tryParse(
          'droiddeck://control-pair?ip=192.168.1.8&port=4787&ticket=$ticket&pin=$pin',
        ),
        isNull,
      );
      expect(
        ControlPairingQr.tryParse(
          'command://control-pair?ip=192.168.1.8&httpPort=99999&port=4788&ticket=$ticket&pin=$pin',
        ),
        isNull,
      );
      expect(
        ControlPairingQr.tryParse(
          'droiddeck://control-pair?ip=192.168.1.8&port=4788&ticket=$ticket&pin=bad',
        ),
        isNull,
      );
      expect(
        ControlPairingQr.tryParse(
          'droiddeck://control-pair?ip=192.168.1.8&ip=192.168.1.9&port=4788&ticket=$ticket&pin=$pin',
        ),
        isNull,
      );
    },
  );

  test(
    'parses legacy command://pair and droiddeck:// URIs for backward compatibility',
    () {
      final commandLegacy = LegacyPairingQr.tryParse(
        'command://pair?ip=192.168.1.10&port=4787&key=secret-key-123',
      );
      expect(commandLegacy, isNotNull);
      expect(commandLegacy!.ip, '192.168.1.10');
      expect(commandLegacy.port, '4787');
      expect(commandLegacy.apiKey, 'secret-key-123');

      final droidDeckLegacy = LegacyPairingQr.tryParse(
        'droiddeck://pair?ip=10.0.0.5&key=old-key-456',
      );
      expect(droidDeckLegacy, isNotNull);
      expect(droidDeckLegacy!.ip, '10.0.0.5');
      expect(droidDeckLegacy.port, '4787');
      expect(droidDeckLegacy.apiKey, 'old-key-456');

      expect(
        LegacyPairingQr.tryParse(
          'command://control-pair?ip=10.0.0.5&port=4788&key=should-not-match',
        ),
        isNull,
      );
      expect(
        LegacyPairingQr.tryParse('command://pair?ip=10.0.0.5&port=4787'),
        isNull,
      );
    },
  );

  test(
    'builds pairing exchange payload with human-readable deviceName and platform',
    () {
      final named = buildControlPairingExchangePayload(
        'ticket-123',
        hostname: 'Pixel-9-Pro',
        operatingSystem: 'android',
      );
      expect(named['ticket'], 'ticket-123');
      expect(named['deviceName'], 'Pixel-9-Pro');
      expect(named['platform'], 'Android');

      final fallback = buildControlPairingExchangePayload(
        'ticket-456',
        hostname: 'localhost',
        operatingSystem: 'ios',
      );
      expect(fallback['ticket'], 'ticket-456');
      expect(fallback['deviceName'], 'Command iOS');
      expect(fallback['platform'], 'iOS');
    },
  );
}
