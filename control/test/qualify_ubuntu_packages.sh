#!/usr/bin/env bash
# Provision and qualify both the AppImage and Debian package in one Ubuntu 22.04 VM.
set -euo pipefail

virtual_machine="$(systemd-detect-virt --vm || true)"
if [[ $(id -u) != 0 || ! $virtual_machine =~ ^(qemu|kvm)$ ]]; then
  echo 'Package qualification requires the disposable QEMU VM.' >&2
  exit 1
fi
# shellcheck source=/dev/null
source /etc/os-release
if [[ $ID != ubuntu || $VERSION_ID != 22.04 ]]; then
  echo 'This check requires Ubuntu 22.04.' >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
# Keep libgtk-3-0 out until Phase 2 so AppImage tests verify bundled GTK.
apt-get install -y --no-install-recommends policykit-1 dbus jq util-linux \
  libgl1-mesa-dri libglx-mesa0 libegl1 libegl-mesa0 libgles2 \
  xvfb xauth xdotool fuse3 imagemagick tesseract-ocr

if ldconfig -p | grep -Fq 'libgtk-3.so.0'; then
  echo 'The AppImage phase must run without host GTK 3.' >&2
  exit 1
fi

printf 'legion-control-disposable-lifecycle-vm\n' > /etc/legion-control-lifecycle-test-vm
chmod 644 /etc/legion-control-lifecycle-test-vm
for user in approved denied challenge; do useradd -m -s /bin/bash "$user"; done

mkdir -p /etc/polkit-1/localauthority/50-local.d
# Ubuntu 22.04 uses Polkit's local-authority backend. These test-only decisions
# replace the desktop prompt inside the VM; production keeps the host policy.
cat > /etc/polkit-1/localauthority/50-local.d/legion-package-test.pkla <<'EOF'
[Approved fixture user]
Identity=unix-user:approved
Action=org.freedesktop.systemd1.manage-units
ResultAny=yes
ResultInactive=yes
ResultActive=yes

[Denied fixture user]
Identity=unix-user:denied
Action=org.freedesktop.systemd1.manage-units
ResultAny=no
ResultInactive=no
ResultActive=no

[Authentication without an agent]
Identity=unix-user:challenge
Action=org.freedesktop.systemd1.manage-units
ResultAny=auth_admin
ResultInactive=auth_admin
ResultActive=auth_admin
EOF

mkdir -p /root/deb-release /root/appimage-release /tmp/fixtures
tar -xzf /root/deb-release.tar.gz -C /root/deb-release
tar -xzf /root/appimage-release.tar.gz -C /root/appimage-release

manifests=(/root/deb-release/legion-frontend-*.json)
fixtures=/root/deb-release/vm-fixtures.tar.gz
[[ $(sha256sum "$fixtures" | cut -d' ' -f1) == "$(jq -r .vm_fixtures_sha256 "${manifests[0]}")" ]]
diff <(printf '%s\n' legion-helper-test-client legion_cli) <(tar -tzf "$fixtures" | sort -u)
# Refuse links, directories, and other archive entries before extracting bytes.
tar -tvzf "$fixtures" | awk 'substr($0,1,1) != "-" { exit 1 }'
for name in legion_cli legion-helper-test-client; do
  tar -xOzf "$fixtures" "$name" > "/tmp/fixtures/$name"
  chmod 755 "/tmp/fixtures/$name"
done
install -m755 /tmp/fixtures/legion_cli /usr/local/bin/legion_cli
install -m755 /tmp/fixtures/legion-helper-test-client /usr/local/bin/legion-helper-test-client

systemctl restart polkit.service
modprobe fuse
test -c /dev/fuse

mkdir -p /opt/legion-vm-tests
cp control/test/{appimage_test.sh,deb_test.sh,helper_session_test.sh,distro_test_support.sh,desktop_test_support.sh} /opt/legion-vm-tests/

# Phase 1: AppImage qualification (host has no GTK 3).
mkdir -p "/home/approved/AppImage with spaces"
cp -a /root/appimage-release/. "/home/approved/AppImage with spaces/"
chown -R approved:approved "/home/approved/AppImage with spaces"

# shellcheck source=control/test/appimage_evidence.sh
source control/test/appimage_evidence.sh
appimage_status=0
bash /opt/legion-vm-tests/appimage_test.sh "/home/approved/AppImage with spaces" || appimage_status=$?
retain_appimage_evidence /home/approved /root/appimage-qualification.tar.gz "$appimage_status"

# Clear AppImage screenshots/diagnostics so Debian evidence contains only Debian checks.
rm -f /home/approved/desktop-frame-*.png /home/approved/desktop-diagnostics-*.txt

# Phase 2: Debian package qualification on the same VM.
apt-get install -y --no-install-recommends \
  libgtk-3-0 gsettings-desktop-schemas desktop-file-utils appstream

# shellcheck source=control/test/deb_evidence.sh
source control/test/deb_evidence.sh
finish_deb() {
  local qualification_status=$? evidence_status=0
  trap - EXIT
  retain_deb_evidence /home/approved /root/deb-qualification.tar.gz "$qualification_status" || evidence_status=$?
  exit "$evidence_status"
}
trap finish_deb EXIT

bash /opt/legion-vm-tests/deb_test.sh /root/deb-release
dpkg-query -W systemd libc6 libgtk-3-0 libglib2.0-0 libpolkit-gobject-1-0 > /home/approved/deb-versions.txt
cp /root/deb-release/legion-frontend-*.json /home/approved/deb-release-manifest.json
cp /etc/os-release /home/approved/deb-os-release
