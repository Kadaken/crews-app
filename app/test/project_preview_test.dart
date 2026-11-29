import 'dart:convert';
import 'dart:io';

import 'package:crews_app/project_preview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detects godot project, newest build binary, and web build', () async {
    final dir = await Directory.systemTemp.createTemp('preview-test');
    addTearDown(() => dir.delete(recursive: true));
    final root = dir.path;
    File('$root/project.godot').writeAsStringSync('[application]');
    Directory('$root/web').createSync();
    File('$root/web/index.html').writeAsStringSync('<html></html>');
    Directory('$root/build').createSync();
    final older = File('$root/build/Game-old.x86_64')..writeAsStringSync('old');
    final newer = File('$root/build/Game.x86_64')..writeAsStringSync('new');
    // Backups / windows builds / non-executables are skipped.
    File('$root/build/Game.exe').writeAsStringSync('win');
    File('$root/build/Game.x86_64.bak').writeAsStringSync('bak');
    File('$root/build/notes.txt').writeAsStringSync('not executable');
    Process.runSync('chmod', ['+x', older.path, newer.path]);
    older.setLastModifiedSync(DateTime(2026, 1, 1));
    newer.setLastModifiedSync(DateTime(2026, 7, 1));

    final targets = projectPreviewTargets(root);
    expect(targets.isGodotProject, isTrue);
    expect(targets.hasWebBuild, isTrue);
    expect(targets.binaryName, 'Game.x86_64');

    final empty = await Directory.systemTemp.createTemp('preview-empty');
    addTearDown(() => empty.delete(recursive: true));
    expect(projectPreviewTargets(empty.path).isEmpty, isTrue);
  });

  test('preview url store round-trips and clears', () async {
    final dir = await Directory.systemTemp.createTemp('preview-urls');
    addTearDown(() => dir.delete(recursive: true));
    final store = PreviewUrlStore(path: '${dir.path}/urls.json');
    expect(store.urlFor('/tmp/p'), '');
    store.setUrl('/tmp/p', 'https://play.example.com');
    expect(store.urlFor('/tmp/p'), 'https://play.example.com');
    store.setUrl('/tmp/p', '');
    expect(store.urlFor('/tmp/p'), '');
  });

  test('preview settings create a missing per-user config directory', () async {
    final dir = await Directory.systemTemp.createTemp('preview-config');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/nested/config/urls.json';
    final store = PreviewUrlStore(path: path);

    store.setUrl('/tmp/p', 'https://play.example.com');

    expect(File(path).existsSync(), isTrue);
    expect(store.urlFor('/tmp/p'), 'https://play.example.com');
  });

  test(
    'command store round-trips; saved command beats detected binary',
    () async {
      final dir = await Directory.systemTemp.createTemp('preview-cmds');
      addTearDown(() => dir.delete(recursive: true));
      final store = PreviewCommandStore(path: '${dir.path}/cmds.json');
      store.setCommand('/tmp/p', 'wayfinder');
      expect(store.commandFor('/tmp/p'), 'wayfinder');

      const targets = ProjectPreviewTargets(
        isGodotProject: true,
        binaryPath: '/tmp/p/build/Game.x86_64',
        binaryName: 'Game.x86_64',
        hasWebBuild: false,
      );
      // Saved command wins.
      final withCommand = resolveRunTarget('wayfinder', targets);
      expect(withCommand.kind, 'command');
      expect(withCommand.target, 'wayfinder');
      // No command → auto-detected binary.
      final noCommand = resolveRunTarget('', targets);
      expect(noCommand.kind, 'binary');
      expect(noCommand.label, 'Game.x86_64');
      // Neither → no Run button.
      const none = ProjectPreviewTargets(
        isGodotProject: false,
        binaryPath: '',
        binaryName: '',
        hasWebBuild: false,
      );
      expect(resolveRunTarget('', none).kind, '');
    },
  );

  test('run commands go through the shell this platform actually has', () {
    // Windows port: there is no bash there; cmd carries the user's PATH the
    // same way a login bash does on Linux.
    final argv = previewShellCommand('godot --path .');
    expect(argv.last, 'godot --path .');
    if (Platform.isWindows) {
      expect(argv, ['cmd', '/c', 'godot --path .']);
    } else {
      expect(argv, ['bash', '-lc', 'godot --path .']);
    }
  });

  test('only http(s) urls are launchable', () {
    expect(isLaunchablePreviewUrl('https://x.dev'), isTrue);
    expect(isLaunchablePreviewUrl('http://localhost:8080'), isTrue);
    expect(isLaunchablePreviewUrl('file:///etc/passwd'), isFalse);
    expect(isLaunchablePreviewUrl('steam://run/1'), isFalse);
    expect(isLaunchablePreviewUrl(''), isFalse);
  });

  test('boot state round-trips and survives a missing file (v4.2.3)', () async {
    final dir = await Directory.systemTemp.createTemp('boot-state');
    addTearDown(() => dir.delete(recursive: true));
    final store = UiBootState(path: '${dir.path}/ui-boot-state.json');
    // No cache yet → empty, never throws.
    final empty = store.read();
    expect(empty.scope, '');
    expect(empty.sidebarCollapsed, isFalse);
    store.write(
      scope: 'project',
      projectRoot: '/tmp/demo',
      sidebarCollapsed: true,
    );
    final restored = store.read();
    expect(restored.scope, 'project');
    expect(restored.projectRoot, '/tmp/demo');
    expect(restored.sidebarCollapsed, isTrue);
  });

  test('a collapsed sidebar round-trips false too, not just true', () async {
    final dir = await Directory.systemTemp.createTemp('boot-state');
    addTearDown(() => dir.delete(recursive: true));
    final store = UiBootState(path: '${dir.path}/ui-boot-state.json');
    store.write(
      scope: 'project',
      projectRoot: '/tmp/demo',
      sidebarCollapsed: true,
    );
    store.write(
      scope: 'project',
      projectRoot: '/tmp/demo',
      sidebarCollapsed: false,
    );
    expect(store.read().sidebarCollapsed, isFalse);
  });

  test(
    'a legacy boot-state file written before sidebar_collapsed existed restores false',
    () async {
      final dir = await Directory.systemTemp.createTemp('boot-state');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/ui-boot-state.json';
      File(path).writeAsStringSync(
        jsonEncode({'scope': 'project', 'project_root': '/tmp/demo'}),
      );
      final store = UiBootState(path: path);
      final restored = store.read();
      expect(restored.scope, 'project');
      expect(restored.sidebarCollapsed, isFalse);
    },
  );

  test(
    'a malformed sidebar_collapsed value restores false, not a crash',
    () async {
      final dir = await Directory.systemTemp.createTemp('boot-state');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/ui-boot-state.json';
      File(path).writeAsStringSync(
        jsonEncode({
          'scope': 'project',
          'project_root': '/tmp/demo',
          'sidebar_collapsed': 'yes',
        }),
      );
      final store = UiBootState(path: path);
      final restored = store.read();
      expect(restored.scope, 'project');
      expect(restored.sidebarCollapsed, isFalse);
    },
  );
}
