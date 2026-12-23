import 'package:command/src/connection/constants.dart';
import 'package:command/src/connection/pc_store.dart';
import 'package:command/src/services/notification_mirroring_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    NotificationMirroringService.targetSyncOverride = null;
  });

  tearDown(() {
    NotificationMirroringService.targetSyncOverride = null;
  });

  test('migra o PC único das versões antigas, com o deck guardado', () async {
    SharedPreferences.setMockInitialValues({
      Constants.ipAddrKey: '192.168.0.10',
      Constants.portKey: '4787',
      Constants.apiKeyKey: 'abc',
      'deck_cache': '[deck]',
    });
    final list = await PcStore.load();
    expect(list, hasLength(1));
    expect(list.single.ip, '192.168.0.10');
    expect(list.single.apiKey, 'abc');
    expect(PcStore.currentId, list.single.id);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PcStore.scoped('deck_cache')), '[deck]');
  });

  test('parear outro PC acrescenta; o mesmo IP atualiza a chave', () async {
    SharedPreferences.setMockInitialValues({});
    final a = await PcStore.upsert(ip: '10.0.0.1', port: '4787', apiKey: 'k1');
    final b = await PcStore.upsert(ip: '10.0.0.2', port: '4787', apiKey: 'k2');
    expect(PcStore.currentId, b.id);
    final again = await PcStore.upsert(
      ip: '10.0.0.1',
      port: '4787',
      apiKey: 'k3',
    );
    expect(again.id, a.id);
    final list = await PcStore.load();
    expect(list, hasLength(2));
    expect(list.firstWhere((p) => p.id == a.id).apiKey, 'k3');
    // O PC em uso vai para as chaves de conexão que o app lê ao abrir.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(Constants.ipAddrKey), '10.0.0.1');
    expect(prefs.getString(Constants.apiKeyKey), 'k3');
  });

  test('esquecer o PC em uso passa para o próximo', () async {
    SharedPreferences.setMockInitialValues({});
    final a = await PcStore.upsert(ip: '10.0.0.1', port: '4787', apiKey: 'k1');
    final b = await PcStore.upsert(ip: '10.0.0.2', port: '4787', apiKey: 'k2');
    await PcStore.remove(b.id);
    expect(PcStore.currentId, a.id);
    expect((await PcStore.load()).map((p) => p.id), [a.id]);
    await PcStore.rename(a.id, 'Notebook');
    expect((await PcStore.current())!.name, 'Notebook');
  });

  test(
    'credencial de controle fica no armazenamento seguro e sobrevive a upsert',
    () async {
      SharedPreferences.setMockInitialValues({});
      final pc = await PcStore.upsert(
        ip: '10.0.0.8',
        port: '4787',
        apiKey: 'legacy-key',
      );
      const credential = 'secure-control-token-that-never-goes-in-json';
      final pin = List.filled(64, 'a').join();
      await PcStore.setControlCredential(
        pcId: pc.id,
        deviceId: 'a1b2c3d4-e5f6-47a8-9123-1234567890ab',
        certificatePin: pin,
        credential: credential,
      );

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pcs'), isNot(contains(credential)));
      final updated = await PcStore.upsert(
        ip: '10.0.0.8',
        port: '4787',
        apiKey: 'rotated-legacy-key',
      );
      expect(updated.controlCredential, credential);
      expect(updated.controlDeviceId, 'a1b2c3d4-e5f6-47a8-9123-1234567890ab');
      expect(updated.controlCertificatePin, pin);
      expect((await PcStore.load()).single.controlCredential, credential);

      await PcStore.remove(pc.id);
      expect((await PcStore.load()), isEmpty);
      expect(prefs.getString('pcs'), isNot(contains(credential)));
      expect(
        await const FlutterSecureStorage().read(
          key: 'command_control_credential_${pc.id}',
        ),
        isNull,
      );
    },
  );

  test('SavedPc.fromJson migra perfis legados para lanIp ou tailscaleIp', () {
    final lanPc = SavedPc.fromJson({
      'id': 'pc-lan',
      'name': 'Home-PC',
      'ip': '192.168.1.25',
      'port': '4787',
    });
    expect(lanPc.ip, '192.168.1.25');
    expect(lanPc.lanIp, '192.168.1.25');
    expect(lanPc.tailscaleIp, isNull);

    final tsPc = SavedPc.fromJson({
      'id': 'pc-ts',
      'name': 'Remote-PC',
      'ip': '100.88.12.34',
      'port': '4787',
    });
    expect(tsPc.ip, '100.88.12.34');
    expect(tsPc.lanIp, isNull);
    expect(tsPc.tailscaleIp, '100.88.12.34');

    final dualPc = SavedPc.fromJson({
      'id': 'pc-dual',
      'name': 'Dual-PC',
      'ip': '100.88.12.34',
      'lanIp': '192.168.1.25',
      'tailscaleIp': '100.88.12.34',
      'port': '4787',
    });
    expect(dualPc.lanIp, '192.168.1.25');
    expect(dualPc.tailscaleIp, '100.88.12.34');
  });

  test(
    'updateIpIfIdentityMatches e refreshAddressesIfIdentityMatches preservam slots LAN e Tailscale',
    () async {
      SharedPreferences.setMockInitialValues({});
      final pin = List.filled(64, 'c').join();
      final pc = await PcStore.upsert(
        ip: '192.168.1.20',
        port: '4787',
        lanIp: '192.168.1.20',
        tailscaleIp: '100.70.1.5',
        name: 'Gaming-PC',
      );
      await PcStore.setControlCredential(
        pcId: pc.id,
        deviceId: 'dev-1',
        certificatePin: pin,
        credential: 'cred-1',
      );

      // Troca para Tailscale preserva lanIp
      final switchedToTs = await PcStore.updateIpIfIdentityMatches(
        pcId: pc.id,
        newIp: '100.70.1.9',
        certPin: pin,
      );
      expect(switchedToTs, isTrue);
      var loaded = (await PcStore.load()).single;
      expect(loaded.ip, '100.70.1.9');
      expect(loaded.lanIp, '192.168.1.20');
      expect(loaded.tailscaleIp, '100.70.1.9');

      // Volta para LAN (novo IP DHCP) preserva tailscaleIp
      final switchedToLan = await PcStore.updateIpIfIdentityMatches(
        pcId: pc.id,
        newIp: '192.168.1.55',
        certPin: pin,
      );
      expect(switchedToLan, isTrue);
      loaded = (await PcStore.load()).single;
      expect(loaded.ip, '192.168.1.55');
      expect(loaded.lanIp, '192.168.1.55');
      expect(loaded.tailscaleIp, '100.70.1.9');

      // refreshAddressesIfIdentityMatches exige pin correspondente e não muda ip ativo
      expect(
        await PcStore.refreshAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: List.filled(64, 'f').join(),
          tailscaleIp: '100.99.9.9',
        ),
        isFalse,
      );
      expect(
        await PcStore.refreshAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: pin,
          tailscaleIp: '100.70.1.12',
        ),
        isTrue,
      );
      loaded = (await PcStore.load()).single;
      expect(loaded.ip, '192.168.1.55');
      expect(loaded.lanIp, '192.168.1.55');
      expect(loaded.tailscaleIp, '100.70.1.12');
    },
  );

  test(
    'sincroniza e limpa o alvo nativo em select, setControlCredential, updateIpIfIdentityMatches e remove',
    () async {
      SharedPreferences.setMockInitialValues({});
      final synced = <SavedPc?>[];
      NotificationMirroringService.targetSyncOverride = (pc) async {
        synced.add(pc);
      };

      final pcA = await PcStore.upsert(
        ip: '192.168.1.10',
        port: '4787',
        apiKey: 'key-a',
      );
      expect(synced.last?.baseUrl, 'http://192.168.1.10:4787');

      final pinA = List.filled(64, 'b').join();
      await PcStore.setControlCredential(
        pcId: pcA.id,
        deviceId: 'dev-a',
        certificatePin: pinA,
        credential: 'cred-a',
      );
      expect(synced.last?.baseUrl, 'https://192.168.1.10:4788');
      expect(synced.last?.controlCredential, 'cred-a');
      expect(synced.last?.controlCertificatePin, pinA);

      final updatedIp = await PcStore.updateIpIfIdentityMatches(
        pcId: pcA.id,
        newIp: '192.168.1.25',
        certPin: pinA,
      );
      expect(updatedIp, isTrue);
      expect(synced.last?.baseUrl, 'https://192.168.1.25:4788');
      expect(synced.last?.controlCredential, 'cred-a');

      final pcB = await PcStore.upsert(
        ip: '192.168.1.30',
        port: '4787',
        apiKey: 'key-b',
      );
      expect(synced.last?.baseUrl, 'http://192.168.1.30:4787');

      await PcStore.select(pcA);
      expect(synced.last?.id, pcA.id);
      expect(synced.last?.controlCredential, 'cred-a');

      // Removing active PC switches to remaining PC B and syncs B.
      await PcStore.remove(pcA.id);
      expect(synced.last?.id, pcB.id);

      // Removing last PC clears native target.
      await PcStore.remove(pcB.id);
      expect(synced.last, isNull);
    },
  );

  test(
    'updateAddressesIfIdentityMatches valida identidade, limpa slots e promove rota ativa',
    () async {
      SharedPreferences.setMockInitialValues({});
      final synced = <SavedPc?>[];
      NotificationMirroringService.targetSyncOverride = (pc) async {
        synced.add(pc);
      };

      final pin = List.filled(64, 'd').join();
      final pc = await PcStore.upsert(
        ip: '192.168.1.20',
        port: '4787',
        lanIp: '192.168.1.20',
        tailscaleIp: '100.70.1.5',
        name: 'Dual-PC',
      );
      await PcStore.setControlCredential(
        pcId: pc.id,
        deviceId: 'dev-dual',
        certificatePin: pin,
        credential: 'cred-dual',
      );

      // Pin divergente é rejeitado.
      expect(
        await PcStore.updateAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: List.filled(64, 'e').join(),
          clearTailscaleIp: true,
        ),
        isFalse,
      );

      // Limpar ambos os slots é rejeitado.
      expect(
        await PcStore.updateAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: pin,
          clearLanIp: true,
          clearTailscaleIp: true,
        ),
        isFalse,
      );

      // Tipo de rede incorreto é rejeitado.
      expect(
        await PcStore.updateAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: pin,
          lanIp: '100.64.1.1',
        ),
        isFalse,
      );
      expect(
        await PcStore.updateAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: pin,
          tailscaleIp: '192.168.1.99',
        ),
        isFalse,
      );

      // Limpar o slot inativo (Tailscale) remove apenas tailscaleIp e preserva lanIp/ip.
      expect(
        await PcStore.updateAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: pin,
          clearTailscaleIp: true,
        ),
        isTrue,
      );
      var loaded = (await PcStore.load()).single;
      expect(loaded.ip, '192.168.1.20');
      expect(loaded.lanIp, '192.168.1.20');
      expect(loaded.tailscaleIp, isNull);

      // Adicionar novo Tailscale mantém LAN ativa.
      expect(
        await PcStore.updateAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: pin,
          tailscaleIp: '100.70.1.9',
        ),
        isTrue,
      );
      loaded = (await PcStore.load()).single;
      expect(loaded.ip, '192.168.1.20');
      expect(loaded.lanIp, '192.168.1.20');
      expect(loaded.tailscaleIp, '100.70.1.9');

      // Limpar a rota ativa (LAN) promove tailscaleIp para ip, atualiza SharedPreferences e sincroniza espelhamento.
      expect(
        await PcStore.updateAddressesIfIdentityMatches(
          pcId: pc.id,
          certPin: pin,
          clearLanIp: true,
        ),
        isTrue,
      );
      loaded = (await PcStore.load()).single;
      expect(loaded.ip, '100.70.1.9');
      expect(loaded.lanIp, isNull);
      expect(loaded.tailscaleIp, '100.70.1.9');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(Constants.ipAddrKey), '100.70.1.9');
      expect(synced.last?.baseUrl, 'https://100.70.1.9:4788');
    },
  );
}
