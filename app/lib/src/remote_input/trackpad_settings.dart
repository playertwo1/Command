import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-configurable trackpad pointer sensitivity, scroll speed, and scroll
/// direction preferences.
@immutable
class TrackpadSettings {
  static const double minPointerSensitivity = 0.25;
  static const double maxPointerSensitivity = 3.0;
  static const double defaultPointerSensitivity = 1.0;

  static const double minScrollSpeed = 0.25;
  static const double maxScrollSpeed = 3.0;
  static const double defaultScrollSpeed = 1.0;

  static const bool defaultInvertScroll = false;

  static const TrackpadSettings defaults = TrackpadSettings();

  final double pointerSensitivity;
  final double scrollSpeed;
  final bool invertScroll;

  const TrackpadSettings({
    this.pointerSensitivity = defaultPointerSensitivity,
    this.scrollSpeed = defaultScrollSpeed,
    this.invertScroll = defaultInvertScroll,
  });

  factory TrackpadSettings.sanitized({
    double? pointerSensitivity,
    double? scrollSpeed,
    bool? invertScroll,
  }) {
    return TrackpadSettings(
      pointerSensitivity: clampPointerSensitivity(pointerSensitivity),
      scrollSpeed: clampScrollSpeed(scrollSpeed),
      invertScroll: invertScroll ?? defaultInvertScroll,
    );
  }

  static double clampPointerSensitivity(double? value) {
    if (value == null || !value.isFinite) {
      return defaultPointerSensitivity;
    }
    return value.clamp(minPointerSensitivity, maxPointerSensitivity).toDouble();
  }

  static double clampScrollSpeed(double? value) {
    if (value == null || !value.isFinite) {
      return defaultScrollSpeed;
    }
    return value.clamp(minScrollSpeed, maxScrollSpeed).toDouble();
  }

  bool get isDefault =>
      pointerSensitivity == defaultPointerSensitivity &&
      scrollSpeed == defaultScrollSpeed &&
      invertScroll == defaultInvertScroll;

  TrackpadSettings copyWith({
    double? pointerSensitivity,
    double? scrollSpeed,
    bool? invertScroll,
  }) {
    return TrackpadSettings.sanitized(
      pointerSensitivity: pointerSensitivity ?? this.pointerSensitivity,
      scrollSpeed: scrollSpeed ?? this.scrollSpeed,
      invertScroll: invertScroll ?? this.invertScroll,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is TrackpadSettings &&
            other.pointerSensitivity == pointerSensitivity &&
            other.scrollSpeed == scrollSpeed &&
            other.invertScroll == invertScroll);
  }

  @override
  int get hashCode =>
      Object.hash(pointerSensitivity, scrollSpeed, invertScroll);

  @override
  String toString() {
    return 'TrackpadSettings(pointerSensitivity: $pointerSensitivity, '
        'scrollSpeed: $scrollSpeed, invertScroll: $invertScroll)';
  }
}

/// Persists [TrackpadSettings] in [SharedPreferences] with safe clamping.
class TrackpadSettingsStore {
  static const String pointerSensitivityKey = 'trackpad_pointer_sensitivity';
  static const String scrollSpeedKey = 'trackpad_scroll_speed';
  static const String invertScrollKey = 'trackpad_invert_scroll';

  final Future<SharedPreferences> Function() _prefsProvider;

  const TrackpadSettingsStore({
    Future<SharedPreferences> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? SharedPreferences.getInstance;

  Future<TrackpadSettings> load() async {
    try {
      final prefs = await _prefsProvider();
      final rawPointer = prefs.get(pointerSensitivityKey);
      final rawScroll = prefs.get(scrollSpeedKey);
      final rawInvert = prefs.get(invertScrollKey);

      return TrackpadSettings.sanitized(
        pointerSensitivity: rawPointer is num ? rawPointer.toDouble() : null,
        scrollSpeed: rawScroll is num ? rawScroll.toDouble() : null,
        invertScroll: rawInvert is bool ? rawInvert : null,
      );
    } catch (_) {
      return TrackpadSettings.defaults;
    }
  }

  Future<TrackpadSettings> save(TrackpadSettings settings) async {
    final sanitized = TrackpadSettings.sanitized(
      pointerSensitivity: settings.pointerSensitivity,
      scrollSpeed: settings.scrollSpeed,
      invertScroll: settings.invertScroll,
    );
    try {
      final prefs = await _prefsProvider();
      await prefs.setDouble(
        pointerSensitivityKey,
        sanitized.pointerSensitivity,
      );
      await prefs.setDouble(scrollSpeedKey, sanitized.scrollSpeed);
      await prefs.setBool(invertScrollKey, sanitized.invertScroll);
    } catch (_) {
      // Do not fail UI updates if SharedPreferences is unavailable.
    }
    return sanitized;
  }

  Future<TrackpadSettings> reset() async {
    try {
      final prefs = await _prefsProvider();
      await prefs.remove(pointerSensitivityKey);
      await prefs.remove(scrollSpeedKey);
      await prefs.remove(invertScrollKey);
    } catch (_) {
      // Do not fail UI updates if SharedPreferences is unavailable.
    }
    return TrackpadSettings.defaults;
  }
}
