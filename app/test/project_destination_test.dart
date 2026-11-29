// A new project must never be made inside the project that happens to be open,
// and the dialog must say where it WILL land before the button is pressed.
// Reported: "the folder path is dangerous. it shouldn't be creating a new
// project in the code op folder."
import 'package:crews_app/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('empty box means the projects folder, under the project name', () {
    expect(
      projectCreateDestination(
        name: 'Agent Check List',
        typedPath: '',
        projectsHome: '/home/example-user/Projects',
      ),
      '/home/example-user/Projects/agent-check-list',
    );
  });

  test('the open project is never inherited', () {
    // The old dialog prefilled the folder box with the active project's root,
    // so this is the exact failure being guarded: nothing typed must never
    // resolve to somewhere inside another project.
    final destination = projectCreateDestination(
      name: 'Agent Check List',
      typedPath: '',
      projectsHome: '/home/example-user/Projects',
    );
    expect(destination.contains('/codeop'), isFalse);
    expect(destination.startsWith('/home/example-user/Projects/'), isTrue);
  });

  test('a typed path is obeyed exactly', () {
    expect(
      projectCreateDestination(
        name: 'Whatever',
        typedPath: '/srv/work/thing',
        projectsHome: '/home/example-user/Projects',
      ),
      '/srv/work/thing',
    );
  });

  test('no projects folder set says so instead of guessing', () {
    expect(
      projectCreateDestination(name: 'Thing', typedPath: '', projectsHome: ''),
      '',
    );
  });

  test('folder names match the bridge rule', () {
    // These pairs are checked against commands.py in the bridge test suite.
    expect(projectFolderSlug('Agent Check List'), 'agent-check-list');
    expect(projectFolderSlug('  My App!!  '), 'my-app');
    expect(projectFolderSlug('Kill or Be Killed'), 'kill-or-be-killed');
    expect(projectFolderSlug('2026 Plans'), '2026-plans');
    expect(projectFolderSlug('!!!'), 'project');
    expect(projectFolderSlug(''), 'project');
  });
}
