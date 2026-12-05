@Tags(['tooling'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/git_fixture.dart';

void main() {
  final script = File('tool/ci/ci_build_changes.sh').absolute.path;
  late Directory root;
  late GitFixture repository;
  late String base;

  String git(List<String> arguments) => repository.git(arguments);

  ProcessResult select({
    bool withBase = true,
    String? output,
    bool worktree = false,
    String? head,
  }) => Process.runSync(
    'bash',
    [
      script,
      if (withBase) ...['--base', base],
      if (worktree) '--worktree',
      if (head != null) ...['--head', head],
    ],
    workingDirectory: root.path,
    environment: {...repository.environment, 'GITHUB_OUTPUT': output ?? ''},
    includeParentEnvironment: false,
  );

  void commit() {
    git(['add', '-A']);
    git(['commit', '--allow-empty', '-m', 'fixture']);
  }

  void change(String name) {
    File('${root.path}/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync('input\n');
    commit();
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('ci-changes-');
    addTearDown(() => root.deleteSync(recursive: true));
    repository = GitFixture(root);
    addTearDown(repository.dispose);
    repository.initialize(name: 'CI test');
    commit();
    base = git(['rev-parse', 'HEAD']);
  });

  test('release calls enable tooling and append GitHub output', () {
    final output = File('${root.path}/output')
      ..writeAsStringSync('previous=yes\n');
    final result = select(withBase: false, output: output.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, 'tooling=true\n');
    expect(output.readAsStringSync(), 'previous=yes\ntooling=true\n');
  });

  test('invalid refs fail instead of skipping tooling checks', () {
    base = 'missing-commit';
    expect(select().exitCode, isNot(0));
  });

  test('app and documentation changes do not select tooling tests', () {
    for (final name in [
      'lib/features/fans/fans_page.dart',
      'test/features/fans/fans_page_test.dart',
      'assets/icon.svg',
      'README.md',
      'docs/nix.md',
    ]) {
      base = git(['rev-parse', 'HEAD']);
      change(name);
      final result = select();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, 'tooling=false\n', reason: name);
    }
  });

  test('tooling tests follow their scripts, fixtures, and shared inputs', () {
    for (final name in [
      'tool/check_commits.dart',
      'test/tool/check_commits_test.dart',
      'test/support/git_fixture.dart',
      'test/fixtures/git_fixture_probe.dart',
      'linux/CMakeLists.txt',
      '.githooks/pre-push',
      '.github/workflows/release.yml',
      'packaging/nix/frontend.nix',
      'control/commands.cpp',
      'control/CMakeLists.txt',
      'pubspec.lock',
      'flake.lock',
      'dart_test.yaml',
      'test/flutter_test_config.dart',
      'analysis_options.yaml',
    ]) {
      base = git(['rev-parse', 'HEAD']);
      change(name);
      final result = select();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, 'tooling=true\n', reason: name);
    }
  });

  test('renaming a tool into documentation still selects tooling tests', () {
    change('tool/old.dart');
    base = git(['rev-parse', 'HEAD']);
    Directory('${root.path}/docs').createSync();
    File('${root.path}/tool/old.dart').renameSync('${root.path}/docs/old.md');
    commit();
    expect(select().stdout, 'tooling=true\n');
  });

  test('worktree mode includes staged, unstaged, and untracked tooling', () {
    change('tool/existing.dart');
    base = git(['rev-parse', 'HEAD']);
    final existing = File('${root.path}/tool/existing.dart')
      ..writeAsStringSync('unstaged\n');
    expect(select().stdout, 'tooling=false\n');
    expect(select(worktree: true).stdout, 'tooling=true\n');
    git(['add', 'tool/existing.dart']);
    expect(select(worktree: true).stdout, 'tooling=true\n');
    commit();
    base = git(['rev-parse', 'HEAD']);
    existing.deleteSync();
    expect(select(worktree: true).stdout, 'tooling=true\n');
    git(['restore', 'tool/existing.dart']);
    File('${root.path}/tool/new.dart').writeAsStringSync('untracked\n');
    expect(select(worktree: true).stdout, 'tooling=true\n');
  });

  test('worktree mode leaves untracked app changes outside tooling', () {
    Directory('${root.path}/lib').createSync();
    File('${root.path}/lib/new.dart').writeAsStringSync('app\n');
    expect(select(worktree: true).stdout, 'tooling=false\n');
  });

  test('worktree mode rejects a conflicting head option', () {
    expect(select(worktree: true, head: base).exitCode, 2);
  });
}
