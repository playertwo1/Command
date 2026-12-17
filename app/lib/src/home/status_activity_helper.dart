import 'package:command/core/core.dart';
import 'package:flutter/foundation.dart';

import '../connection/pc_store.dart';

/// Represents a single command job paired with the PC that executed it.
class ActivityEntry {
  const ActivityEntry({required this.pc, required this.job});

  final SavedPc pc;
  final CommandJob job;
}

/// Result of fetching activity jobs across one or more PCs.
class ActivityFetchResult {
  const ActivityFetchResult({
    required this.entries,
    required this.unavailablePcIds,
  });

  final List<ActivityEntry> entries;
  final Set<String> unavailablePcIds;
}

/// Result of clearing activity history across one or more PCs.
class ActivityClearResult {
  const ActivityClearResult({
    required this.clearedPcIds,
    required this.failedPcIds,
  });

  final Set<String> clearedPcIds;
  final Set<String> failedPcIds;
}

/// Aggregates, filters, formats, and clears multi-PC activity job history.
class StatusActivityHelper {
  const StatusActivityHelper._();

  /// Returns a disambiguated display label for [pc] within [activityPcs].
  static String pcLabel(SavedPc pc, List<SavedPc> activityPcs) {
    final duplicateName =
        activityPcs.where((item) => item.name == pc.name).length > 1;
    if (!duplicateName) return pc.name;
    final suffix = pc.id.length > 6 ? pc.id.substring(0, 6) : pc.id;
    return '${pc.name} · $suffix';
  }

  /// Filters [jobs] by [pcFilter] (`'all'` returns all entries).
  static List<ActivityEntry> filterJobs(
    List<ActivityEntry> jobs,
    String pcFilter,
  ) {
    if (pcFilter == 'all') return jobs;
    return jobs.where((entry) => entry.pc.id == pcFilter).toList();
  }

  /// Fetches and merges jobs from all [pcs], sorted newest first.
  static Future<ActivityFetchResult> fetchAllJobs({
    required List<SavedPc> pcs,
    required CommandClient? Function(SavedPc pc) clientFor,
  }) async {
    final results = await Future.wait(
      pcs.map((pc) async {
        try {
          final client = clientFor(pc);
          if (client == null) {
            return (pc: pc, jobs: const <CommandJob>[], available: false);
          }
          final jobs = await client.getJobs();
          return (pc: pc, jobs: jobs, available: true);
        } catch (e) {
          debugPrint('[StatusActivityHelper] Failed to fetch jobs for ${pc.id}: $e');
          return (pc: pc, jobs: const <CommandJob>[], available: false);
        }
      }),
    );

    final entries = <ActivityEntry>[];
    final unavailable = <String>{};
    for (final result in results) {
      if (!result.available) unavailable.add(result.pc.id);
      entries.addAll(
        result.jobs.map((job) => ActivityEntry(pc: result.pc, job: job)),
      );
    }
    entries.sort((a, b) => b.job.createdAtUtc.compareTo(a.job.createdAtUtc));

    return ActivityFetchResult(
      entries: entries,
      unavailablePcIds: unavailable,
    );
  }

  /// Clears activity jobs for each PC in [pcs], tracking successes and failures.
  static Future<ActivityClearResult> clearJobsForPcs({
    required List<SavedPc> pcs,
    required CommandClient? Function(SavedPc pc) clientFor,
  }) async {
    final cleared = <String>{};
    final failed = <String>{};
    for (final pc in pcs) {
      try {
        final client = clientFor(pc);
        if (client == null) {
          throw StateError(tr('PC indisponível'));
        }
        await client.clearJobs();
        cleared.add(pc.id);
      } catch (e) {
        debugPrint('[StatusActivityHelper] Failed to clear jobs for ${pc.id}: $e');
        failed.add(pc.id);
      }
    }
    return ActivityClearResult(clearedPcIds: cleared, failedPcIds: failed);
  }
}
