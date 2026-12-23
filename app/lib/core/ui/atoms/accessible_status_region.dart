import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

export 'package:flutter/semantics.dart' show Assertiveness;

/// Live-region wrapper for dynamic status banners and alerts (WCAG 2.2 SC 4.1.3).
///
/// Wraps [child] in `Semantics(container: true, liveRegion: true)` and pairs it
/// with deduplicated [SemanticsService.sendAnnouncement] calls when
/// [announcement] changes, without stealing keyboard or screen reader focus.
class AccessibleStatusRegion extends StatefulWidget {
  const AccessibleStatusRegion({
    super.key,
    required this.child,
    this.announcement,
    this.assertiveness = Assertiveness.polite,
    this.semanticLabel,
    this.announce = true,
    this.announceOnMount = true,
  });

  final Widget child;

  /// Dynamic message announced to assistive technologies when it changes.
  final String? announcement;

  /// Announcement politeness level ([Assertiveness.polite] for status/progress,
  /// [Assertiveness.assertive] for errors/critical alerts).
  final Assertiveness assertiveness;

  /// Optional explicit semantic label on the live-region container.
  final String? semanticLabel;

  /// Whether to send programmatic announcements via [SemanticsService].
  final bool announce;

  /// Whether to announce the initial [announcement] when first mounted.
  ///
  /// When `false`, the initial message is seeded as already announced so only
  /// subsequent changes trigger [SemanticsService.sendAnnouncement].
  final bool announceOnMount;

  @override
  State<AccessibleStatusRegion> createState() => _AccessibleStatusRegionState();
}

class _AccessibleStatusRegionState extends State<AccessibleStatusRegion> {
  String? _lastAnnouncedMessage;
  bool _announceScheduled = false;

  static String? _normalize(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  @override
  void initState() {
    super.initState();
    final initial = _normalize(widget.announcement);
    if (!widget.announceOnMount) {
      _lastAnnouncedMessage = initial;
      return;
    }
    if (widget.announce && initial != null) {
      _scheduleAnnouncement();
    }
  }

  @override
  void didUpdateWidget(AccessibleStatusRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _normalize(widget.announcement);
    if (next == null) {
      _lastAnnouncedMessage = null;
      return;
    }
    if (widget.announce && next != _lastAnnouncedMessage) {
      _scheduleAnnouncement();
    }
  }

  void _scheduleAnnouncement() {
    if (_announceScheduled) return;
    _announceScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _announceScheduled = false;
      if (!mounted || !widget.announce) return;
      final message = _normalize(widget.announcement);
      if (message == null || message == _lastAnnouncedMessage) return;
      _lastAnnouncedMessage = message;
      final view = View.maybeOf(context);
      if (view == null) return;
      unawaited(
        SemanticsService.sendAnnouncement(
          view,
          message,
          Directionality.of(context),
          assertiveness: widget.assertiveness,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      label: widget.semanticLabel,
      child: widget.child,
    );
  }
}
