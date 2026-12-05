#!/usr/bin/env bash
# Test the Debian package and AppImage together in one disposable Ubuntu VM.
set -euo pipefail

if [[ $# != 5 || ! $2 =~ ^[[:xdigit:]]{64}$ ]]; then
  echo 'Usage: bash tool/ci/test_distro.sh IMAGE SHA256 OUTPUT_DIRECTORY DEB_RELEASE APPIMAGE_RELEASE' >&2
  exit 64
fi

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tool/ci/distro_readiness.sh
source "$root/tool/ci/distro_readiness.sh"
image="$(realpath -- "$1")"
expected="$2"
output="$(realpath -m -- "$3")"
deb_release="$(realpath -- "$4")"
appimage_release="$(realpath -- "$5")"

for program in qemu-system-x86_64 qemu-img cloud-localds ssh scp ssh-keygen dart ss timeout; do
  if ! command -v "$program" >/dev/null; then
    echo "Required program is missing: $program" >&2
    exit 1
  fi
done
if ! printf '%s  %s\n' "$expected" "$image" | sha256sum --check --status; then
  echo "Cloud image checksum does not match: $image" >&2
  exit 1
fi
if [[ -e $output ]]; then
  echo "Output already exists: $output" >&2
  exit 1
fi

mkdir -p -- "$output/appimage-qualification" "$output/deb-ubuntu-qualification"
scratch="$(mktemp -d /tmp/legion-distro-vm.XXXXXXXX)"
vm_pid=
cleanup() {
  if [[ -n $vm_pid ]]; then
    kill "$vm_pid" 2>/dev/null || true
    wait "$vm_pid" 2>/dev/null || true
  fi
  rm -rf -- "$scratch"
}
trap cleanup EXIT

ssh-keygen -q -t ed25519 -N '' -f "$scratch/key"
public_key="$(cat "$scratch/key.pub")"
cat > "$scratch/user-data" <<EOF
#cloud-config
disable_root: false
ssh_pwauth: false
users:
  - name: root
    ssh_authorized_keys:
      - $public_key
EOF
printf 'instance-id: legion-distro-qualification\nlocal-hostname: legion-distro-vm\n' > "$scratch/meta-data"
cloud-localds "$scratch/seed.img" "$scratch/user-data" "$scratch/meta-data"
qemu-img create -q -f qcow2 -F qcow2 -b "$image" "$scratch/disk.qcow2" 8G

# Bind SSH to loopback. The cloud image and host filesystem are never mounted
# into the guest; source and release archives are copied over SSH.
port=
for ((attempt=0; attempt<100; attempt++)); do
  candidate=$(shuf -i 49152-65535 -n 1)
  listeners=$(ss -H -ltn "sport = :$candidate")
  if [[ -z $listeners ]]; then port=$candidate; break; fi
done
[[ -n $port ]] || { echo 'No unused SSH forwarding port found.' >&2; exit 1; }

accelerator=${LLLF_VM_ACCELERATOR:-}
if [[ -z $accelerator ]]; then
  accelerator=tcg
  if [[ -r /dev/kvm && -w /dev/kvm ]]; then accelerator=kvm; fi
fi
case "$accelerator" in
  kvm) vm_cpu=host ;;
  tcg) vm_cpu=Nehalem ;;
  *) echo 'LLLF_VM_ACCELERATOR must be kvm or tcg.' >&2; exit 64 ;;
esac

echo "Starting disposable Ubuntu VM with $accelerator, CPU $vm_cpu; logs: $output"
qemu-system-x86_64 -accel "$accelerator" -cpu "$vm_cpu" -m 2048 -smp 2 -display none \
  -serial "file:$output/serial.log" -monitor none -no-reboot \
  -drive "file=$scratch/disk.qcow2,if=virtio,format=qcow2" \
  -drive "file=$scratch/seed.img,if=virtio,format=raw,readonly=on" \
  -netdev "user,id=net,hostfwd=tcp:127.0.0.1:$port-:22" \
  -device virtio-net-pci,netdev=net > "$output/qemu.log" 2>&1 &
vm_pid=$!

ssh_options=(-i "$scratch/key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
  -o "UserKnownHostsFile=$scratch/known_hosts" -o ConnectTimeout=3 -o BatchMode=yes)
deadline=$((SECONDS + 180))
until ssh -o StrictHostKeyChecking=accept-new "${ssh_options[@]}" -p "$port" root@127.0.0.1 true 2>/dev/null; do
  if ! kill -0 "$vm_pid" 2>/dev/null || (( SECONDS >= deadline )); then
    echo "VM did not become ready; see $output/serial.log and qemu.log" >&2
    exit 1
  fi
  sleep 1
done

remote() { ssh "${ssh_options[@]}" -p "$port" root@127.0.0.1 "$@"; }
wait_for_cloud_init 180 ssh "${ssh_options[@]}" -p "$port" root@127.0.0.1

LLLF_QUALIFICATION_COMMIT="$(git -C "$root" rev-parse HEAD)"
LLLF_QUALIFICATION_MODIFIED="$(git -C "$root" status --porcelain -- control packaging tool LICENSE THIRD_PARTY_NOTICES.md)"
tar -czf "$output/native-source.tar.gz" -C "$root" control packaging LICENSE THIRD_PARTY_NOTICES.md
tar -czf "$scratch/deb-release.tar.gz" -C "$deb_release" .
tar -czf "$scratch/appimage-release.tar.gz" -C "$appimage_release" .
scp "${ssh_options[@]}" -P "$port" \
  "$output/native-source.tar.gz" \
  "$scratch/deb-release.tar.gz" \
  "$scratch/appimage-release.tar.gz" \
  root@127.0.0.1:/root/

set +e
remote "mkdir /root/source && tar -xzf /root/native-source.tar.gz -C /root/source && cd /root/source && timeout 1800 bash control/test/qualify_ubuntu_packages.sh" 2>&1 | tee "$output/qualification.log"
qualification_status=${PIPESTATUS[0]}
set -e

journal_status=0
appimage_transfer_status=0
deb_transfer_status=0
timeout 60 ssh "${ssh_options[@]}" -p "$port" root@127.0.0.1 \
  'journalctl -b --no-pager' > "$output/journal.log" 2>&1 || journal_status=$?
timeout 180 scp "${ssh_options[@]}" -P "$port" \
  root@127.0.0.1:/root/appimage-qualification.tar.gz \
  "$output/appimage-qualification/" > "$output/appimage-evidence-transfer.log" 2>&1 || appimage_transfer_status=$?
timeout 180 scp "${ssh_options[@]}" -P "$port" \
  root@127.0.0.1:/root/deb-qualification.tar.gz \
  "$output/deb-ubuntu-qualification/" > "$output/deb-evidence-transfer.log" 2>&1 || deb_transfer_status=$?
printf 'qualification=%s\njournal=%s\nappimage_archive=%s\ndeb_archive=%s\n' \
  "$qualification_status" "$journal_status" "$appimage_transfer_status" "$deb_transfer_status" \
  > "$output/qualification-status.txt"

if (( qualification_status != 0 )); then exit "$qualification_status"; fi
if (( appimage_transfer_status != 0 )); then exit "$appimage_transfer_status"; fi
if (( deb_transfer_status != 0 )); then exit "$deb_transfer_status"; fi

for qa_dir in appimage-qualification deb-ubuntu-qualification; do
  cp "$output/native-source.tar.gz" "$output/$qa_dir/"
  cp "$output/qualification.log" "$output/$qa_dir/"
done

dart "$root/tool/ci/record_package_test_results.dart" distro "$output/appimage-qualification" \
  "$LLLF_QUALIFICATION_COMMIT" "$LLLF_QUALIFICATION_MODIFIED" \
  "$expected" "$vm_cpu" appimage
dart "$root/tool/ci/record_package_test_results.dart" distro "$output/deb-ubuntu-qualification" \
  "$LLLF_QUALIFICATION_COMMIT" "$LLLF_QUALIFICATION_MODIFIED" \
  "$expected" "$vm_cpu" deb

echo "Ubuntu qualification passed for AppImage and Debian: $output"
