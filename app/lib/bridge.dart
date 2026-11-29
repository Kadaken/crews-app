// Extracted from main.dart (Phase 0 of CREWS_TERMINAL_REPLACEMENT_PLAN.md) so
// bridge-touching work has a small, collision-free file instead of the full
// ~10k-line main.dart. Imports main.dart for the shared model types
// (CrewsSession, CrewsAppState, ArtifactEntry, etc.) — this makes the import
// graph circular (main.dart imports bridge.dart for CrewsBridge), which Dart
// permits for files in the same package; it is not a build hazard here.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'main.dart';
import 'platform_paths.dart';

const _bridgeHost = '127.0.0.1';

int bridgePortFromEnvironment(Map<String, String> environment) {
  final value = int.tryParse((environment['CREWS_PORT'] ?? '').trim());
  return value != null && value >= 1024 && value <= 65535 ? value : 8765;
}

final _bridgePort = bridgePortFromEnvironment(Platform.environment);

class CrewsBridge {
  // BUILD 56: an optional per-instance endpoint/token-path seam so a narrow
  // test oracle can own its own loopback port and disposable token file
  // instead of racing the shared process-wide CREWS_PORT/bridge-token
  // another test file (or the real production backend) is using at the
  // same time. Both default to exactly what the bare `CrewsBridge()` the
  // real app has always constructed resolves to -- no production caller
  // passes these, and no default behavior changes.
  CrewsBridge({int? port, String? tokenPath})
    : port = port ?? _bridgePort,
      _tokenPath = tokenPath ?? crewsBridgeTokenPath();

  /// The exact port this instance sends requests to. Test-only in effect
  /// (production never inspects it) but a plain, production-safe value --
  /// not a seam into internal behavior.
  final int port;
  final String _tokenPath;

  final HttpClient _client = HttpClient();
  String? _token;

  void close() {
    _client.close(force: true);
  }

  Future<void> loadToken() async {
    final tokenPath = _tokenPath;
    if (tokenPath.isEmpty) {
      throw StateError('Could not resolve home directory for bridge token');
    }
    final tokenFile = File(tokenPath);
    // The packaged launcher starts the bridge and UI together. A clean account
    // can reach this line while Python is still creating the token, so wait a
    // bounded moment instead of turning first launch into a permanent error.
    for (
      var attempt = 0;
      attempt < 30 && !await tokenFile.exists();
      attempt++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!await tokenFile.exists()) {
      throw StateError('Bridge token was not created: ${tokenFile.path}');
    }
    _token = (await tokenFile.readAsString()).trim();
    if ((_token ?? '').length < 32) {
      throw StateError('Bridge token is invalid');
    }
  }

  Future<CrewsAppState> appState() async {
    final data = await _getJson('/app-state');
    final raw = data['state'];
    if (raw is Map<String, dynamic>) return CrewsAppState.fromJson(raw);
    return CrewsAppState.fallback();
  }

  Future<CrewsAppState> savePreferences({
    required Map<String, dynamic> claudeOrchestration,
    required List<CustomClient> customClients,
    required Map<String, dynamic> displayPreferences,
    required Map<String, dynamic> handoffPreferences,
    required Map<String, dynamic> memoryPreferences,
    String? codexSandbox,
    // The two instruction blocks the bridge adds to every prompt. Optional so
    // an older caller that does not pass them leaves them untouched rather
    // than resetting them.
    bool? pqpwStandard,
    bool? replyShape,
  }) async {
    final data = await _postJson('/app-preferences', {
      'claude_orchestration': claudeOrchestration,
      'custom_clients': customClients.map((client) => client.toJson()).toList(),
      'display_preferences': displayPreferences,
      'handoff_preferences': handoffPreferences,
      'memory_preferences': memoryPreferences,
      'codex_sandbox': ?codexSandbox,
      'pqpw_standard': ?pqpwStandard,
      'reply_shape': ?replyShape,
    });
    final raw = data['state'];
    if (raw is Map<String, dynamic>) return CrewsAppState.fromJson(raw);
    return appState();
  }

  /// Put setup off without marking it done — it returns on a later open,
  /// up to the bridge's deferral cap. v4.7.1.
  Future<CrewsAppState> deferOnboarding() async {
    final data = await _postJson('/onboarding/defer', const {});
    final raw = data['state'];
    if (raw is Map<String, dynamic>) return CrewsAppState.fromJson(raw);
    return appState();
  }

  Future<CrewsAppState> completeOnboarding() async {
    final data = await _postJson('/onboarding/complete', const {});
    final raw = data['state'];
    if (raw is Map<String, dynamic>) return CrewsAppState.fromJson(raw);
    return appState();
  }

  Future<CrewsAppState> saveWorkspaceState({
    required List<CrewsSession> tabs,
    required int activeIndex,
    required bool splitViewEnabled,
    String? splitLeftSessionId,
    String? splitRightSessionId,
    Map<String, List<Map<String, dynamic>>> queuedPromptsBySession = const {},

    /// Sessions whose queue is held. Saved so holding a message and then
    /// reopening the app does not fire it immediately.
    List<String> heldQueueSessionIds = const [],
  }) async {
    final data = await _postJson('/workspace-state', {
      'tabs': tabs.map((session) {
        final json = session.toWorkspaceTabJson();
        final queued = queuedPromptsBySession[session.id];
        if (queued != null && queued.isNotEmpty) {
          json['queued_prompts'] = queued;
        }
        if (heldQueueSessionIds.contains(session.id)) {
          json['queue_held'] = true;
        }
        return json;
      }).toList(),
      'active_index': activeIndex,
      'split_view_enabled': splitViewEnabled,
      'split_left_session_id': splitLeftSessionId ?? '',
      'split_right_session_id': splitRightSessionId ?? '',
    });
    final raw = data['state'];
    if (raw is Map<String, dynamic>) return CrewsAppState.fromJson(raw);
    return appState();
  }

  Future<KeysFile> keys() async {
    final data = await _getJson('/keys');
    return KeysFile.fromJson(data);
  }

  /// Read-only: never deletes, migrates or writes anything. Recursive byte
  /// totals for app data and unique registered project mirrors.
  Future<StorageSummary> storageSummary() async {
    final data = await _getJson('/storage-summary');
    return StorageSummary.fromJson(data);
  }

  Future<KeysFile> addKey({
    required String service,
    required String name,
    required String value,
  }) async {
    final data = await _postJson('/keys/add', {
      'service': service,
      'name': name,
      'value': value,
    });
    return KeysFile.fromJson(data);
  }

  Future<KeysFile> deleteKey({
    required String service,
    required String name,
  }) async {
    final data = await _postJson('/keys/delete', {
      'service': service,
      'name': name,
    });
    return KeysFile.fromJson(data);
  }

  Future<KeyEnvWriteResult> writeKeyToEnv({
    required String service,
    required String name,
    required String targetPath,
    required String envName,
  }) async {
    final data = await _postJson('/keys/write-env', {
      'service': service,
      'name': name,
      'target_path': targetPath,
      'env_name': envName,
    });
    return KeyEnvWriteResult.fromJson(data);
  }

  Future<List<ConnectorStatus>> connectors({bool refresh = false}) async {
    final data = await _getJson(
      '/connectors',
      query: refresh ? {'refresh': '1'} : null,
    );
    final raw = data['connectors'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ConnectorStatus.fromJson)
        .toList();
  }

  /// Is there a newer Crews than the one running? The bridge reads a published
  /// manifest at most hourly; it never downloads or installs anything.
  Future<AppUpdate> appUpdate() async {
    final data = await _getJson('/app/update');
    return AppUpdate.fromJson(data);
  }

  /// Downloads the published AppImage, checks it against its checksum and
  /// swaps it in. Returns (ok, message). Only ever called from the Update
  /// button, and the bridge refuses while any chat is working.
  Future<(bool, String)> installAppUpdate() async {
    final data = await _postJson('/app/update/install', {});
    final ok = data['ok'] == true;
    final message = ok
        ? (data['message'] ?? 'Installed.').toString()
        : (data['error'] ?? 'Update failed.').toString();
    return (ok, message);
  }

  Future<List<ClientUpdate>> clientUpdates() async {
    final data = await _postJson('/client/updates', {});
    final raw = data['updates'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ClientUpdate.fromJson)
        .toList();
  }

  Future<ClientUpdateResult> updateClient(String key) async {
    final data = await _postJson('/client/update', {'key': key});
    return ClientUpdateResult.fromJson(data);
  }

  /// Crews self-updating dropdowns (v3.8.5): each installed CLI's own
  /// discovered (or static-fallback) model/effort options, cached
  /// server-side and refreshed on a detected CLI version change. Callers
  /// merge this onto their existing agent options with
  /// [mergeAgentOptionsWithFallback] — never replace outright — so a
  /// failed/partial fetch can't empty a dropdown.
  Future<List<AgentOption>> modelDiscovery({bool refresh = false}) async {
    final data = await _getJson(
      '/client/models',
      query: refresh ? {'refresh': '1'} : null,
    );
    final raw = data['agents'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(AgentOption.fromJson)
        .where((option) => option.key.isNotEmpty)
        .toList();
  }

  /// Is this a model the installed CLI actually knows about? Backs the
  /// Custom… box (v4.3.3). `checkable` false means there was nothing
  /// authoritative to check against, so the name is accepted as typed.
  Future<ModelCheck> checkModel(String agent, String model) async {
    final data = await _getJson(
      '/client/models/check',
      query: {'agent': agent, 'model': model},
    );
    return ModelCheck.fromJson(data);
  }

  /// Each client's MCP servers and whether they're switched on (v4.3.3).
  /// Read from the clients' own configs, so a server added or removed
  /// outside Crews shows up without anything here changing.
  Future<List<ClientToolset>> clientTools() async {
    final data = await _getJson('/client/tools');
    final raw = data['clients'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ClientToolset.fromJson)
        .where((entry) => entry.key.isNotEmpty)
        .toList();
  }

  Future<List<ClientToolset>> toggleClientTool({
    required String agent,
    required String name,
    required bool enabled,
  }) async {
    final data = await _postJson('/client/tools/toggle', {
      'agent': agent,
      'name': name,
      'enabled': enabled,
    });
    final raw = data['clients'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ClientToolset.fromJson)
        .where((entry) => entry.key.isNotEmpty)
        .toList();
  }

  Future<UsageLimits> usageLimits(String agent) async {
    final data = await _getJson('/limits', query: {'agent': agent});
    return UsageLimits.fromJson(data);
  }

  /// BUILD 68: the saved-session prompt-cache result for one agent. The backend
  /// computes it; this only picks the agent's entry out of the answer.
  Future<PromptCacheStats> promptCacheStats(String agent) async {
    final data = await _getJson('/cache-stats');
    final agents = data['agents'];
    final entry = agents is Map ? agents[agent] : null;
    return PromptCacheStats.fromJson(
      entry is Map<String, dynamic> ? entry : const <String, dynamic>{},
    );
  }

  Future<UsageBreakdown> usageBreakdown(String agent, String window) async {
    final data = await _getJson(
      '/limits/breakdown',
      query: {'agent': agent, 'window': window},
    );
    return UsageBreakdown.fromJson(data);
  }

  Future<void> startConnectorAuth({
    required String connector,
    String clientId = '',
    String clientSecret = '',
  }) async {
    await _postJson('/connectors/auth', {
      'connector': connector,
      'client_id': clientId,
      'client_secret': clientSecret,
    });
  }

  Future<void> setConnectorToken({
    required String connector,
    required String token,
  }) async {
    await _postJson('/connectors/token', {
      'connector': connector,
      'token': token,
    });
  }

  Future<List<CrewsSession>> sessions({String scope = 'primary'}) async {
    final data = await _getJson('/sessions', query: {'scope': scope});
    final raw = data['sessions'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(CrewsSession.fromJson)
        .where((session) => session.id.isNotEmpty)
        .toList();
  }

  /// The same /sessions response as [sessions], plus its L4 corruption
  /// -warning summary, parsed together through [SessionListResult].
  Future<SessionListResult> sessionList({String scope = 'primary'}) async {
    final data = await _getJson('/sessions', query: {'scope': scope});
    return SessionListResult.fromJson(data);
  }

  // BUILD 41: acknowledges the preserved-copy recovery notice whose
  // identity is `noticeId` (the exact value /sessions last reported).
  // Normal authenticated POST transport -- the backend rejects a
  // stale/mismatched identity with 409 rather than acknowledging unseen
  // new recovery data, which surfaces here as a thrown HttpException.
  Future<void> acknowledgeRecoveryNotice(String noticeId) async {
    await _postJson('/state/recovery/seen', {'notice_id': noticeId});
  }

  Future<List<CrewsProject>> projects() async {
    final data = await _getJson('/projects');
    final raw = data['projects'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(CrewsProject.fromJson)
        .where((project) => project.root.isNotEmpty)
        .toList();
  }

  Future<ProjectOpenResult> createProject({
    required String name,
    String root = '',
    String agent = 'claude',
    String model = '',
    String effort = 'Default',
  }) async {
    final cleanRoot = root.trim();
    final data = await _postJson('/projects/create', {
      'name': name,
      'root': cleanRoot,
      'agent': agent,
      'model': model,
      'effort': effort,
      // Never turn a typo in an existing-folder registration into a new
      // directory. Directory creation is reserved for Crews-managed projects.
      'create_dir': cleanRoot.isEmpty,
      // Registering/opening a folder is a project action, not a chat action.
      // A session is created only through the explicit "New chat" affordance.
      'open': false,
    });
    return ProjectOpenResult.fromJson(data);
  }

  // Folders on disk that look like projects but aren't registered yet —
  // the "Create or register" dialog offers these as one-click buttons.
  // v4.6.5.
  Future<List<ProjectCandidate>> discoverProjects() async {
    final data = await _getJson('/projects/discover');
    final raw = data['candidates'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ProjectCandidate.fromJson)
        .toList();
  }

  Future<ProjectOpenResult> createProjectChat({
    required String root,
    String agent = 'claude',
    String model = '',
    String effort = 'Default',
    String title = '',
  }) async {
    final data = await _postJson('/projects/open', {
      'root': root,
      'new_chat': true,
      'agent': agent,
      'model': model,
      'effort': effort,
      // Blank means "number it for me"; the bridge picks the next free one.
      'title': title,
    });
    return ProjectOpenResult.fromJson(data);
  }

  /// Persist a session's continuation queue with the SESSION, so closing a
  /// tab or restarting the app can never drop it. v4.7.1.
  Future<void> saveSessionQueue(
    String sessionId,
    List<Map<String, dynamic>> queued,
  ) async {
    await _postJson('/session/queue', {
      'session_id': sessionId,
      'queued_prompts': queued,
    });
  }

  /// Pair two sessions as Relay Mode's Architect and Builder. Always both
  /// sides in one call, never one at a time — see /session/relay.
  Future<void> pairRelay({
    required String architectSessionId,
    required String builderSessionId,
  }) async {
    await _postJson('/session/relay', {
      'architect_session_id': architectSessionId,
      'builder_session_id': builderSessionId,
    });
  }

  /// Clear a session's Relay pairing. Clears its partner too — a pair with
  /// only one side named is not a pair.
  Future<void> unpairRelay(String sessionId) async {
    await _postJson('/session/relay', {'unpair_session_id': sessionId});
  }

  Future<void> importSession(String sessionId, {bool imported = true}) async {
    await _postJson('/session/import', {
      'session_id': sessionId,
      'imported': imported,
    });
  }

  Future<List<CrewsMessage>> messages(String id) async {
    final data = await _getJson('/session/messages', query: {'id': id});
    final raw = data['messages'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(CrewsMessage.fromJson)
        .toList();
  }

  // True while the bridge is still running a turn for this session — even
  // with no app window attached (a detached turn). v4.6.4.
  Future<bool> turnActive(String id) async {
    final data = await _getJson('/turn/active', query: {'id': id});
    return data['running'] == true;
  }

  // Every session the bridge is running a turn for RIGHT NOW, whether or
  // not this window started it. The close prompt asks this, so detached
  // work still gets the "keep working?" ask. v4.6.4.
  Future<List<String>> activeTurnSessionIds() async {
    final data = await _getJson('/turn/active');
    final raw = data['session_ids'];
    if (raw is! List) return const [];
    return raw.whereType<String>().where((id) => id.isNotEmpty).toList();
  }

  /// Both halves of the same two-second poll: which turns are running, and
  /// what work is still running that no longer has a turn behind it.
  Future<
    ({
      List<String> activeIds,
      List<BackgroundJob> jobs,
      bool restartPending,
      String runningVersion,
      List<MachineCrash> crashes,
    })
  >
  activeTurnsAndJobs() async {
    final data = await _getJson('/turn/active');
    final rawIds = data['session_ids'];
    final rawJobs = data['background_jobs'];
    return (
      activeIds: rawIds is List
          ? rawIds.whereType<String>().where((id) => id.isNotEmpty).toList()
          : const <String>[],
      jobs: rawJobs is List
          ? rawJobs
                .whereType<Map<String, dynamic>>()
                .map(BackgroundJob.fromJson)
                .where((job) => job.id.isNotEmpty)
                .toList()
          : const <BackgroundJob>[],
      restartPending: data['restart_pending'] == true,
      runningVersion: (data['running_version'] ?? '').toString(),
      crashes: data['crashes'] is List
          ? (data['crashes'] as List)
                .whereType<Map<String, dynamic>>()
                .map(MachineCrash.fromJson)
                .where((crash) => crash.id.isNotEmpty && crash.text.isNotEmpty)
                .toList()
          : const <MachineCrash>[],
    );
  }

  /// Dismiss one crash notice. It stays on screen until this is called.
  Future<void> dismissCrash(String id) async {
    await _postJson('/machine/crash/seen', {'id': id});
  }

  /// Dismiss the whole crash list in one go.
  Future<void> dismissAllCrashes() async {
    await _postJson('/machine/crash/seen', {'all': true});
  }

  Future<List<WorkLogEntry>> workLog(String id) async {
    final data = await _getJson('/session/work-log', query: {'id': id});
    final raw = data['entries'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(WorkLogEntry.fromJson)
        .toList();
  }

  Future<List<ArtifactEntry>> artifacts(String id) async {
    final data = await _getJson('/session/artifacts', query: {'id': id});
    final raw = data['artifacts'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ArtifactEntry.fromJson)
        .toList();
  }

  Future<List<ArtifactEntry>> storeArtifacts(
    String sessionId,
    List<String> paths,
  ) async {
    final data = await _postJson('/session/artifacts/store', {
      'session_id': sessionId,
      'paths': paths,
    });
    final raw = data['artifacts'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ArtifactEntry.fromJson)
        .toList();
  }

  Future<List<ArtifactEntry>> pasteArtifacts(String sessionId) async {
    final data = await _postJson('/session/artifacts/paste', {
      'session_id': sessionId,
    });
    final raw = data['artifacts'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ArtifactEntry.fromJson)
        .toList();
  }

  Future<ArtifactEntry> renameArtifact({
    required String sessionId,
    required String path,
    required String name,
  }) async {
    final data = await _postJson('/session/artifacts/rename', {
      'session_id': sessionId,
      'path': path,
      'name': name,
    });
    return _artifactFromResponse(data, '/session/artifacts/rename');
  }

  Future<List<ArtifactEntry>> deleteArtifact(
    String sessionId,
    String path,
  ) async {
    final data = await _postJson('/session/artifacts/delete', {
      'session_id': sessionId,
      'path': path,
    });
    final raw = data['artifacts'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(ArtifactEntry.fromJson)
        .toList();
  }

  Future<ProjectMemorySnapshot> projectMemory({
    required String sessionId,
    required String cwd,
  }) async {
    final data = await _getJson(
      '/project-state',
      query: {'session_id': sessionId, 'cwd': cwd},
    );
    final raw = data['state'];
    if (raw is Map<String, dynamic>) return ProjectMemorySnapshot.fromJson(raw);
    return ProjectMemorySnapshot.empty();
  }

  Future<ProjectFilesSnapshot> projectFiles({
    required String root,
    String mode = 'code',
  }) async {
    final data = await _getJson(
      '/project/files',
      query: {'root': root, 'mode': mode},
    );
    return ProjectFilesSnapshot.fromJson(data);
  }

  /// Move one file into another folder inside the same project.
  /// Returns the new path; throws with the reason if the move is refused.
  Future<String> moveProjectFile({
    required String root,
    required String from,
    required String toDir,
  }) async {
    final data = await _postJson('/project/move', {
      'root': root,
      'from': from,
      'to_dir': toDir,
    });
    if (data['ok'] != true) {
      throw Exception((data['error'] ?? 'move failed').toString());
    }
    return (data['path'] ?? '').toString();
  }

  /// Run the project's own tests, build or checks. Returns a short result.
  Future<Map<String, dynamic>> runProjectTask({
    required String root,
    String task = 'test',
  }) async {
    final data = await _postJson('/project/task', {'root': root, 'task': task});
    return data;
  }

  Future<ProjectFilePreview> projectFilePreview({
    required String root,
    required String path,
  }) async {
    final data = await _getJson(
      '/project/file-preview',
      query: {'root': root, 'path': path},
    );
    return ProjectFilePreview.fromJson(data);
  }

  // Worksheet #4: manual edits from the unlocked viewer. The server keeps a
  // one-time original snapshot per file so `revertProjectFile` always undoes
  // ALL hand edits, even after a restart.
  Future<ProjectFileSaveResult> saveProjectFile({
    required String root,
    required String path,
    required String content,
    required String expectedSha256,
  }) async {
    final data = await _postJson('/project/file/save', {
      'root': root,
      'path': path,
      'content': content,
      'expected_sha256': expectedSha256,
    });
    return ProjectFileSaveResult.fromJson(data);
  }

  /// Writes one forwarded Relay Mode reply's full text to `RELAY_LOG/` in
  /// the project root -- Crews's own write, no agent involved, so the
  /// composer can carry a short pointer instead of the full paragraph.
  /// Returns the project-root-relative path that was written.
  Future<String> writeRelayLog({
    required String root,
    required int number,
    required String fromRole,
    required String text,
  }) async {
    final data = await _postJson('/relay/log/write', {
      'root': root,
      'number': number,
      'from_role': fromRole,
      'text': text,
    });
    return (data['path'] ?? '').toString();
  }

  /// Marks the most recent Start/Complete reply THIS session forwarded to
  /// its partner -- disk-persisted (2026-09-11) so a GUI restart can't
  /// forget it and re-forward already-sent work as if it were new.
  Future<void> markRelayForwarded({
    required String sessionId,
    required String key,
  }) async {
    await _postJson('/session/relay-forwarded', {
      'session_id': sessionId,
      'key': key,
    });
  }

  /// BUILD 52 correction: the durable, atomic one-time claim of "the
  /// starting instruction for this crew/pair has been sent". Narrow and
  /// single-purpose -- not a generic session-field patch, and never
  /// overloads `markRelayForwarded`'s field. Returns whether THIS call won
  /// the claim and the durable timestamp (existing or freshly set).
  Future<({bool claimed, String sentAt})> claimRelayStart({
    required String sessionId,
  }) async {
    final data = await _postJson('/session/relay-start-claim', {
      'session_id': sessionId,
    });
    return (
      claimed: data['claimed'] == true,
      sentAt: (data['sent_at'] ?? '').toString(),
    );
  }

  Future<String> revertProjectFile({
    required String root,
    required String path,
    String snapshotId = 'original',
  }) async {
    final data = await _postJson('/project/file/revert', {
      'root': root,
      'path': path,
      'id': snapshotId,
    });
    return (data['content'] ?? '').toString();
  }

  /// Restore points for a hand-edited file, newest first, original last.
  Future<List<FileRestorePoint>> projectFileSnapshots({
    required String root,
    required String path,
  }) async {
    final data = await _getJson(
      '/project/file/snapshots',
      query: {'root': root, 'path': path},
    );
    final raw = data['snapshots'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(FileRestorePoint.fromJson)
        .toList();
  }

  /// What restoring that point would change, versus the file right now.
  Future<List<FileDiffRow>> projectFileDiff({
    required String root,
    required String path,
    required String snapshotId,
  }) async {
    final data = await _getJson(
      '/project/file/diff',
      query: {'root': root, 'path': path, 'id': snapshotId},
    );
    final raw = data['rows'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(FileDiffRow.fromJson)
        .toList();
  }

  Future<bool> projectFileRevertable({
    required String root,
    required String path,
  }) async {
    try {
      final data = await _getJson(
        '/project/file/revertable',
        query: {'root': root, 'path': path},
      );
      return data['revertable'] == true;
    } catch (_) {
      return false;
    }
  }

  /// The tail of a background job's own log.
  Future<String> backgroundJobLog({
    required String sourceId,
    required String jobId,
  }) async {
    final data = await _postJson('/worker/background/log', {
      'source_id': sourceId,
      'job_id': jobId,
    });
    return (data['log'] ?? '').toString();
  }

  /// Run a finished job's OWN command again. Never anything new.
  Future<void> rerunBackgroundJob({
    required String sourceId,
    required String jobId,
  }) async {
    await _postJson('/worker/background/rerun', {
      'source_id': sourceId,
      'job_id': jobId,
    });
  }

  /// Dismiss an ended background row once it has been read.
  Future<void> markBackgroundJobSeen({
    required String sourceId,
    required String jobId,
  }) async {
    await _postJson('/worker/background/seen', {
      'source_id': sourceId,
      'job_id': jobId,
    });
  }

  Future<List<WorkerJob>> workerJobs({
    required String sourceId,
    bool includeHistory = true,
  }) async {
    final data = await _postJson('/worker/list', {
      'source_id': sourceId,
      'include_history': includeHistory,
    });
    final raw = data['jobs'] ?? data['sessions'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(WorkerJob.fromJson)
        .where((job) => job.id.isNotEmpty)
        .toList();
  }

  Future<WorkerSpawnResult> spawnWorker({
    required String sourceId,
    required String prompt,
    required String agent,
    required String model,
    required String effort,
  }) async {
    final data = await _postJson('/worker/spawn', {
      'source_id': sourceId,
      'prompt': prompt,
      'agent': agent,
      'model': model,
      'effort': effort,
    });
    return WorkerSpawnResult.fromJson(data);
  }

  /// Answers a question the RUNNING turn asked, straight into that turn.
  ///
  /// Returns false when the turn cannot take one (not a resident Claude, the
  /// turn already ended), so the caller can fall back to the queue instead of
  /// losing the text.
  Future<bool> sayIntoLiveTurn(String sessionId, String text) async {
    try {
      final data = await _postJson('/turn/say', {
        'session_id': sessionId,
        'text': text,
      });
      return data['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopMessage(String sessionId) async {
    await _postJson('/stop', {'session_id': sessionId});
  }

  Future<List<PermissionRequest>> pendingPermissions(String sessionId) async {
    final data = await _getJson(
      '/session/permission-requests',
      query: {'session_id': sessionId},
    );
    final raw = data['requests'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(PermissionRequest.fromJson)
        .where((request) => request.id.isNotEmpty)
        .toList();
  }

  Future<void> respondToPermission({
    required String requestId,
    required bool allow,
    String message = '',
  }) async {
    await _postJson('/session/permission-response', {
      'request_id': requestId,
      'behavior': allow ? 'allow' : 'deny',
      'message': message,
    });
  }

  // --- Command-surface endpoints (terminal-replacement plan, Phases 2-4) ---

  Future<CrewsSession> resetContext(String sessionId) async {
    final data = await _postJson('/session/reset-context', {
      'session_id': sessionId,
    });
    return _sessionFromResponse(data, '/session/reset-context');
  }

  /// A "send directive" from an action endpoint (compact/review/init):
  /// {ok, mode, message, note}. When mode == 'send' the client runs `message`
  /// through the normal send flow; otherwise `note` explains why it can't.
  Future<Map<String, dynamic>> commandDirective(
    String path,
    String sessionId,
  ) async {
    return _postJson(path, {'session_id': sessionId});
  }

  Future<List<Map<String, dynamic>>> mcpList(String agent) async {
    final data = await _getJson('/mcp/list', query: {'agent': agent});
    final raw = data['servers'];
    if (raw is! List) return [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> agentDoctor(String agent) async {
    final data = await _getJson('/agent/doctor', query: {'agent': agent});
    final raw = data['checks'];
    if (raw is! List) return [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> hooksList(String agent) async {
    final data = await _getJson('/hooks/list', query: {'agent': agent});
    final raw = data['hooks'];
    if (raw is! List) return [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  /// Per-session file-level traceability: files the agent read/wrote, plus the
  /// backend's authoritative totals (which cover the full set even when the
  /// returned list is capped).
  Future<FileActivityResult> fileActivity(String sessionId) async {
    final data = await _getJson(
      '/session/file-activity',
      query: {'session_id': sessionId},
    );
    return FileActivityResult.fromJson(data);
  }

  Future<GitDiffResult> gitDiff(String sessionId) async {
    final data = await _getJson(
      '/project/git-diff',
      query: {'session_id': sessionId},
    );
    return GitDiffResult.fromJson(data);
  }

  Future<void> writeProjectMemory({
    required String sessionId,
    required String content,
  }) async {
    await _postJson('/project/memory', {
      'session_id': sessionId,
      'content': content,
    });
  }

  /// Move a session to a kanban board column (persisted on the session).
  Future<void> setKanbanPhase({
    required String sessionId,
    required String phase,
  }) async {
    await _postJson('/session/kanban-phase', {
      'session_id': sessionId,
      'phase': phase,
    });
  }

  /// Commit the worker's current worktree state onto its branch.
  Future<WorktreeActionResult> commitWorktree(String sessionId) async {
    final data = await _postJson('/worktree/commit', {'session_id': sessionId});
    return WorktreeActionResult.fromJson(data);
  }

  /// Commit pending worker changes, then merge the worker branch into the
  /// source repo's current branch (aborts + reports on conflict).
  Future<WorktreeActionResult> mergeWorktree(String sessionId) async {
    final data = await _postJson('/worktree/merge', {'session_id': sessionId});
    return WorktreeActionResult.fromJson(data);
  }

  /// Reject a worker's work: salvage its full delta to Artifacts, remove the
  /// worktree, and delete its branch (the session is kept).
  Future<WorktreeActionResult> discardWorktree(String sessionId) async {
    final data = await _postJson('/worktree/discard', {
      'session_id': sessionId,
    });
    return WorktreeActionResult.fromJson(data);
  }

  Future<CrewsSession> deployHandoff({
    required String sessionId,
    required String title,
    required String agent,
    required String model,
    required String effort,
  }) async {
    final data = await _postJson('/handoff/deploy', {
      'session_id': sessionId,
      'title': title,
      'agent': agent,
      'model': model,
      'effort': effort,
    });
    return _sessionFromResponse(data, '/handoff/deploy');
  }

  Future<CrewsSession> deployHandoffToExisting({
    required String sessionId,
    required String targetSessionId,
  }) async {
    final data = await _postJson('/handoff/deploy-existing', {
      'session_id': sessionId,
      'target_session_id': targetSessionId,
    });
    return _sessionFromResponse(data, '/handoff/deploy-existing');
  }

  Future<TerminalSnapshot> startTerminal({
    required String workspaceId,
    required String cwd,
    int cols = 120,
    int rows = 32,
  }) async {
    final data = await _postJson('/terminal/start', {
      'workspace_id': workspaceId,
      'cwd': cwd,
      'cols': cols,
      'rows': rows,
    });
    return TerminalSnapshot.fromJson(data);
  }

  Future<TerminalSnapshot> terminalOutput({
    required String workspaceId,
    required int cursor,
  }) async {
    final data = await _getJson(
      '/terminal/output',
      query: {'workspace_id': workspaceId, 'cursor': '$cursor'},
    );
    return TerminalSnapshot.fromJson(data);
  }

  Future<void> writeTerminal({
    required String workspaceId,
    required String data,
  }) async {
    await _postJson('/terminal/write', {
      'workspace_id': workspaceId,
      'data': data,
    });
  }

  Future<void> resizeTerminal({
    required String workspaceId,
    int cols = 120,
    int rows = 32,
  }) async {
    await _postJson('/terminal/resize', {
      'workspace_id': workspaceId,
      'cols': cols,
      'rows': rows,
    });
  }

  Future<void> stopTerminal(String workspaceId) async {
    await _postJson('/terminal/stop', {'workspace_id': workspaceId});
  }

  Future<void> loadNativeTranscript(String id) async {
    await _postJson('/history/load', {'session_id': id});
  }

  Future<NativeHistorySyncResult> syncNativeHistory() async {
    final data = await _postJson('/history/sync', {});
    return NativeHistorySyncResult.fromJson(data);
  }

  Future<CrewsSession> createSession({
    required String agent,
    required String model,
    required String effort,
    required String cwd,
    required String title,
  }) async {
    final data = await _postJson('/session/create', {
      'agent': agent,
      'model': model,
      'effort': effort,
      'cwd': cwd,
      'title': title,
      'free_chat': true,
    });
    return _sessionFromResponse(data, '/session/create');
  }

  Future<CrewsSession> updateSession({
    required String sessionId,
    String? title,
    String? model,
    String? effort,
  }) async {
    final payload = <String, dynamic>{'session_id': sessionId};
    if (title != null) payload['title'] = title;
    if (model != null) payload['model'] = model;
    if (effort != null) payload['effort'] = effort;
    final data = await _postJson('/session/update', payload);
    return _sessionFromResponse(data, '/session/update');
  }

  /// Make the owner's projects folder, only when they have asked for it.
  Future<String> createProjectsHome(String path) async {
    final data = await _postJson('/projects-home/create', {'path': path});
    return (data['path'] ?? '').toString();
  }

  /// Create the per-client rules files this project is missing.
  ///
  /// Claude reads CLAUDE.md, Codex reads AGENTS.md, Gemini reads GEMINI.md.
  /// Existing files are never replaced. Returns the names actually written.
  Future<List<String>> writeAgentRules(String root) async {
    final data = await _postJson('/project/rules/write', {'root': root});
    final written = data['written'];
    return written is List
        ? written.map((e) => e.toString()).toList()
        : const [];
  }

  Future<void> deleteSession(String sessionId) async {
    await _postJson('/session/delete', {'session_id': sessionId});
  }

  Stream<Map<String, dynamic>> send({
    required String sessionId,
    required String message,
    List<String> attachments = const [],
    required String model,
    required String effort,
    String viewContext = '',
    // BUILD 53 correction: the stable Relay handoff-admission key (see
    // relayHandoffAdmissionKey() in lib/logic.dart). Left out of the
    // payload entirely when empty -- an ordinary owner send's wire shape
    // is completely unchanged, matching the backend's own unconditional
    // `if handoff_admission_key:` guard.
    String handoffAdmissionKey = '',
  }) async* {
    final request = await _client.postUrl(_uri('/send'));
    _addAuth(request);
    request.headers.contentType = ContentType.json;
    final bodyBytes = utf8.encode(
      jsonEncode({
        'session_id': sessionId,
        'message': message,
        'attachments': attachments,
        'model': model,
        'effort': effort,
        // What the user can see on screen right now, so "the folder icon in
        // the viewer" means something to an agent that cannot look.
        'view_context': viewContext,
        if (handoffAdmissionKey.isNotEmpty)
          'handoff_admission_key': handoffAdmissionKey,
      }),
    );
    // Without an explicit contentLength, HttpClientRequest defaults to
    // chunked transfer-encoding — the backend's plain http.server only
    // understands Content-Length-delimited bodies, so every POST silently
    // arrived empty (server-side Content-Length header was simply absent).
    request.contentLength = bodyBytes.length;
    request.add(bodyBytes);
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = await utf8.decodeStream(response);
      throw HttpException('POST /send failed ${response.statusCode}: $body');
    }
    await for (final line
        in response.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      final value = jsonDecode(line);
      if (value is Map<String, dynamic>) yield value;
    }
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    final request = await _client.getUrl(_uri(path, query: query));
    _addAuth(request);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('GET $path failed ${response.statusCode}: $body');
    }
    final value = jsonDecode(body);
    if (value is Map<String, dynamic>) return value;
    throw FormatException('Bridge returned non-object JSON for $path');
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> payload,
  ) async {
    final request = await _client.postUrl(_uri(path));
    _addAuth(request);
    request.headers.contentType = ContentType.json;
    final bodyBytes = utf8.encode(jsonEncode(payload));
    // See send(): must set contentLength explicitly or HttpClientRequest
    // falls back to chunked transfer-encoding, which the backend can't parse.
    request.contentLength = bodyBytes.length;
    request.add(bodyBytes);
    final response = await request.close();
    final body = await utf8.decodeStream(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('POST $path failed ${response.statusCode}: $body');
    }
    final value = jsonDecode(body);
    if (value is Map<String, dynamic>) return value;
    throw FormatException('Bridge returned non-object JSON for $path');
  }

  Uri _uri(String path, {Map<String, String>? query}) {
    return Uri.http('$_bridgeHost:$port', path, query);
  }

  void _addAuth(HttpClientRequest request) {
    final token = _token;
    if (token == null || token.isEmpty) {
      throw StateError('Bridge token has not been loaded');
    }
    request.headers.set('X-Crews-Token', token);
  }

  CrewsSession _sessionFromResponse(Map<String, dynamic> data, String path) {
    final raw = data['session'];
    if (raw is Map<String, dynamic>) return CrewsSession.fromJson(raw);
    throw FormatException('Bridge returned no session for $path');
  }

  ArtifactEntry _artifactFromResponse(Map<String, dynamic> data, String path) {
    final raw = data['artifact'];
    if (raw is Map<String, dynamic>) return ArtifactEntry.fromJson(raw);
    throw FormatException('Bridge returned no artifact for $path');
  }
}

/// One point a hand-edited file can be returned to (worksheet follow-up:
/// a stack of restore points instead of a single all-or-nothing revert).
class FileRestorePoint {
  const FileRestorePoint({
    required this.id,
    required this.isOriginal,
    required this.savedAt,
    required this.added,
    required this.removed,
  });

  final String id;
  final bool isOriginal;
  final String savedAt;
  final int added;
  final int removed;

  factory FileRestorePoint.fromJson(Map<String, dynamic> json) {
    return FileRestorePoint(
      id: (json['id'] ?? '').toString(),
      isOriginal: json['is_original'] == true,
      savedAt: (json['saved_at'] ?? '').toString(),
      added: (json['added'] as num?)?.toInt() ?? 0,
      removed: (json['removed'] as num?)?.toInt() ?? 0,
    );
  }

  String get label =>
      isOriginal ? 'Original - before any manual edit' : savedAt;
  String get changeLabel => added == 0 && removed == 0
      ? 'identical to the file now'
      : '+$added  −$removed';
}

/// One line of the before/after preview.
class FileDiffRow {
  const FileDiffRow({required this.type, required this.text});

  final String type; // add | del | ctx | hunk
  final String text;

  factory FileDiffRow.fromJson(Map<String, dynamic> json) => FileDiffRow(
    type: (json['type'] ?? 'ctx').toString(),
    text: (json['text'] ?? '').toString(),
  );
}

/// Result of an Crews self-update check.
class AppUpdate {
  const AppUpdate({
    required this.installed,
    required this.latest,
    required this.updateAvailable,
    required this.downloadUrl,
    required this.notes,
    required this.error,
    required this.canInstall,
    required this.installKind,
  });

  final String installed;
  final String latest;
  final bool updateAvailable;
  final String downloadUrl;
  final String notes;
  final String error;

  /// True only when this is an AppImage install and the published release has
  /// a checksummed AppImage — the two conditions for updating in place.
  final bool canInstall;

  /// 'appimage' or 'manual'.
  final String installKind;

  factory AppUpdate.fromJson(Map<String, dynamic> json) => AppUpdate(
    installed: (json['installed'] ?? '').toString(),
    latest: (json['latest'] ?? '').toString(),
    updateAvailable: json['update_available'] == true,
    downloadUrl: (json['download_url'] ?? '').toString(),
    notes: (json['notes'] ?? '').toString(),
    error: (json['error'] ?? '').toString(),
    canInstall: json['can_install'] == true,
    installKind: (json['install_kind'] ?? 'manual').toString(),
  );

  String get summary {
    if (error.isNotEmpty) {
      return 'Could not check right now - $error';
    }
    if (updateAvailable) {
      return 'Version $latest is available (you have $installed).';
    }
    if (latest.isEmpty) {
      return 'No update information published yet.';
    }
    return 'You are up to date (version $installed).';
  }
}
