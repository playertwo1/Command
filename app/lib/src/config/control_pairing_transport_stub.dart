import 'control_pairing_credential.dart';
import 'control_pairing_qr.dart';

Future<ControlPairingCredential> exchangeControlPairingTicket(
  ControlPairingQr qr,
) => throw UnsupportedError('Secure control pairing requires dart:io.');

Future<ControlPairingCredential> exchangeControlPairingPin(
  ControlPairingPinRequest request,
) => throw UnsupportedError('Secure PIN pairing requires dart:io.');

