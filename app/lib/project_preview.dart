// Project Viewer (v3.9.9) — per-project "run / open" targets.
//
// Requested: "the center screen to be able to have a view of whatever project,
// website or game we are working on, with a pop out window". Embedding a
// running Godot window inside Flutter isn't technically possible, so the
// viewer launches real pop-out windows: the game binary in its own window,
// the project's site (e.g. its CodeOp play URL) in the browser.
//
// Detection is filesystem-based and pure-ish (injectable root) so it's
// unit-testable with temp directories.

import 'dart:convert';
import 'dart:io';

import 'platform_paths.dart';

class ProjectPreviewTargets {
  const ProjectPreviewTargets({
    required this.isGodotProject,
    required this.binaryPath,
    required this.binaryName,
    required this.hasWebBuild,
  });

  final bool isGodotProject;
  // Newest executable under build/ (empty when none).
  final String binaryPath;
  final String binaryName;
  final bool hasWebBuild;

  bool get isEmpty => !isGodotProject && binaryPath.isEmpty && !hasWebBuild;
}

/// Newest executable file directly under `<root>/build`, skipping backups
/// and the OTHER platform's binaries. Symlinks resolve to
/// their target but keep the link's name, which is the name the user
/// recognises even when the real binary is called something else.
///
/// What counts as "executable" differs by system (Windows port): Linux has an
/// owner-execute permission bit and treats a `.exe` as a foreign artifact;
/// Windows has no such bit at all — there the `.exe` suffix IS the marker.
ProjectPreviewTargets projectPreviewTargets(String root) {
  final isGodot = File('$root/project.godot').existsSync();
  final hasWeb = File('$root/web/index.html').existsSync();
  var binaryPath = '';
  var binaryName = '';
  final buildDir = Directory('$root/build');
  if (buildDir.existsSync()) {
    DateTime newest = DateTime.fromMillisecondsSinceEpoch(0);
    for (final entity in buildDir.listSync(followLinks: true)) {
      final stat = entity.statSync();
      if (stat.type != FileSystemEntityType.file) continue;
      // Windows directory listings separate with `\`; Linux names never
      // contain one (Windows port — the split-on-/ alone left the full
      // `build\Game.exe` as the "name" there).
      var name = entity.path.split('/').last;
      if (Platform.isWindows) name = name.split(r'\').last;
      if (name.endsWith('.bak') ||
          name.endsWith('.pck') ||
          name.contains('.bak')) {
        continue;
      }
      final isExe = name.toLowerCase().endsWith('.exe');
      if (Platform.isWindows) {
        // No executable bit exists on Windows; the suffix is the marker.
        if (!isExe) continue;
      } else {
        // A Windows build sitting in a Linux tree isn't runnable here.
        if (isExe) continue;
        // Executable bit for owner.
        if ((stat.mode & 0x40) == 0) continue;
      }
      if (stat.modified.isAfter(newest)) {
        newest = stat.modified;
        binaryPath = entity.path;
        binaryName = name;
      }
    }
  }
  return ProjectPreviewTargets(
    isGodotProject: isGodot,
    binaryPath: binaryPath,
    binaryName: binaryName,
    hasWebBuild: hasWeb,
  );
}

/// Simple {root: value} JSON store under ~/.config/crews.
/// Backs the per-project saved site URL (`preview-urls.json`) and the
/// per-project run command (`preview-commands.json`, v3.10.0 — reported:
/// "every single app I've made with ai should have a way to be launched
/// from crews").
class _RootValueStore {
  _RootValueStore(this._path);

  final String _path;

  Map<String, String> readAll() {
    try {
      final raw = File(_path).readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
    } catch (_) {
      // Missing/corrupt file → empty store.
    }
    return {};
  }

  String valueFor(String root) => readAll()[root] ?? '';

  void setValue(String root, String value) {
    if (_path.isEmpty) return;
    final all = readAll();
    final clean = value.trim();
    if (clean.isEmpty) {
      all.remove(root);
    } else {
      all[root] = clean;
    }
    final file = File(_path);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(all));
  }
}

String _configPath(String name) {
  final root = crewsConfigDirectory();
  return root.isEmpty ? '' : '$root/$name';
}

class PreviewUrlStore {
  PreviewUrlStore({String? path})
    : _store = _RootValueStore(path ?? _configPath('preview-urls.json'));

  final _RootValueStore _store;

  String urlFor(String root) => _store.valueFor(root);
  void setUrl(String root, String url) => _store.setValue(root, url);
}

class PreviewCommandStore {
  PreviewCommandStore({String? path})
    : _store = _RootValueStore(path ?? _configPath('preview-commands.json'));

  final _RootValueStore _store;

  String commandFor(String root) => _store.valueFor(root);
  void setCommand(String root, String command) =>
      _store.setValue(root, command);
}

/// What the Run button should do: a saved run command wins over the
/// auto-detected build binary; empty label means no Run button.
({String kind, String label, String target}) resolveRunTarget(
  String savedCommand,
  ProjectPreviewTargets targets,
) {
  final command = savedCommand.trim();
  if (command.isNotEmpty) {
    // Label = the command's basename with shell quoting stripped (a quoted
    // path could make the button read `Run some-script.sh"` — v4.1.4).
    // Windows paths separate with `\` (Windows port); on Linux a backslash
    // is a legal filename character, so only Windows splits on it.
    var basename = command.split('/').last;
    if (Platform.isWindows) basename = basename.split(r'\').last;
    final label = basename.replaceAll('"', '').replaceAll("'", '').trim();
    return (
      kind: 'command',
      label: label.isEmpty ? command : label,
      target: command,
    );
  }
  if (targets.binaryPath.isNotEmpty) {
    return (
      kind: 'binary',
      label: targets.binaryName,
      target: targets.binaryPath,
    );
  }
  return (kind: '', label: '', target: '');
}

/// The argv that hands a saved run command to this system's shell.
///
/// Linux uses a login bash so PATH entries like ~/.local/bin resolve. Windows
/// has no bash (Windows port): the command processor fills the same role and
/// already carries the user's PATH, the way the Run box would.
List<String> previewShellCommand(String command) {
  if (Platform.isWindows) return ['cmd', '/c', command];
  return ['bash', '-lc', command];
}

/// Runs the saved project command detached through the user's shell (so
/// PATH entries like ~/.local/bin resolve), from the project root.
Future<void> launchPreviewCommand(String command, String root) async {
  final argv = previewShellCommand(command);
  await Process.start(
    argv.first,
    argv.sublist(1),
    workingDirectory: root,
    mode: ProcessStartMode.detached,
  );
}

/// Only http(s) URLs may be opened — anything else (file://, custom
/// schemes) is refused so a typo can't execute something unexpected.
bool isLaunchablePreviewUrl(String url) {
  final clean = url.trim();
  return clean.startsWith('http://') || clean.startsWith('https://');
}

/// Launches the project's game binary in its own (pop-out) window,
/// detached so closing Crews never kills the game.
Future<void> launchPreviewBinary(String binaryPath, String root) async {
  await Process.start(
    binaryPath,
    const [],
    workingDirectory: root,
    mode: ProcessStartMode.detached,
  );
}

/// Opens the saved preview URL in the system browser (pop-out window).
Future<void> launchPreviewUrl(String url) async {
  if (!isLaunchablePreviewUrl(url)) {
    throw ArgumentError('Preview URL must start with http:// or https://');
  }
  await openWithDesktop(url);
}

/// Remembers which view the app was last showing so the very first frame is
/// correct (v4.2.3 — reported: "it hangs on a conversation window before
/// switching to a project window"). Server preferences arrive a beat later;
/// this local file is read synchronously during initState.
class UiBootState {
  UiBootState({String? path})
    : _path = path ?? _configPath('ui-boot-state.json');

  final String _path;

  ({String scope, String projectRoot, bool sidebarCollapsed}) read() {
    try {
      final decoded = jsonDecode(File(_path).readAsStringSync());
      if (decoded is Map) {
        return (
          scope: (decoded['scope'] ?? '').toString(),
          projectRoot: (decoded['project_root'] ?? '').toString(),
          // Missing (legacy file, written before this field existed),
          // malformed, or absent all restore as false -- the sidebar's
          // original always-open default.
          sidebarCollapsed: decoded['sidebar_collapsed'] == true,
        );
      }
    } catch (_) {
      // No cache yet — the app just starts on its normal default.
    }
    return (scope: '', projectRoot: '', sidebarCollapsed: false);
  }

  void write({
    required String scope,
    required String projectRoot,
    required bool sidebarCollapsed,
  }) {
    try {
      File(_path).writeAsStringSync(
        jsonEncode({
          'scope': scope,
          'project_root': projectRoot,
          'sidebar_collapsed': sidebarCollapsed,
        }),
      );
    } catch (_) {
      // Losing this cache only costs a first-frame flash; never crash on it.
    }
  }
}
