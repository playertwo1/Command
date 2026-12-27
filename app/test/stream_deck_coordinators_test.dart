import 'package:command/core/core.dart';
import 'package:command/src/services/biometric_guard_service.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_action_coordinator.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:command/src/stream_deck/stream_deck_sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockCommandClient extends Mock implements CommandClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GetIt.I.reset();
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  DeckProfile profile(String id, {bool isFolder = false}) => DeckProfile(
    id: id,
    name: id,
    isFolder: isFolder,
    rows: 3,
    columns: 4,
    buttons: const [],
  );

  group('StreamDeckSyncCoordinator', () {
    test('switches to auto-profile and restores previous profile on null', () {
      final client = _MockCommandClient();
      when(() => client.getProfiles()).thenAnswer((_) async => []);
      GetIt.I.registerSingleton<CommandClient>(client);

      final controller = StreamDeckController();
      final signalR = SignalRService();
      final pageController = PageController();
      var navChanges = 0;

      final pMain = profile('main');
      final pGame = profile('game');
      controller.profiles.value = [pMain, pGame];
      controller.currentProfile.value = pMain;

      final sync = StreamDeckSyncCoordinator(
        controller: controller,
        signalR: signalR,
        pageController: pageController,
        isMounted: () => true,
        onNavigationChanged: () => navChanges++,
        autoProfileEnabled: () => true,
        isWeb: false,
      )..attach();

      signalR.autoProfile.value = {'profileId': 'game'};
      expect(controller.currentProfile.value?.id, 'game');
      expect(sync.profileBeforeAuto, 'main');

      signalR.autoProfile.value = {'profileId': null};
      expect(controller.currentProfile.value?.id, 'main');
      expect(sync.profileBeforeAuto, isNull);
      expect(navChanges, greaterThanOrEqualTo(2));

      sync.dispose();
      controller.dispose();
      pageController.dispose();
    });

    test('reloads profiles on SignalR reconnect', () async {
      final client = _MockCommandClient();
      when(() => client.getProfiles()).thenAnswer((_) async => []);
      GetIt.I.registerSingleton<CommandClient>(client);

      final controller = StreamDeckController();
      final signalR = SignalRService();
      final pageController = PageController();

      signalR.connectionStatus.value = 'Disconnected';
      final sync = StreamDeckSyncCoordinator(
        controller: controller,
        signalR: signalR,
        pageController: pageController,
        isMounted: () => true,
        onNavigationChanged: () {},
        autoProfileEnabled: () => false,
        isWeb: false,
      )..attach();

      signalR.connectionStatus.value = 'Connected';
      await Future<void>.delayed(const Duration(milliseconds: 20));
      verify(() => client.getProfiles()).called(1);

      sync.dispose();
      controller.dispose();
      pageController.dispose();
    });

    test('manages folder navigation stack and restores root on goBack', () {
      final client = _MockCommandClient();
      GetIt.I.registerSingleton<CommandClient>(client);

      final controller = StreamDeckController();
      final signalR = SignalRService();
      final pageController = PageController();

      final pMain = profile('main');
      final pFolder = profile('folder1', isFolder: true);
      final profiles = [pMain, pFolder];
      controller.profiles.value = profiles;
      controller.currentProfile.value = pMain;

      final sync = StreamDeckSyncCoordinator(
        controller: controller,
        signalR: signalR,
        pageController: pageController,
        isMounted: () => true,
        onNavigationChanged: () {},
        autoProfileEnabled: () => false,
        isWeb: false,
      );

      sync.openFolder(pFolder);
      expect(sync.hasOpenFolder, isTrue);
      expect(controller.currentProfile.value?.id, 'folder1');

      sync.goBack(profiles);
      expect(sync.hasOpenFolder, isFalse);
      expect(controller.currentProfile.value?.id, 'main');

      sync.dispose();
      controller.dispose();
      pageController.dispose();
    });
  });

  group('StreamDeckActionCoordinator', () {
    test('detects shutdown and restart as power confirmations', () {
      final client = _MockCommandClient();
      GetIt.I.registerSingleton<CommandClient>(client);
      final controller = StreamDeckController();
      final signalR = SignalRService();
      final pageController = PageController();
      final sync = StreamDeckSyncCoordinator(
        controller: controller,
        signalR: signalR,
        pageController: pageController,
        isMounted: () => true,
        onNavigationChanged: () {},
      );
      final actions = StreamDeckActionCoordinator(
        controller: controller,
        sync: sync,
        guardProvider: () => BiometricGuardService.instance,
        isMounted: () => true,
      );

      expect(
        actions.needsPowerConfirm(
          DeckAction(
            type: 'windows',
            parameters: const {'operation': 'shutdown'},
          ),
        ),
        isTrue,
      );
      expect(
        actions.needsPowerConfirm(
          DeckAction(
            type: 'windows',
            parameters: const {'operation': 'restart'},
          ),
        ),
        isTrue,
      );
      expect(
        actions.needsPowerConfirm(
          DeckAction(type: 'windows', parameters: const {'operation': 'lock'}),
        ),
        isFalse,
      );
      expect(actions.needsPowerConfirm(null), isFalse);

      sync.dispose();
      controller.dispose();
      pageController.dispose();
    });
  });
}
