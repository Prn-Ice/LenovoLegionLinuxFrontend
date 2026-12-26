# CI and releases

## Pull request checks

`main` requires pull requests with up-to-date history and two passing GitHub checks:

- `Conventional Commits` (`.github/workflows/conventional-commits.yml`) — validates the PR title and every new commit subject against the types in [Contributing](../CONTRIBUTING.md#make-a-change).
- `pull-request / osv-scan` (`.github/workflows/osv-scanner.yml`) — scans dependencies for known vulnerabilities.

Locally, enable `.githooks/pre-push` (`git config --local core.hooksPath .githooks`) to check Hive code generation, `flutter analyze`, and `flutter test` before pushing. `tool/ci/ci_build_changes.sh` skips `--tags tooling` tests when a branch only touches app or documentation files.

## Source companion archives

To build a Linux release bundle with third-party notices and a matching reproducible source archive from a clean worktree:

```bash
tool/packaging/package_release.sh --output build/release/legion-frontend-source.tar.gz
```

The archive bundles tracked app source, resolved runtime Dart dependency sources, `SOURCE-MANIFEST.json` (commit, lockfile and bundle checksums, and Flutter SDK provenance), and `REBUILD.md`. Flutter SDK binaries and host system libraries are identified by version and hash rather than copied into the archive.

## Prepare and publish a tag release

1. On a release branch, update `pubspec.yaml` and regenerate the Nix lock manifests:

   ```bash
   nix run .#tag -- --prepare 0.1.0-alpha.7+1
   ```

   Commit, push, and merge the PR into `main`.

2. Check out the merged `main` commit and push a signed `v*` tag (using the version before `+`, such as `v0.1.0-alpha.7`):

   ```bash
   nix run .#tag -- --push
   ```

Pushing a `v*` tag runs `.github/workflows/release.yml`, which:

1. Runs static analysis, Dart/C++ unit tests, and native Linux desktop integration journeys.
2. Builds the Ubuntu 22.04 `.AppImage` and Debian `.deb` with their source archives and manifests.
3. Boots disposable Ubuntu 22.04 and NixOS QEMU VMs to test installation, desktop launch, Polkit helper sessions, and clean exit.
4. Verifies every digest in `SHA256SUMS`, generates grouped release notes from Conventional Commits, and publishes the GitHub release (marking `-alpha`, `-beta`, and `-rc` tags as prereleases).
