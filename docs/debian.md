# Debian and Ubuntu package

## Install and run

The `amd64` `.deb` installs the desktop app, bundled privileged control helper, desktop launcher, icons, license notices, and the `systemd` boot and sleep hooks for **Integrated graphics only** mode.

Install it with `apt` so runtime dependencies resolve automatically:

```bash
sudo apt install ./legion-linux-frontend_*_amd64.deb
legion_frontend
```

## Requirements

Hardware controls require:

- The `legion-laptop` kernel module and a root-owned `legion_cli`
- `systemd`, Polkit, and a desktop authentication agent
- NVIDIA drivers for discrete GPU readings and graphics switching

The app starts its bundled control helper when you approve a privileged change; closing the app ends that helper session.

## Uninstall

```bash
sudo apt purge legion-linux-frontend
```

If **Integrated graphics only** is active, switch back to **Hybrid** in the app before uninstalling, or run `sudo /usr/lib/legion_frontend/libexec/legion-control-helper --graphics-set hybrid`.

## Build

Build from a clean Git worktree using the pinned Ubuntu 22.04 Docker container (requires Docker, Git, `jq`, and `curl`):

```bash
curl -fL https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.1-stable.tar.xz -o /tmp/flutter-3.50.1.tar.xz
bash tool/packaging/build_deb.sh /tmp/flutter-3.50.1.tar.xz build/deb-release
```

This outputs the `.deb`, matching source archive, build manifest, and `SHA256SUMS`.
