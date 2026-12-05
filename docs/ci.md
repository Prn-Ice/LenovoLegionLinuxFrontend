# CI checks and caching

Pull requests run `Conventional Commits` and `OSV-Scanner`. Pushing a `v*`
release tag runs the full test, build, VM acceptance, and release workflow in
[`.github/workflows/release.yml`](../.github/workflows/release.yml).

## Pull requests and branch protection

The public repository uses GitHub Free branch protection on `main`:

- Require a pull request before merging, without requiring another person's
  approval.
- Require the PR branch to be up to date with `main` and required checks to
  pass.
- Apply these rules to administrators as well; block force pushes and branch
  deletion.

Required status checks on `main`:

- `Conventional Commits` ([`.github/workflows/conventional-commits.yml`](../.github/workflows/conventional-commits.yml))
- `pull-request / osv-scan` ([`.github/workflows/osv-scanner.yml`](../.github/workflows/osv-scanner.yml))

`conventional-commits.yml` checks PR titles on opening, reopening, edits, and
pushes, and validates every new non-merge commit subject against the allowed
types in [Contributing](../CONTRIBUTING.md#make-a-change). Squash-only merges use
the PR title as their default commit subject.

OSV scans pull requests and runs a full scan every Monday or when triggered
manually.

## Local pre-push checks

Enable the repository hook once per clone (`git config --local core.hooksPath .githooks`).
Before pushing, `.githooks/pre-push` runs `flutter pub get --enforce-lockfile`,
`dart run build_runner build` (checking `lib` for uncommitted generated diffs),
`flutter analyze`, and `flutter test --no-pub --concurrency=1`.

[`tool/ci/ci_build_changes.sh`](../tool/ci/ci_build_changes.sh) checks whether
changed or untracked paths touch tooling, packaging, native code, or test
configuration (`tooling=true|false`). When `tooling=false`, app-only branches
skip `--tags tooling` tests locally; release tags always run every test.

## Tag release workflow

Pushing a signed `v*` tag triggers [`.github/workflows/release.yml`](../.github/workflows/release.yml)
with five `ubuntu-latest` jobs and two disposable QEMU VMs:

1. `test`: Verifies the tag against `pubspec.yaml`, checks generated Hive sources,
   runs `flutter analyze`, `flutter test`, shell support and guard tests, native
   CMake/`ctest` + `probe_control.dart`, and Linux desktop integration journeys.
2. `build-packages`: Builds the Debian package and AppImage (and their source
   companions) inside the pinned Ubuntu 22.04 Docker builder.
3. `accept-ubuntu`: Boots one Ubuntu 22.04 QEMU VM and tests the AppImage
   (FUSE and extraction, without host GTK) followed by the Debian package
   (install, launch, helper session, upgrade, and purge).
4. `accept-nixos`: Builds the Nix frontend, source archive, and flake checks,
   then boots one NixOS QEMU VM to run helper bootstrap checks, Nix frontend
   acceptance, and official `appimage-run` acceptance (X11 and Wayland).
5. `publish`: Collects the checked packages and VM evidence, verifies all
   hashes and manifests with `tool/packaging/release_workflow.dart`, and
   publishes the GitHub release. Only `publish` receives `contents: write`.

Use GitHub's **Re-run failed jobs** or `gh run rerun RUN_ID --failed` to retry a
failed release run while keeping successful build artifacts.

## Download caches

- `subosito/flutter-action` caches the pinned Flutter SDK and pub downloads in
  `test`. Dependency resolution enforces `pubspec.lock`.
- `build-packages` caches the pinned Flutter tarball and AppImage runtime
  sources and verifies every SHA-256 before building.
- `accept-ubuntu` fetches Ubuntu's official checksum list, keys its cloud-image
  cache by that SHA-256, and verifies the image before booting a fresh overlay.
  VM state is never cached.

## Local checks

```bash
nix develop --command flutter test test/tool
nix develop --command flutter analyze
nix shell --inputs-from . nixpkgs#actionlint --command actionlint
bash test/tool/distro_evidence_test.sh
```

Expect the selector fixtures, download-cache fixtures, analysis, workflow lint,
and evidence-retention checks to pass. Live cache restoration, release artifact
downloads, and merge enforcement need GitHub Actions runs.
