import 'dart:io';

import 'package:crews_app/platform_paths.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('home path prefers HOME and ignores blank values', () {
    expect(
      userHomeDirectory({
        'HOME': '/home/alex',
        'USERPROFILE': r'C:\Users\Alex',
      }),
      '/home/alex',
    );
    expect(
      userHomeDirectory({'HOME': '  ', 'USERPROFILE': r'C:\Users\Alex'}),
      r'C:\Users\Alex',
    );
  });

  test('home path supports Windows drive and path fallback', () {
    expect(
      userHomeDirectory({'HOMEDRIVE': 'C:', 'HOMEPATH': r'\Users\Alex'}),
      r'C:\Users\Alex',
    );
    expect(userHomeDirectory(const {}), isEmpty);
  });

  test('config path never contains a literal null home', () {
    expect(
      crewsConfigDirectory({'USERPROFILE': r'C:\Users\Alex'}),
      r'C:\Users\Alex/.config/crews',
    );
    expect(crewsConfigDirectory(const {}), isEmpty);
  });

  test('CREWS_CONFIG_DIR wins over a Unix-shaped home', () {
    expect(
      crewsConfigDirectory({
        'HOME': '/home/alex',
        'CREWS_CONFIG_DIR': '/tmp/crews-test-root',
      }),
      '/tmp/crews-test-root',
    );
  });

  test('CREWS_CONFIG_DIR wins over a Windows-shaped home', () {
    expect(
      crewsConfigDirectory({
        'USERPROFILE': r'C:\Users\Alex',
        'CREWS_CONFIG_DIR': r'C:\crews-test-root',
      }),
      r'C:\crews-test-root',
    );
  });

  test(
    'a blank or whitespace CREWS_CONFIG_DIR falls back to the default',
    () {
      for (final blank in const ['', '   ', '\t\n']) {
        expect(
          crewsConfigDirectory({
            'HOME': '/home/alex',
            'CREWS_CONFIG_DIR': blank,
          }),
          '/home/alex/.config/crews',
        );
      }
    },
  );

  test('the bridge token path is the selected root plus bridge-token', () {
    expect(
      crewsBridgeTokenPath({
        'HOME': '/home/alex',
        'CREWS_CONFIG_DIR': '/tmp/crews-test-root',
      }),
      '/tmp/crews-test-root/bridge-token',
    );
    expect(
      crewsBridgeTokenPath({'HOME': '/home/alex'}),
      '/home/alex/.config/crews/bridge-token',
    );
    expect(crewsBridgeTokenPath(const {}), isEmpty);
  });

  group('desktop open command', () {
    test('uses the desktop opener this platform actually has', () {
      final argv = desktopOpenCommand('/tmp/example.png');
      expect(argv, isNotEmpty);
      if (Platform.isWindows) {
        expect(argv.first, 'cmd');
      } else if (Platform.isMacOS) {
        expect(argv.first, 'open');
      } else {
        expect(argv.first, 'xdg-open');
      }
    });

    test('the target is always the last argument', () {
      const target = '/tmp/a file with spaces.png';
      expect(desktopOpenCommand(target).last, target);
    });

    test('windows keeps the empty slot that start reads as a window title', () {
      // Without it, `start "C:\path with space"` opens nothing and names a
      // window instead. The empty argument is what makes the path a path.
      final argv = desktopOpenCommand(r'C:\Users\someone\a file.png');
      if (!Platform.isWindows) return;
      expect(argv[2], 'start');
      expect(argv[3], '');
      expect(argv.length, 5);
    });

    test('a link is passed through unchanged', () {
      const url = 'https://example.com/page?a=1&b=2';
      expect(desktopOpenCommand(url).last, url);
    });
  });
}
