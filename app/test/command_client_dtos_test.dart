import 'dart:convert';

import 'package:command/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

class _MapMockAdapter implements HttpClientAdapter {
  final Map<String, Object?> routes;

  _MapMockAdapter(this.routes);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = '${options.method} ${options.path}';
    if (!routes.containsKey(key)) {
      return ResponseBody.fromString(
        '{"error":"not found"}',
        404,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    final payload = routes[key];
    return ResponseBody.fromString(
      payload == null ? '' : jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('Typed DTO parsing & legacy/null edge cases', () {
    test(
      'MuteResult parses mute/toggle-mute payloads and preserves raw keys',
      () {
        final mute = MuteResult.fromJson({
          'process': 'chrome',
          'muted': true,
          'affected': 2,
          'legacyFlag': 'keep-me',
        });
        expect(mute.process, 'chrome');
        expect(mute.muted, isTrue);
        expect(mute.affected, 2);
        expect(mute.toJson()['legacyFlag'], 'keep-me');

        final minimal = MuteResult.fromJson({});
        expect(minimal.process, '');
        expect(minimal.muted, isNull);
        expect(minimal.affected, isNull);
      },
    );

    test(
      'Discord DTOs handle full state, minimal connect payload, and null fields',
      () {
        final full = DiscordState.fromJson({
          'configured': true,
          'clientId': 'cid-1',
          'connected': true,
          'mute': true,
          'deaf': false,
          'channelId': 'ch-1',
          'channelName': 'Lobby',
          'inputVolume': 80,
          'outputVolume': 95.5,
          'voiceMode': 'VOICE_ACTIVITY',
          'participants': [
            {'id': 'u1', 'username': 'alice'},
          ],
        });
        expect(full.configured, isTrue);
        expect(full.connected, isTrue);
        expect(full.inputVolume, 80.0);
        expect(full.outputVolume, 95.5);
        expect(full.participants, hasLength(1));

        final connectMinimal = DiscordState.fromJson({
          'connected': true,
          'mute': false,
          'deaf': true,
        });
        expect(connectMinimal.connected, isTrue);
        expect(connectMinimal.deaf, isTrue);
        expect(connectMinimal.participants, isEmpty);
        expect(connectMinimal.toJson(), {
          'connected': true,
          'mute': false,
          'deaf': true,
        });

        final guild = DiscordGuild.fromJson({'id': 123, 'name': null});
        expect(guild.id, '123');
        expect(guild.name, '');
        expect(guild.toStringMap(), {'id': '123', 'name': ''});

        final channel = DiscordChannel.fromJson({'id': 'c1', 'name': 'Geral'});
        expect(channel.toStringMap(), {'id': 'c1', 'name': 'Geral'});

        final sound = DiscordSoundboardSound.fromJson({
          'soundId': 's1',
          'name': 'Airhorn',
        });
        expect(sound.toStringMap(), {
          'soundId': 's1',
          'name': 'Airhorn',
          'guildId': '',
          'emojiName': '',
        });
      },
    );

    test('ObsState handles full state and missing/null collections', () {
      final obs = ObsState.fromJson({
        'connected': true,
        'currentScene': 'Gameplay',
        'recording': true,
        'recordPaused': false,
        'streaming': false,
        'virtualCam': true,
        'replayBuffer': true,
        'scenes': ['Intro', 'Gameplay'],
        'audioInputs': [
          {'name': 'Mic', 'muted': false},
        ],
      });
      expect(obs.connected, isTrue);
      expect(obs.currentScene, 'Gameplay');
      expect(obs.scenes, ['Intro', 'Gameplay']);
      expect(obs.audioInputs, hasLength(1));

      final empty = ObsState.fromJson({});
      expect(empty.connected, isFalse);
      expect(empty.scenes, isEmpty);
      expect(empty.audioInputs, isEmpty);
    });

    test('Tuya DTOs handle devices, pairing start, and null defaults', () {
      final state = TuyaState.fromJson({
        'connected': true,
        'push': true,
        'paired': true,
        'userCode': 'u-99',
        'buttons': {
          'd1/switch_led': {'value': true},
        },
        'devices': [
          {
            'id': 'd1',
            'name': 'Desk Lamp',
            'category': 'dj',
            'online': true,
            'status': {'switch_led': true},
            'functions': {
              'switch_led': {'type': 'Boolean'},
            },
          },
        ],
      });
      expect(state.paired, isTrue);
      expect(state.devices, hasLength(1));
      expect(state.devices.first.name, 'Desk Lamp');
      expect(state.devices.first.online, isTrue);

      final pairing = TuyaPairingStartResult.fromJson({
        'qrPayload': 'tuya://qr',
        'qrPng': 'base64png',
        'expiresInSeconds': 90,
      });
      expect(pairing.qrPayload, 'tuya://qr');
      expect(pairing.expiresInSeconds, 90);

      final defaultPairing = TuyaPairingStartResult.fromJson({});
      expect(defaultPairing.expiresInSeconds, 120);
    });

    test(
      'MediaCommandResult handles normal payload and empty/null response',
      () {
        final res = MediaCommandResult.fromJson({
          'sessionId': 'spotify',
          'playing': true,
        });
        expect(res.sessionId, 'spotify');
        expect(res.playing, isTrue);
        expect(res.toJson(), {'sessionId': 'spotify', 'playing': true});

        final empty = MediaCommandResult.fromJson(null);
        expect(empty.sessionId, isNull);
        expect(empty.playing, isNull);
        expect(empty.toJson(), isEmpty);
      },
    );

    test(
      'ActionSchema, ActionStateData, MacroStatus, and MacroStopResult parse safely',
      () {
        final schema = ActionSchema.fromJson({
          'type': 'obs_scene',
          'title': 'Mudar cena',
          'stateful': true,
          'fields': [
            {'key': 'scene', 'label': 'Cena'},
          ],
        });
        expect(schema.type, 'obs_scene');
        expect(schema.stateful, isTrue);
        expect(schema.fields, hasLength(1));

        final actionState = ActionStateData.fromJson({'active': true});
        expect(actionState['active'], isTrue);
        expect(actionState.toJson(), {'active': true});

        final macro = MacroStatus.fromJson({
          'recording': true,
          'keys': 4,
          'seconds': 12,
        });
        expect(macro.recording, isTrue);
        expect(macro.keys, 4);
        expect(macro.seconds, 12);
        expect(macro.maxSeconds, 60);

        final stop = MacroStopResult.fromJson({
          'steps': '[{"type":"hotkey"}]',
          'count': 1,
        });
        expect(stop.steps, '[{"type":"hotkey"}]');
        expect(stop.count, 1);
      },
    );

    test(
      'SoundDevice, SoundboardConfig, IntegrationSummary, and AccountIntegrationStatus parse safely',
      () {
        final device = SoundDevice.fromJson({
          'id': 'dev-1',
          'name': 'VB-Cable',
        });
        expect(device.toStringMap(), {'id': 'dev-1', 'name': 'VB-Cable'});

        final cfg = SoundboardConfig.fromJson({
          'cableDeviceId': 'dev-1',
          'monitorEnabled': true,
          'volume': 75,
        });
        expect(cfg.cableDeviceId, 'dev-1');
        expect(cfg.monitorEnabled, isTrue);
        expect(cfg.volume, 75);

        final summary = IntegrationSummary.fromJson({
          'name': 'spotify',
          'title': 'Spotify',
          'connected': true,
          'account': 'user@example.com',
        });
        expect(summary.name, 'spotify');
        expect(summary.connected, isTrue);
        expect(summary.account, 'user@example.com');

        final account = AccountIntegrationStatus.fromJson({
          'connected': false,
          'configured': true,
          'loginPending': true,
          'userCode': 'ABCD-1234',
          'verificationUri': 'https://twitch.tv/activate',
          'fields': {'clientId': 12345, 'empty': null},
        });
        expect(account.configured, isTrue);
        expect(account.loginPending, isTrue);
        expect(account.userCode, 'ABCD-1234');
        expect(account.fields, {'clientId': '12345'});
      },
    );
  });

  group('Domain clients and CommandClient facade integration', () {
    test(
      'typed domain clients and legacy facade methods return consistent data',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = _MapMockAdapter({
          'POST /api/Software/mute': {
            'process': 'discord',
            'muted': true,
            'affected': 1,
          },
          'POST /api/Software/toggle-mute': {
            'process': 'discord',
            'muted': false,
          },
          'GET /api/discord/state': {
            'connected': true,
            'mute': false,
            'deaf': false,
          },
          'GET /api/discord/guilds': [
            {'id': 'g1', 'name': 'Guild 1'},
          ],
          'GET /api/discord/channels/g1': [
            {'id': 'c1', 'name': 'Voice 1'},
          ],
          'POST /api/discord/connect': {
            'connected': true,
            'mute': false,
            'deaf': false,
          },
          'GET /api/discord/soundboard-sounds': [
            {
              'soundId': 'sb1',
              'name': 'Boom',
              'guildId': 'g1',
              'emojiName': '💥',
            },
          ],
          'GET /api/obs/state': {'connected': true, 'currentScene': 'Main'},
          'POST /api/obs/connect': {'connected': true, 'currentScene': 'Main'},
          'GET /api/tuya/state': {
            'connected': true,
            'paired': true,
            'devices': [],
          },
          'POST /api/tuya/pair/start': {
            'qrPayload': 'qr',
            'qrPng': 'png',
            'expiresInSeconds': 120,
          },
          'POST /api/tuya/devices/refresh': {
            'connected': true,
            'paired': true,
            'devices': [],
          },
          'POST /api/tuya/revoke': {
            'connected': false,
            'paired': false,
            'devices': [],
          },
          'POST /api/v1/Media/sessions/s1/command': {
            'sessionId': 's1',
            'playing': true,
          },
          'GET /api/actions/schema': [
            {'type': 'hotkey', 'title': 'Atalho'},
          ],
          'GET /api/installed-apps': [
            {'value': 'installed:1', 'label': 'App 1'},
          ],
          'POST /api/installed-apps/refresh': [
            {'value': 'installed:2', 'label': 'App 2'},
          ],
          'GET /api/system/apps': [
            {'value': 'code.exe', 'label': 'VS Code'},
          ],
          'GET /api/steam/games': [
            {'value': '730', 'label': 'Counter-Strike 2'},
          ],
          'GET /api/steam/icon/730': {'iconBase64': 'abc123'},
          'GET /api/actions/state/timer': {'running': true},
          'GET /api/Soundboard/devices': [
            {'id': 'out-1', 'name': 'Headphones'},
          ],
          'GET /api/Soundboard/config': {'volume': 85, 'monitorEnabled': true},
          'GET /api/integrations': [
            {'name': 'spotify', 'title': 'Spotify', 'connected': true},
          ],
          'GET /api/integrations/spotify': {
            'connected': true,
            'configured': true,
            'account': 'Rafael',
            'fields': {'clientId': 'abc'},
          },
          'GET /api/macro': {
            'recording': true,
            'keys': 3,
            'seconds': 5,
            'maxSeconds': 60,
          },
          'POST /api/macro/stop': {'steps': '[]', 'count': 0},
        });

        final client = CommandClient(baseUrl: 'http://pc.local', dio: dio);

        expect(
          (await client.mixer.mute(AudioTarget(processName: 'discord'))).muted,
          isTrue,
        );
        expect(
          (await client.mute(AudioTarget(processName: 'discord')))['muted'],
          isTrue,
        );
        expect(
          (await client.toggleMute(
            AudioTarget(processName: 'discord'),
          ))['muted'],
          isFalse,
        );

        expect(
          (await client.integrations.getDiscordState())?.connected,
          isTrue,
        );
        expect((await client.getDiscordState())?['connected'], isTrue);
        expect((await client.getDiscordGuilds()).first['id'], 'g1');
        expect(
          (await client.getDiscordChannels('g1')).first['name'],
          'Voice 1',
        );
        expect((await client.connectDiscord())['connected'], isTrue);
        expect(
          (await client.getDiscordSoundboardSounds()).first['soundId'],
          'sb1',
        );

        expect((await client.integrations.getObsState())?.currentScene, 'Main');
        expect((await client.connectObs())['currentScene'], 'Main');

        expect((await client.integrations.getTuyaState())?.paired, isTrue);
        expect((await client.startTuyaPairing('code'))['qrPayload'], 'qr');
        expect((await client.refreshTuyaDevices())['paired'], isTrue);
        expect((await client.revokeTuyaAccount())['paired'], isFalse);

        expect(
          (await client.media.sendMediaCommand('s1', 'play')).playing,
          isTrue,
        );
        expect(
          (await client.sendMediaCommand('s1', 'play'))['playing'],
          isTrue,
        );

        expect(
          (await client.streamDeck.getActionSchema()).first.type,
          'hotkey',
        );
        expect((await client.getActionSchema()).first.type, 'hotkey');
        expect(
          (await client.getActionOptions('/api/installed-apps')).first.value,
          'installed:1',
        );
        expect(
          () => client.getActionOptions('https://evil.example/api/apps'),
          throwsArgumentError,
        );
        expect(
          (await client.refreshInstalledApps()).first.value,
          'installed:2',
        );
        expect((await client.getSystemApps()).first.value, 'code.exe');
        expect((await client.getSteamGames()).first.value, '730');
        expect((await client.getSteamGames()).first.label, 'Counter-Strike 2');
        expect(await client.getSteamGameIcon('730'), 'abc123');
        expect(
          (await client.streamDeck.getActionState('timer'))?['running'],
          isTrue,
        );
        expect((await client.getActionState('timer'))?['running'], isTrue);

        expect((await client.soundboard.getSoundDevices()).first.id, 'out-1');
        expect((await client.getSoundDevices()).first['id'], 'out-1');
        expect((await client.soundboard.getSoundboardConfig())?.volume, 85);
        expect((await client.getSoundboardConfig())?['volume'], 85);

        expect(
          (await client.integrations.getIntegrations()).first.name,
          'spotify',
        );
        expect(
          (await client.integrations.getAccountIntegration('spotify')).account,
          'Rafael',
        );
        expect((await client.streamDeck.getMacroStatus()).keys, 3);
        expect((await client.streamDeck.stopMacroRecording()).steps, '[]');
      },
    );
  });
}
