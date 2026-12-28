import 'package:command/core/core.dart';
import 'package:command/src/services/signalr_service.dart';
import 'package:command/src/stream_deck/stream_deck_controller.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Coordinates SignalR deck sync, auto-profile switching, reconnect reloads,
/// folder navigation stack, and [PageController] synchronization for mobile
/// [StreamDeckPage].
class StreamDeckSyncCoordinator {
  StreamDeckSyncCoordinator({
    required this.controller,
    required this.signalR,
    required this.pageController,
    required this.isMounted,
    required this.onNavigationChanged,
    bool Function()? autoProfileEnabled,
    bool? isWeb,
  }) : _autoProfileEnabled =
           autoProfileEnabled ??
           (() => ThemeController.instance.autoProfile.value),
       _isWeb = isWeb ?? kIsWeb;

  final StreamDeckController controller;
  final SignalRService signalR;
  final PageController pageController;
  final bool Function() isMounted;
  final VoidCallback onNavigationChanged;
  final bool Function() _autoProfileEnabled;
  final bool _isWeb;

  final List<String> _navStack = [];
  DeckProfile? _rootProfile;

  /// Perfil em que o usuário estava antes de o app em foco trocar de perfil sozinho.
  String? _profileBeforeAuto;

  /// Página mudando por código (não pelo dedo).
  bool _jumping = false;

  /// Último aviso de troca automática já aplicado ('' = nenhum ainda).
  String? _appliedAuto = '';

  void Function()? _deckSyncCleanup;
  void Function()? _pageSyncCleanup;
  void Function()? _autoProfileCleanup;
  void Function()? _reconnectCleanup;

  List<String> get navStack => List.unmodifiable(_navStack);
  bool get hasOpenFolder => _navStack.isNotEmpty;
  bool get isJumping => _jumping;
  String? get profileBeforeAuto => _profileBeforeAuto;

  void attach() {
    var lastSeen = signalR.deckUpdated.value;
    _deckSyncCleanup = effect(() {
      final v = signalR.deckUpdated.value;
      if (v != lastSeen) {
        lastSeen = v;
        controller.loadProfiles();
      }
    });

    _pageSyncCleanup = effect(() {
      final current = controller.currentProfile.value;
      final list = topLevelProfiles(controller.profiles.value);
      if (current == null || _navStack.isNotEmpty) return;
      final index = list.indexWhere((p) => p.id == current.id);
      untracked(() => jumpToPage(index));
    });

    _autoProfileCleanup = effect(() {
      final auto = signalR.autoProfile.value;
      final enabled = _autoProfileEnabled();
      controller.profiles.value;
      if (!enabled || _isWeb || auto.isEmpty) return;
      final id = auto['profileId'] as String?;
      if (id == _appliedAuto) return;
      untracked(() {
        if (applyAutoProfile(id)) _appliedAuto = id;
      });
    });

    var wasConnected = signalR.connectionStatus.value == 'Connected';
    _reconnectCleanup = effect(() {
      final connected = signalR.connectionStatus.value == 'Connected';
      if (connected && !wasConnected) untracked(controller.loadProfiles);
      wasConnected = connected;
    });
  }

  List<DeckProfile> topLevelProfiles(List<DeckProfile> profiles) {
    final topLevel = profiles.where((p) => !p.isFolder).toList();
    return topLevel.isNotEmpty ? topLevel : profiles;
  }

  DeckProfile? folderProfile(List<DeckProfile> profiles) {
    if (_navStack.isEmpty) return null;
    return profiles.where((p) => p.id == _navStack.last).firstOrNull;
  }

  void jumpToPage(int index) {
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isMounted() || !pageController.hasClients) return;
      if (pageController.page?.round() != index) {
        _jumping = true;
        pageController.jumpToPage(index);
        _jumping = false;
      }
    });
  }

  void onPageChanged(int index, List<DeckProfile> topLevel) {
    if (index < 0 || index >= topLevel.length) return;
    if (_navStack.isEmpty) {
      if (controller.currentProfile.value?.id != topLevel[index].id) {
        controller.currentPageIndex.value = 0;
      }
      controller.currentProfile.value = topLevel[index];
    }
    if (!_jumping) {
      controller.rememberProfile(topLevel[index].id);
      // Mudou de página na mão: a troca automática não volta mais pra cá.
      _profileBeforeAuto = null;
    }
  }

  /// Aplica um aviso de troca automática. False se os perfis ainda não chegaram.
  bool applyAutoProfile(String? profileId) {
    final list = controller.profiles.value;
    if (list.isEmpty) return false;
    if (profileId != null) {
      final target = list.where((p) => p.id == profileId).firstOrNull;
      if (target == null) return true;
      final current = controller.currentProfile.value;
      if (current?.id == target.id && _navStack.isEmpty) return true;
      _profileBeforeAuto ??= current?.id;
      _navStack.clear();
      _rootProfile = null;
      onNavigationChanged();
      controller.currentProfile.value = target;
      return true;
    } else if (_profileBeforeAuto != null) {
      final back = list.where((p) => p.id == _profileBeforeAuto).firstOrNull;
      _profileBeforeAuto = null;
      if (back != null) {
        _navStack.clear();
        _rootProfile = null;
        onNavigationChanged();
        controller.currentProfile.value = back;
      }
    }
    return true;
  }

  void openFolder(DeckProfile target) {
    _rootProfile ??= controller.currentProfile.value;
    _navStack.add(target.id);
    controller.currentPageIndex.value = 0;
    controller.currentProfile.value = target;
    onNavigationChanged();
  }

  void goBack(List<DeckProfile> profiles) {
    if (_navStack.isNotEmpty) _navStack.removeLast();
    if (_navStack.isEmpty) {
      final topLevel = topLevelProfiles(profiles);
      final rootId = _rootProfile?.id;
      final restored = rootId == null
          ? null
          : topLevel.where((p) => p.id == rootId).firstOrNull;
      controller.currentProfile.value =
          restored ??
          (topLevel.isNotEmpty
              ? topLevel.first
              : controller.currentProfile.value);
      _rootProfile = null;
    } else {
      final prev = profiles.where((p) => p.id == _navStack.last).firstOrNull;
      if (prev != null) {
        controller.currentProfile.value = prev;
      }
    }
    onNavigationChanged();
  }

  void openProfileFromManager(DeckProfile profile) {
    final profiles = controller.profiles.value;
    if (profile.isFolder) {
      final topLevel = topLevelProfiles(profiles);
      final current = controller.currentProfile.value;
      final fallbackRoot = current != null && !current.isFolder
          ? current
          : (topLevel.isNotEmpty ? topLevel.first : current);
      _rootProfile ??= fallbackRoot;
      _navStack
        ..clear()
        ..add(profile.id);
      controller.currentProfile.value = profile;
      onNavigationChanged();
    } else {
      _navStack.clear();
      _rootProfile = null;
      onNavigationChanged();
      controller.currentPageIndex.value = 0;
      controller.currentProfile.value = profile;
      controller.rememberProfile(profile.id);
    }
  }

  void handleProfileDeleted(String deletedId) {
    if (_navStack.contains(deletedId) || _rootProfile?.id == deletedId) {
      _navStack.removeWhere((id) => id == deletedId);
      if (_rootProfile?.id == deletedId) _rootProfile = null;
      onNavigationChanged();
    }
  }

  void dispose() {
    _pageSyncCleanup?.call();
    _autoProfileCleanup?.call();
    _reconnectCleanup?.call();
    _deckSyncCleanup?.call();
  }
}
