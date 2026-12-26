# Dart scripting

Use [`tool/packaging/package_release.dart`](../tool/packaging/package_release.dart) and [`tool/packaging/release_source/`](../tool/packaging/release_source/) as the model for project Dart scripts.

## Keep the entrypoint readable

`main` should parse inputs, run named domain steps in sequence, keep `await` explicit, and map failures to clear stderr output and exit codes:

```dart
Future<void> main(List<String> arguments) async {
  try {
    final root = File.fromUri(Platform.script).parent.parent;
    final archive = releaseSourceArchive(arguments, root);
    final release = await buildLinuxRelease(root);
    await packageReleaseSource(root, release.bundle, archive, release.record);
    stdout.writeln('Packaged release source: ${archive.path}');
  } catch (error) {
    stderr.writeln('Release source: $error');
    exitCode = error is FormatException ? 64 : 1;
  }
}
```

## Group code by responsibility

| File | Responsibility |
| --- | --- |
| `package_release.dart` | CLI arguments, top-level build/archive sequence, exit status |
| `release_source/linux_build.dart` | Flutter subprocess boundary, notices, built-bundle inventory |
| `release_source/build_record.dart` | Typed source/build records and JSON serialization |
| `release_source/source_inputs.dart` | Git state, resolved runtime packages, SDK provenance |
| `release_source/source_archive.dart` | Source pairing checks, staging, manifests, cleanup |
| `release_source/source_files.dart` | File copying, permissions, symlinks, checksums, `tar` calls |
| `release_source/rebuild_instructions.dart` | `REBUILD.md` template shipped in the archive |

## Guidelines for scripts

- Name operations, parameters, and errors for what they mean, not how shell flags spell them.
- Decode JSON and external process output at the boundary, passing typed records, `File`s, and `Directory`s between steps instead of raw `Map` casts.
- Use Dart enums for named choices and convert to CLI or protocol strings at the subprocess boundary.
- Split files only for real responsibilities (such as a subprocess wrapper or archive staging). Short scripts can stay in one file—avoid `utils` grab-bags, one-line forwarding wrappers, or custom CLI frameworks.
- Preserve input validation, timeouts, exit codes, temporary-directory cleanup, and the existing `LegionControlClient` hardware boundary.
