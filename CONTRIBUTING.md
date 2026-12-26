# Contributing

Report bugs and discuss changes in [GitHub issues](https://github.com/Prn-Ice/LenovoLegionLinuxFrontend/issues). Most development and tests run without Legion hardware, installed services, or root access.

## Set up

Linux builds compile the Flutter desktop app and the bundled C++ control helper (`control/`). You need:

- Flutter stable 3.50.1 or newer ([dependency notes](docs/dependencies.md))
- Clang or GCC, CMake 3.16+, Ninja, and `pkg-config`
- GTK 3, C++ standard-library, GLib/GIO, and Polkit development headers
- Bash, GNU coreutils, `jq`, Git, OpenSSH (`ssh-keygen`), `dpkg-deb`, SquashFS tools, `xvfb`, and `xauth` for tooling, packaging, and integration tests

On Debian or Ubuntu:

```bash
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev libstdc++-12-dev libglib2.0-dev libpolkit-gobject-1-dev xvfb xauth jq dpkg-dev squashfs-tools git openssh-client
```

On Nix or NixOS, run `nix develop` (or `direnv allow` with nix-direnv) to enter the pinned development shell. If updating `flake.lock` produces a GLib search-path warning, run `flutter clean` before rebuilding.

Clone the repository, resolve packages, and enable the pre-push hook:

```bash
git clone https://github.com/Prn-Ice/LenovoLegionLinuxFrontend.git
cd LenovoLegionLinuxFrontend
flutter pub get
git config --local core.hooksPath .githooks
```

The `.githooks/pre-push` hook verifies Hive code generation, `flutter analyze`, and `flutter test` before pushing.

## Test without hardware

Run static analysis and the unit and widget suite:

```bash
flutter analyze
flutter test
```

To skip packaging and Git-fixture tests while working on app code, run `flutter test --exclude-tags tooling` (or `--tags tooling` for tooling changes alone).

Build and test the native C++ control helper directly:

```bash
cmake -S control -B build/native -G Ninja -DBUILD_CONTROL_HELPER=ON
cmake --build build/native
ctest --test-dir build/native --output-on-failure
```

Run the full Linux desktop integration journeys against synthetic sysfs and service fixtures:

```bash
flutter pub get --enforce-lockfile
bash tool/ci/test_linux_journeys.sh
```

On a headless machine, prefix that command with `xvfb-run -a --server-args='-screen 0 1280x800x24'`. Do not run concurrent Flutter commands in the same checkout during integration journeys.

To capture widget screenshots for UI review:

```bash
flutter test test/visual_handoff_review_test.dart --dart-define=VISUAL_REVIEW=true
```

## Make a change

Use [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) for commit subjects and PR titles: `type(scope): description` (scope is optional). Allowed types:

`feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `build`, `ci`, `chore`, `style`, `revert`

Mark breaking changes with `!` (for example, `feat(control)!: require protocol v2`) or a `BREAKING CHANGE:` footer. Pull requests use squash merges with the PR title as the commit subject.

Follow the project guides when changing code:

- [Code patterns](.agents/skills/code-patterns/SKILL.md) for Dart, Riverbloc, and testing conventions
- [Page template](docs/page-template.md) and [error and feedback standard](docs/error-and-feedback-standard.md) for UI work
- [Model support](docs/model-support.md) when adding device or keyboard support

Route every privileged change through `LegionControlClient` and the C++ allow-list in `control/`. Never execute arbitrary root commands.

In your pull request, state what changed, what you tested, and what you could not verify.
