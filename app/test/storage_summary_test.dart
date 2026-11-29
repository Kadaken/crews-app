// BUILD 31 (K1), corrected — the real rendered Your data storage surface.
//
// Drives StorageSummaryCard exactly as Options renders it: the widget owns
// loading its own StorageSummary, formatting the three measurements in
// DECIMAL units (K1 is a "1 GB" promise, 1,000,000,000 bytes, not a GiB
// one), showing (or not showing) the >1 GB warning at that literal
// threshold, and reaching the SAME confirmBulkDeleteSessionsDialog the
// Conversations organize menu uses for both cleanup buttons. Cancel and
// barrier dismissal must invoke the injected delete callback zero times;
// only an explicit Delete press may invoke it, exactly once, with the
// correct SessionBulkDeleteKind. A successful confirmed delete must
// trigger exactly one fresh measurement afterward; every other path
// (cancel, dismissal, passive display, a failed delete callback) must
// leave the load count unchanged.
import 'package:crews_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CrewsSession _session(
  String id,
  String title,
  String updatedAt, {
  String cwd = '/tmp/project',
}) {
  return CrewsSession.fromJson({
    'id': id,
    'title': title,
    'agent': 'claude',
    'origin': 'local',
    'cwd': cwd,
    'project_root': '',
    'updated_at': updatedAt,
    'worker_job_id': '',
    'user_imported': false,
    'project_chat': false,
    'project_id': '',
  });
}

/// A loader that returns each summary in `summaries` in order (repeating
/// the last one past the end) and counts how many times it was called, so
/// a test can assert a refresh happened exactly once, or not at all.
class _CountingLoader {
  _CountingLoader(this.summaries);

  final List<StorageSummary> summaries;
  int callCount = 0;

  Future<StorageSummary> call() async {
    final summary =
        summaries[callCount < summaries.length
            ? callCount
            : summaries.length - 1];
    callCount++;
    return summary;
  }
}

Widget _harness({
  required Future<StorageSummary> Function() loadSummary,
  List<CrewsSession> sessions = const [],
  String? activeSessionId = 'active',
  bool mutationBusy = false,
  required Future<void> Function(SessionBulkDeleteKind, List<CrewsSession>)
  onDeleteConfirmed,
  ValueChanged<String>? onStatus,
}) {
  return MaterialApp(
    home: Scaffold(
      body: StorageSummaryCard(
        loadSummary: loadSummary,
        sessions: sessions,
        activeSessionId: activeSessionId,
        mutationBusy: mutationBusy,
        onDeleteConfirmed: onDeleteConfirmed,
        onStatus: onStatus ?? (_) {},
      ),
    ),
  );
}

void main() {
  testWidgets('renders exact labels and decimal-formatted sizes', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        loadSummary: () async => const StorageSummary(
          appBytes: 1500000, // 1.5 MB decimal
          projectMirrorBytes: 2000000, // 2.0 MB decimal
          totalBytes: 3500000, // 3.5 MB decimal
        ),
        onDeleteConfirmed: (_, _) async {},
      ),
    );
    await tester.pump();

    expect(find.text('App data: 1.5 MB'), findsOneWidget);
    expect(find.text('Project mirrors: 2.0 MB'), findsOneWidget);
    expect(find.text('Total: 3.5 MB'), findsOneWidget);
    expect(find.byKey(const ValueKey('crews-storage-warning')), findsNothing);
  });

  testWidgets('does not warn at exactly the literal 1,000,000,000-byte 1 GB', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        loadSummary: () async => const StorageSummary(
          appBytes: 1000000000,
          projectMirrorBytes: 0,
          totalBytes: 1000000000,
        ),
        onDeleteConfirmed: (_, _) async {},
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('crews-storage-warning')), findsNothing);
    expect(find.text('Total: 1.0 GB'), findsOneWidget);
  });

  testWidgets(
    'shows a plain, size-bearing, non-blocking warning one byte above the literal 1 GB',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          loadSummary: () async => const StorageSummary(
            appBytes: 1000000001,
            projectMirrorBytes: 0,
            totalBytes: 1000000001,
          ),
          onDeleteConfirmed: (_, _) async {},
        ),
      );
      await tester.pump();

      final warning = tester.widget<Text>(
        find.byKey(const ValueKey('crews-storage-warning')),
      );
      expect(warning.data, contains('Crews is using'));
      expect(warning.data, contains('remove old conversations'));
      expect(warning.data, contains('nothing is deleted automatically'));
      // Displayed size still reads (at least) "1.0 GB", never a binary
      // GiB-flavored figure.
      final totalText = tester.widget<Text>(
        find.byKey(const ValueKey('crews-storage-total-bytes')),
      );
      expect(totalText.data, 'Total: 1.0 GB');
      // Non-blocking: the delete buttons are still present and enabled.
      expect(
        find.byKey(const ValueKey('crews-storage-delete-old')),
        findsOneWidget,
      );
      final button = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('crews-storage-delete-old')),
      );
      expect(button.onPressed, isNotNull);
    },
  );

  testWidgets(
    'a measurement error becomes a short unavailable message, never a raw exception',
    (tester) async {
      await tester.pumpWidget(
        _harness(
          loadSummary: () async =>
              throw Exception('GET /storage-summary failed 500: boom'),
          onDeleteConfirmed: (_, _) async {},
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('crews-storage-unavailable')),
        findsOneWidget,
      );
      expect(find.textContaining('Exception'), findsNothing);
      expect(find.textContaining('500'), findsNothing);
      expect(find.textContaining('/storage-summary'), findsNothing);
    },
  );

  testWidgets('rendering and loading the warning invokes no cleanup callback', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      _harness(
        loadSummary: () async => const StorageSummary(
          appBytes: 2000000000,
          projectMirrorBytes: 0,
          totalBytes: 2000000000,
        ),
        onDeleteConfirmed: (_, _) async => calls++,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const ValueKey('crews-storage-warning')), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets(
    'Cancel on the confirm dialog invokes zero deletes and zero refreshes',
    (tester) async {
      var calls = 0;
      final loader = _CountingLoader([
        const StorageSummary(appBytes: 0, projectMirrorBytes: 0, totalBytes: 0),
      ]);
      await tester.pumpWidget(
        _harness(
          loadSummary: loader.call,
          sessions: [
            _session('active', 'Active', '2026-05-01T09:00:00-04:00'),
            _session('old', 'Old', '2020-01-01T09:00:00-04:00'),
          ],
          onDeleteConfirmed: (_, _) async => calls++,
        ),
      );
      await tester.pump();
      expect(loader.callCount, 1);

      await tester.tap(find.byKey(const ValueKey('crews-storage-delete-old')));
      await tester.pumpAndSettle();
      expect(find.text('Delete old sessions?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Delete old sessions?'), findsNothing);
      expect(calls, 0);
      expect(loader.callCount, 1);
    },
  );

  testWidgets(
    'dismissing the confirm dialog via the barrier invokes zero deletes and zero refreshes',
    (tester) async {
      var calls = 0;
      final loader = _CountingLoader([
        const StorageSummary(appBytes: 0, projectMirrorBytes: 0, totalBytes: 0),
      ]);
      await tester.pumpWidget(
        _harness(
          loadSummary: loader.call,
          sessions: [
            _session('active', 'Active', '2026-05-01T09:00:00-04:00'),
            _session('old', 'Old', '2020-01-01T09:00:00-04:00'),
          ],
          onDeleteConfirmed: (_, _) async => calls++,
        ),
      );
      await tester.pump();
      expect(loader.callCount, 1);

      await tester.tap(find.byKey(const ValueKey('crews-storage-delete-old')));
      await tester.pumpAndSettle();
      expect(find.text('Delete old sessions?'), findsOneWidget);

      // Tap the modal barrier well outside the dialog's own content.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.text('Delete old sessions?'), findsNothing);
      expect(calls, 0);
      expect(loader.callCount, 1);
    },
  );

  testWidgets(
    'a throwing delete callback leaves the load count at one and is invoked only once',
    (tester) async {
      var calls = 0;
      final loader = _CountingLoader([
        const StorageSummary(appBytes: 0, projectMirrorBytes: 0, totalBytes: 0),
      ]);
      await tester.pumpWidget(
        _harness(
          loadSummary: loader.call,
          sessions: [
            _session('active', 'Active', '2026-05-01T09:00:00-04:00'),
            _session('old', 'Old', '2020-01-01T09:00:00-04:00'),
          ],
          onDeleteConfirmed: (_, _) async {
            calls++;
            throw Exception('delete failed');
          },
        ),
      );
      await tester.pump();
      expect(loader.callCount, 1);

      await tester.tap(find.byKey(const ValueKey('crews-storage-delete-old')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(calls, 1);
      expect(loader.callCount, 1);
    },
  );

  testWidgets(
    'explicit Delete invokes the cleanup callback exactly once with the right kind, then refreshes exactly once',
    (tester) async {
      var calls = 0;
      SessionBulkDeleteKind? seenKind;
      List<CrewsSession>? seenCandidates;
      final loader = _CountingLoader([
        const StorageSummary(
          appBytes: 5000000,
          projectMirrorBytes: 0,
          totalBytes: 5000000,
        ),
        const StorageSummary(
          appBytes: 1000000,
          projectMirrorBytes: 0,
          totalBytes: 1000000,
        ),
      ]);
      await tester.pumpWidget(
        _harness(
          loadSummary: loader.call,
          sessions: [
            _session('active', 'Active', '2026-05-01T09:00:00-04:00'),
            _session('old', 'Old', '2020-01-01T09:00:00-04:00'),
          ],
          onDeleteConfirmed: (kind, candidates) async {
            calls++;
            seenKind = kind;
            seenCandidates = candidates;
          },
        ),
      );
      await tester.pump();
      expect(loader.callCount, 1);
      expect(find.text('Total: 5.0 MB'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('crews-storage-delete-old')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(calls, 1);
      expect(seenKind, SessionBulkDeleteKind.olderThan30Days);
      expect(seenCandidates?.map((s) => s.id).toList(), ['old']);
      // Exactly one post-delete refresh, and the second summary is what's
      // actually on screen now.
      expect(loader.callCount, 2);
      expect(find.text('Total: 1.0 MB'), findsOneWidget);
      expect(find.text('Total: 5.0 MB'), findsNothing);
    },
  );

  testWidgets('Delete all except current confirms with the others kind', (
    tester,
  ) async {
    var calls = 0;
    SessionBulkDeleteKind? seenKind;
    final loader = _CountingLoader([
      const StorageSummary(appBytes: 0, projectMirrorBytes: 0, totalBytes: 0),
      const StorageSummary(appBytes: 0, projectMirrorBytes: 0, totalBytes: 0),
    ]);
    await tester.pumpWidget(
      _harness(
        loadSummary: loader.call,
        sessions: [
          _session('active', 'Active', '2026-07-01T09:00:00-04:00'),
          _session('fresh', 'Fresh', '2026-07-02T09:00:00-04:00'),
        ],
        onDeleteConfirmed: (kind, _) async {
          calls++;
          seenKind = kind;
        },
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('crews-storage-delete-others')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(seenKind, SessionBulkDeleteKind.others);
    expect(loader.callCount, 2);
  });
}
