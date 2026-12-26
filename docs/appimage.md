# AppImage guide

## Run

Make the downloaded `.AppImage` executable and launch it:

```bash
chmod +x legion-frontend-*.AppImage
./legion-frontend-*.AppImage
```

Standard launch requires FUSE (`/dev/fuse` and `fusermount3` or `fusermount`). Without FUSE, extract and run `./legion-frontend-*.AppImage --appimage-extract` followed by `./squashfs-root/AppRun`.

On NixOS, enable standard AppImage support in your system configuration and launch with `appimage-run` (or directly when `binfmt` is enabled):

```nix
programs.appimage = {
  enable = true;
  binfmt = true;
};
```

```bash
appimage-run ./legion-frontend-*.AppImage
```

To use **Settings → Startup → Start at login**, keep the `.AppImage` in a permanent path and reopen it once if you move or rename the file.

## Runtime and host requirements

The AppImage bundles Flutter, GTK 3, GLib, Pango, fonts, and a static `legion-control-helper` binary. It uses the host's:

- `glibc` 2.35 or newer, X11 or Wayland client libraries, and EGL/GLES graphics drivers
- `legion-laptop` kernel module and root-owned `legion_cli`
- `systemd`, Polkit, and a desktop authentication agent

Running the AppImage installs no persistent background services. To set up next-boot **Integrated graphics only** switching on the **GPU** page, your host `legion_cli` must support `graphics-mode boot-support` and system-wide `lsof`. Undo that setup from the **GPU** page (**Remove boot support**) or run `sudo legion_cli graphics-mode boot-support disable`.

## Build and test

For a quick local image without Docker, see [the Nix local AppImage build](nix.md#local-appimage).

Release AppImages build inside a pinned Ubuntu 22.04 Docker container from a clean Git worktree (requires Docker, Git, `jq`, and `curl`):

```bash
curl -fL https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.1-stable.tar.xz -o /tmp/flutter-3.50.1.tar.xz
bash tool/packaging/fetch_appimage_runtime.sh build/appimage-inputs
bash tool/packaging/build_appimage.sh /tmp/flutter-3.50.1.tar.xz build/appimage-inputs build/appimage-release
```

This produces the `.AppImage`, matching source archive, build manifest, and `SHA256SUMS`.

CI tests the artifact in Ubuntu 22.04 and NixOS QEMU VMs:

```bash
bash tool/ci/test_distro.sh /tmp/jammy.img "$checksum" build/ubuntu-acceptance build/deb-release build/appimage-release
bash tool/ci/test_appimage_nixos.sh build/appimage-release/*.AppImage build/appimage-nixos-qualification
```
