import 'dart:io';

/// Resolves the signed-in user's home without assuming a Unix-only `HOME`.
///
/// Flutter desktop inherits `USERPROFILE` on Windows even when `HOME` is not
/// defined. Keeping this in one place prevents clean Windows accounts from
/// accidentally producing paths such as `null/.config/...`.
String userHomeDirectory([Map<String, String>? environment]) {
  final values = environment ?? Platform.environment;
  for (final key in const ['HOME', 'USERPROFILE']) {
    final value = (values[key] ?? '').trim();
    if (value.isNotEmpty) return value;
  }
  final drive = (values['HOMEDRIVE'] ?? '').trim();
  final path = (values['HOMEPATH'] ?? '').trim();
  if (drive.isNotEmpty && path.isNotEmpty) return '$drive$path';
  return '';
}

/// Crews's per-user configuration root, shared with the local bridge.
///
/// A nonblank `CREWS_CONFIG_DIR` wins over the home-derived default -- a
/// repo build under that override must read and write the same isolated
/// root the Python backend does, never the installed app's real profile.
String crewsConfigDirectory([Map<String, String>? environment]) {
  final values = environment ?? Platform.environment;
  final override = (values['CREWS_CONFIG_DIR'] ?? '').trim();
  if (override.isNotEmpty) return override;
  final home = userHomeDirectory(environment);
  return home.isEmpty ? '' : '$home/.config/crews';
}

/// The bridge token file under the currently selected config root.
String crewsBridgeTokenPath([Map<String, String>? environment]) {
  final root = crewsConfigDirectory(environment);
  return root.isEmpty ? '' : '$root/bridge-token';
}

/// The command line that hands a file, folder or link to the desktop, the way a
/// double click would.
///
/// Each desktop has its own name for this. Windows routes it through the command
/// processor's `start`, which needs an empty first argument: `start` reads a
/// leading quoted value as the window title, so without the empty slot a path
/// containing a space would open nothing and silently name a window instead.
List<String> desktopOpenCommand(String target) {
  if (Platform.isWindows) return ['cmd', '/c', 'start', '', target];
  if (Platform.isMacOS) return ['open', target];
  return ['xdg-open', target];
}

/// Opens `target` with the desktop's normal handler. Detached, so the app is
/// never held up by whatever opens.
Future<void> openWithDesktop(String target) async {
  final clean = target.trim();
  if (clean.isEmpty) return;
  final argv = desktopOpenCommand(clean);
  await Process.start(
    argv.first,
    argv.sublist(1),
    mode: ProcessStartMode.detached,
  );
}
