#!/usr/bin/env bash
set -euo pipefail

UBUNTU_ISO=ubuntu-24.04.5-live-server-amd64.iso
UBUNTU_ISO_URL=https://releases.ubuntu.com/24.04/$UBUNTU_ISO
UBUNTU_ISO_SHA256=97f3d7ffb032c3eb3b23d2c8be9cc76e60c2c1f2c0146ba5ba9fe01cafae0fd8
IPXE_URL=https://boot.ipxe.org/x86_64-efi/ipxe.efi
HTTP_PORT=8080
WAKE_ON_LAN_PORT=9
DNSMASQ_STARTUP_SECONDS=2
K3S_VERSION=v1.37.2+k3s1
INSTALL_DISK=${INSTALL_DISK:-/dev/nvme0n1}
DATA_DISK=${DATA_DISK:-/dev/sda}
SERVER_HOSTNAME=${SERVER_HOSTNAME:-gpu-server}
SERVER_USER=${SERVER_USER:-ubuntu}
SSH_PUBLIC_KEY_FILE=${SSH_PUBLIC_KEY_FILE:-$HOME/.ssh/id_ed25519.pub}

serve_dir=$(dirname "$0")/.cache

main() {
  target_mac=${1:?usage: pxe.sh <mac-address-of-machine-to-wipe>}
  interface=${INTERFACE:-$(route -n get default | awk '/interface:/ {print $2}')}
  host_ip=$(ipconfig getifaddr "$interface")
  base_url=http://$host_ip:$HTTP_PORT

  mkdir -p "$serve_dir"
  fetch_boot_files
  write_ipxe_script
  write_autoinstall

  python3 -m http.server "$HTTP_PORT" --directory "$serve_dir" &
  trap 'kill %1' EXIT
  sudo -v
  (sleep "$DNSMASQ_STARTUP_SECONDS" && send_magic_packet) &
  echo "Waking $target_mac and serving it from $base_url. It powers off when installed."
  # dhcp-ignore is what keeps every other machine on the LAN from being wiped.
  sudo dnsmasq --no-daemon --port=0 --interface="$interface" \
    --dhcp-range="$host_ip,proxy" \
    --dhcp-host="$target_mac,set:target" --dhcp-ignore='tag:!target' \
    --pxe-service=x86-64_EFI,iPXE,ipxe.efi \
    --enable-tftp --tftp-root="$(cd "$serve_dir" && pwd)"
}

send_magic_packet() {
  python3 - "$target_mac" "$WAKE_ON_LAN_PORT" <<'EOF'
import socket, sys
mac = bytes.fromhex(sys.argv[1].replace(":", ""))
udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
udp.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
udp.sendto(b"\xff" * 6 + mac * 16, ("255.255.255.255", int(sys.argv[2])))
EOF
}

fetch_boot_files() {
  [ -f "$serve_dir/ipxe.efi" ] || curl -fL -o "$serve_dir/ipxe.efi" "$IPXE_URL"
  [ -f "$serve_dir/$UBUNTU_ISO" ] || curl -fL -o "$serve_dir/$UBUNTU_ISO" "$UBUNTU_ISO_URL"
  echo "$UBUNTU_ISO_SHA256  $serve_dir/$UBUNTU_ISO" | shasum -a 256 -c -
  tar -xf "$serve_dir/$UBUNTU_ISO" -C "$serve_dir" casper/vmlinuz casper/initrd
}

# iPXE runs autoexec.ipxe from the TFTP server it was loaded from.
write_ipxe_script() {
  cat >"$serve_dir/autoexec.ipxe" <<EOF
#!ipxe
dhcp
kernel $base_url/casper/vmlinuz initrd=initrd ip=dhcp url=$base_url/$UBUNTU_ISO autoinstall ds=nocloud-net;s=$base_url/ cloud-config-url=/dev/null
initrd $base_url/casper/initrd
boot
EOF
}

write_autoinstall() {
  touch "$serve_dir/meta-data" "$serve_dir/vendor-data"
  cat >"$serve_dir/user-data" <<EOF
#cloud-config
autoinstall:
  version: 1
  network:
    version: 2
    ethernets:
      lan:
        match:
          macaddress: $target_mac
        dhcp4: true
        wakeonlan: true
  storage:
    layout:
      name: direct
      match:
        path: $INSTALL_DISK
  ssh:
    install-server: true
    allow-pw: false
  user-data:
    hostname: $SERVER_HOSTNAME
    users:
      - name: $SERVER_USER
        groups: sudo
        shell: /bin/bash
        sudo: ALL=(ALL) NOPASSWD:ALL
        ssh_authorized_keys:
          - $(cat "$SSH_PUBLIC_KEY_FILE")
    runcmd:
      - |
        blkid -L k3s-storage || {
          [ "\$(lsblk -dno TRAN $DATA_DISK)" = sata ] && mkfs.ext4 -F -L k3s-storage $DATA_DISK
        }
      - mkdir -p /var/lib/rancher/k3s/storage
      - echo 'LABEL=k3s-storage /var/lib/rancher/k3s/storage ext4 defaults,nofail 0 2' >> /etc/fstab
      - mount /var/lib/rancher/k3s/storage && curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=$K3S_VERSION sh -
  # poweroff, not reboot: a reboot with network boot first would reinstall in a loop.
  shutdown: poweroff
EOF
}

main "$@"
