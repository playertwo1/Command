import 'dart:async';

import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../connection/pc_store.dart';
import 'pc_overview_session_coordinator.dart';

class ActivityEntry {
  const ActivityEntry({required this.pc, required this.job});

  final SavedPc pc;
  final CommandJob job;
}

class ClearJobsResult {
  const ClearJobsResult({
    required this.clearedLabels,
    required this.failedLabels,
  });

  final List<String> clearedLabels;
  final List<String> failedLabels;
}

/// Coordinates activity job fetching, filtering, and clearing across active PCs.
class PcOverviewActivityCoordinator {
  PcOverviewActivityCoordinator({
    required this.session,
    required this.notifyChanged,
  });

  final PcOverviewSessionCoordinator session;
  final VoidCallback notifyChanged;

  List<ActivityEntry> _jobs = [];
  Set<String> _unavailableActivityPcIds = {};
  String _activityPcFilter = 'all';
  bool _loadingJobs = false;
  int _jobsGeneration = -1;
  bool _disposed = false;

  List<ActivityEntry> get jobs => _jobs;
  Set<String> get unavailableActivityPcIds => _unavailableActivityPcIds;
  bool get loadingJobs => _loadingJobs;

  String get activityPcFilter {
    if (_activityPcFilter == 'all') return 'all';
    if (session.activityPcs.any((pc) => pc.id == _activityPcFilter)) {
      return _activityPcFilter;
    }
    return 'all';
  }

  List<ActivityEntry> get visibleJobs {
    final filter = activityPcFilter;
    return filter == 'all'
        ? _jobs
        : _jobs.where((entry) => entry.pc.id == filter).toList();
  }

  void setActivityPcFilter(String filter) {
    if (_activityPcFilter == filter) return;
    _activityPcFilter = filter;
    notifyChanged();
  }

  Future<void> fetchJobs({void Function(SavedPc pc)? onMissingWakeInfo}) async {
    final generation = session.targetGeneration;
    if (_loadingJobs && _jobsGeneration == generation) return;
    _jobsGeneration = generation;
    _loadingJobs = true;
    notifyChanged();
    final results = await Future.wait(
      session.activityPcs.map((pc) async {
        try {
          final c = session.activityClientFor(pc);
          if (c == null) {
            return (pc: pc, jobs: const <CommandJob>[], available: false);
          }
          final jobs = await c.getJobs();
          return (pc: pc, jobs: jobs, available: true);
        } catch (e) {
          debugPrint(
            '[PcOverviewController] Failed to fetch jobs for ${pc.id}: $e',
          );
          return (pc: pc, jobs: const <CommandJob>[], available: false);
        }
      }),
    );
    if (_disposed || generation != session.targetGeneration) return;
    final entries = <ActivityEntry>[];
    final unavailable = <String>{};
    for (final result in results) {
      if (!result.available) {
        unavailable.add(result.pc.id);
      } else if (!result.pc.hasWakeOnLan && result.pc.id != 'current') {
        onMissingWakeInfo?.call(result.pc);
      }
      entries.addAll(
        result.jobs.map((job) => ActivityEntry(pc: result.pc, job: job)),
      );
    }
    entries.sort((a, b) => b.job.createdAtUtc.compareTo(a.job.createdAtUtc));
    _jobs = entries;
    _unavailableActivityPcIds = unavailable;
    _loadingJobs = false;
    notifyChanged();
  }

  Future<void> clearActivityFor(SavedPc pc) async {
    final c = session.activityClientFor(pc);
    if (c == null) throw StateError(tr('PC indisponível'));
    await c.clearJobs();
  }

  Future<ClearJobsResult> clearVisibleJobs(List<SavedPc> pcs) async {
    final cleared = <String>{};
    final failed = <String>{};
    for (final pc in pcs) {
      try {
        await clearActivityFor(pc);
        cleared.add(pc.id);
      } catch (e) {
        debugPrint(
          '[PcOverviewController] Failed to clear jobs for ${pc.id}: $e',
        );
        failed.add(pc.id);
      }
    }
    if (!_disposed) {
      _jobs = _jobs.where((entry) => !cleared.contains(entry.pc.id)).toList();
      _unavailableActivityPcIds = {..._unavailableActivityPcIds, ...failed};
      notifyChanged();
    }
    return ClearJobsResult(
      clearedLabels: pcs
          .where((pc) => cleared.contains(pc.id))
          .map(session.activityPcLabel)
          .toList(),
      failedLabels: pcs
          .where((pc) => failed.contains(pc.id))
          .map(session.activityPcLabel)
          .toList(),
    );
  }

  void dispose() {
    _disposed = true;
  }
}
