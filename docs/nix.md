# NixOS guide

## Run or install

Build or launch the native Nix package on `x86_64-linux` without FUSE or AppImage extraction:

```bash
nix build .#frontend
nix run .#frontend
```

For a full NixOS system install (desktop app, `lsof`, iGPU-only boot unit, and post-hibernate graphics hook), import `inputs.legion.nixosModules.default`, where `inputs.legion` points to this repository's flake. Enable Polkit and install `legion_cli` in the system profile so the privileged helper can verify root ownership:

```nix
security.polkit.enable = true;
environment.systemPackages = [ pkgs.lenovo-legion ];
```

To uninstall, remove the module and rebuild. If no other package manages graphics boot support, clear any pending or default policy with `sudo rm -f /var/lib/legion-graphics/igpu-only-request /var/lib/legion-graphics/boot-default`.

## Local AppImage

Build an AppImage locally from the Nix flake without Docker:

```bash
nix build .#appimage --print-out-paths
```

Run `./result` with `appimage-run ./result` on NixOS, or directly on hosts with FUSE and `glibc` 2.44+. Use the Ubuntu 22.04 container build in [the AppImage guide](appimage.md) for published releases (`glibc` 2.35 baseline).

## Maintenance and VM checks

Build the Nix source companion archive:

```bash
nix build .#frontend-source
```

After updating `pubspec.yaml` or `pubspec.lock`, regenerate the JSON manifests used by Nix's pure evaluator:

```bash
nix develop -c bash tool/packaging/update_nix_metadata.sh
nix build .#checks.x86_64-linux.nix-metadata
```

Run the disposable NixOS VM desktop and control-helper check:

```bash
nix build .#checks.x86_64-linux.frontend-package --print-build-logs
```
