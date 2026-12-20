import 'package:command/src/contracts/unified_contracts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UnifiedContracts (U1)', () {
    test('parses CapabilitiesManifest and checks usable permissions', () {
      final manifest = CapabilitiesManifest.fromJson({
        'hostId': 'NOTE-CASA',
        'hostVersion': '1.16.0',
        'protocolVersion': '1.0.0',
        'effectiveRole': 'ViewerOnly',
        'generatedAtUtc': '2026-12-20T12:00:00Z',
        'ttlSeconds': 60,
        'capabilities': {
          'screen.view': {
            'id': 'screen.view',
            'supported': true,
            'authorized': true,
            'minHostVersion': '1.16.0',
            'requiredRole': 'ViewerOnly',
          },
          'input.control': {
            'id': 'input.control',
            'supported': true,
            'authorized': false,
            'minHostVersion': '1.16.0',
            'requiredRole': 'FullControl',
            'reason': CommandErrorCodes.permissionDenied,
          },
        },
      });

      expect(manifest.canUse('screen.view'), isTrue);
      expect(manifest.canUse('input.control'), isFalse);
      expect(manifest.canUse('missing.cap'), isFalse);
      expect(manifest.isExpiredAt(DateTime.utc(2026, 12, 20, 12, 0, 59)), isFalse);
      expect(manifest.isExpiredAt(DateTime.utc(2026, 12, 20, 12, 1, 0)), isTrue);
    });

    test('maps unknown operation outcome safely', () {
      expect(OperationOutcomeState.fromWire('Completed'), OperationOutcomeState.completed);
      expect(OperationOutcomeState.fromWire('unexpected_wire_state'), OperationOutcomeState.unknown);
      expect(AssistantInputMode.fromWire('dictation'), AssistantInputMode.dictation);
      expect(AssistantInputMode.fromWire(null), AssistantInputMode.task);
    });
  });
}
