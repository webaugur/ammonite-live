#!/bin/bash
# build-base.sh - build the lean Ammonite live ISO (Ubuntu 26.04 "resolute", casper)
#
# Usage: sudo ./build-base.sh [stage ...]
#   With no arguments every stage runs in order; finished stages are skipped
#   (stamp files in WORKDIR/.stamps). Name stages to force them, e.g.
#   "sudo ./build-base.sh live-config iso". FORCE=1 reruns everything.
# Stages: debootstrap base-config packages local live-config slim cleanup iso
# slim (lib-slim.sh, 2026-12-12) swaps in debs-slim/*.deb (ammonite-wallpapers +
# ammonite-stub-*), purges gdm3/telemetry/Samba/SANE/Perl/cpp/non-PC firmware.
# cleanup also applies the lean tuning (NM-wait-online off, dynamic zram swap).
#
# Result: WORKDIR/images/ammonite-live-26.04-amd64.iso. rootfs/ and iso-staging/
# are kept on purpose so inject-debs.sh can respin quickly.
set -euo pipefail

WORKDIR="${WORKDIR:-$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)}"
# shellcheck source=lib-live.sh
. "$(dirname "$(readlink -f "$0")")/lib-live.sh"
# shellcheck source=lib-slim.sh
. "$(dirname "$(readlink -f "$0")")/lib-slim.sh"

SUITE=resolute
MIRROR="${MIRROR:-http://archive.ubuntu.com/ubuntu}"
LIVE_USER="${LIVE_USER:-user}"
LIVE_HOST="${LIVE_HOST:-ammonite}"
STAMPS="$WORKDIR/.stamps"
APT_INSTALL="apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"

[ "$(id -u)" = 0 ] || die "run as root (sudo)"
for t in debootstrap mksquashfs grub-mkrescue xorriso mformat; do
  command -v "$t" >/dev/null || PATH="$PATH:/usr/sbin:/sbin" command -v "$t" >/dev/null || die "missing $t"
done
export PATH="$PATH:/usr/sbin:/sbin"
mkdir -p "$STAMPS" "$WORKDIR/debs" "$IMAGES"
trap umount_chroot EXIT

# ---------------------------------------------------------------------------
# Package selection. Everything is installed with --no-install-recommends.
# Never installed (and pinned to -1): snapd firefox nautilus localsearch tracker*
# ---------------------------------------------------------------------------
PKGS_BOOT=(linux-image-generic initramfs-tools casper systemd-sysv plymouth locales
  console-setup kbd linux-firmware wpasupplicant network-manager sudo dbus-user-session
  iputils-ping less nano ca-certificates)
# Pure GNOME session (no ubuntu-session / ubuntu-dock / ding). ammonite-purge-nautilus
# is in the same transaction so it satisfies "nautilus | ammonite-purge-nautilus".
# 2026-12-12: no gdm3 - ammonite-autologin.service (lib-slim.sh) starts GNOME on tty1.
PKGS_DESKTOP=(ammonite-purge-nautilus gnome-session gnome-shell mutter
  gnome-settings-daemon gnome-control-center gnome-menus xdg-desktop-portal-gnome
  xdg-desktop-portal-gtk xwayland dconf-cli gsettings-desktop-schemas)
PKGS_AMMONITE=(ammonite-shell ammonite-desktop ammonite-recent-nanny
  gnome-shell-extension-apps-menu gnome-shell-extension-places-menu)
PKGS_FEATURES=(pipewire pipewire-pulse pipewire-audio wireplumber gstreamer1.0-pipewire
  pipewire-bin gvfs gvfs-daemons gvfs-backends gvfs-fuse nautilus-data udisks2 unzip zip
  7zip glycin-thumbnailers adwaita-icon-theme yaru-theme-icon fonts-ubuntu ptyxis
  gnome-text-editor loupe gnome-disk-utility zfsutils-linux
  # 2026-12-18: ZFS + SSH file-access toolkit (inbound file access is SSH-only).
  # zfs-dracut is installed later by ammonite-install from its offline .debs.
  zfs-zed sanoid mbuffer pv lz4 zstd openssh-server sshfs smartmontools
  # 2026-12-18 (IND-81): Wi-Fi + Bluetooth (bluez/rfkill were missing from the Live ISO)
  bluez libspa-0.2-bluetooth wireless-regdb rfkill)

stage_debootstrap() {
  log "debootstrap --variant=minbase $SUITE"
  local script=/usr/share/debootstrap/scripts/$SUITE
  [ -e "$script" ] || script=/usr/share/debootstrap/scripts/gutsy
  if [ -d "$ROOTFS" ] && [ -n "$(ls -A "$ROOTFS" 2>/dev/null)" ]; then
    umount_chroot; rm -rf --one-file-system "$ROOTFS"
  fi
  mkdir -p "$ROOTFS"
  debootstrap --variant=minbase --arch=amd64 --components=main,universe \
    --keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg \
    "$SUITE" "$ROOTFS" "$MIRROR" "$script"
}

stage_base_config() {
  log "apt sources, Ammonite repo, anti-bloat pins, hostname, locale"
  rm -f "$ROOTFS/etc/apt/sources.list"
  cat > "$ROOTFS/etc/apt/sources.list.d/ubuntu.sources" <<EOF
Types: deb
URIs: http://archive.ubuntu.com/ubuntu
Suites: $SUITE $SUITE-updates
Components: main universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://security.ubuntu.com/ubuntu
Suites: $SUITE-security
Components: main universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
  install -D -m 644 "$WORKDIR/assets/ammonite-archive-keyring.gpg" \
    "$ROOTFS/etc/apt/keyrings/ammonite-archive-keyring.gpg"
  echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/ammonite-archive-keyring.gpg] https://webaugur.github.io/ammonite stable main" \
    > "$ROOTFS/etc/apt/sources.list.d/ammonite.list"
  # Bootstrap-only seed until ammonite-desktop + ammonite-live-config take ownership in stage_slim (#47).
  cat > "$ROOTFS/etc/apt/preferences.d/no-bloat.pref" <<'EOF'
# Ammonite Live: never install these, now or on future upgrades.
Package: snapd firefox nautilus localsearch tracker*
Pin: release *
Pin-Priority: -1

# 2026-12-18: inbound filesystem access only over SSH and encrypted tunnels.
# SMB/NFS server, discovery and mount daemons are never installed (client
# libraries libsmbclient0 / libnfs14 are not affected).
Package: samba samba-common-bin wsdd nfs-common nfs-kernel-server rpcbind
Pin: release *
Pin-Priority: -1

# 2026-12-18: unused boot services (networkd-dispatcher, rsyslog).
Package: networkd-dispatcher rsyslog
Pin: release *
Pin-Priority: -1
EOF
  cat > "$ROOTFS/etc/apt/apt.conf.d/99ammonite-norecommends" <<'EOF'
APT::Install-Recommends "false";
APT::Install-Suggests "false";
EOF
  echo "$LIVE_HOST" > "$ROOTFS/etc/hostname"
  printf '127.0.0.1\tlocalhost\n127.0.1.1\t%s\n::1\tlocalhost ip6-localhost ip6-loopback\n' "$LIVE_HOST" > "$ROOTFS/etc/hosts"
  mount_chroot
  in_chroot apt-get update
  in_chroot $APT_INSTALL ca-certificates locales
  sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' "$ROOTFS/etc/locale.gen"
  in_chroot locale-gen en_US.UTF-8
  echo 'LANG=en_US.UTF-8' > "$ROOTFS/etc/default/locale"
  in_chroot apt-get update     # now https (Ammonite repo) works
  umount_chroot
}

stage_packages() {
  mount_chroot
  in_chroot apt-get update
  local all=("${PKGS_BOOT[@]}" "${PKGS_DESKTOP[@]}" "${PKGS_AMMONITE[@]}" "${PKGS_FEATURES[@]}") missing=() p
  for p in "${all[@]}"; do
    in_chroot apt-cache show "$p" >/dev/null 2>&1 || missing+=("$p")
  done
  [ ${#missing[@]} = 0 ] || die "packages not available in $SUITE: ${missing[*]}"
  log "installing ${#all[@]} packages (no recommends)"
  in_chroot $APT_INSTALL "${all[@]}"
  umount_chroot
}

stage_local() {
  log "local .debs from debs/ and top-menubar extension"
  mount_chroot
  rm -rf "$ROOTFS/tmp/inject"; mkdir -p "$ROOTFS/tmp/inject"
  shopt -s nullglob; local debs=("$WORKDIR"/debs/*.deb); shopt -u nullglob
  if [ ${#debs[@]} -gt 0 ]; then
    cp "${debs[@]}" "$ROOTFS/tmp/inject/"
    in_chroot sh -c 'apt-get install -y --no-install-recommends /tmp/inject/*.deb'
  fi
  rm -rf "$ROOTFS/tmp/inject"

  # 2026-12-25 (#47): Tracker3 GSettings schemas are packaged in ammonite-tracker-schemas
  # (Conflicts: localsearch), replacing manual dpkg-deb extraction from localsearch.
  in_chroot apt-get update -qq
  in_chroot apt-get install -y --no-install-recommends ammonite-tracker-schemas
  local ext=top-menubar@webaugur.com
  rm -rf "$ROOTFS/usr/share/gnome-shell/extensions/$ext"
  install -d -m 755 "$ROOTFS/usr/share/gnome-shell/extensions/$ext"
  install -m 644 "$WORKDIR/extensions/$ext"/* "$ROOTFS/usr/share/gnome-shell/extensions/$ext/"
  umount_chroot
}

stage_live_config() {
  log "casper user, autologin, dconf defaults, NetworkManager"
  # casper creates the live user with passwordless sudo. There is no display
  # manager (2026-12-12): ammonite-autologin.service runs gnome-session for
  # $LIVE_USER on tty1 (casper's 15autologin finds no gdm3/lightdm/sddm config).
  cat > "$ROOTFS/etc/casper.conf" <<EOF
# Ammonite Live casper config
export USERNAME="$LIVE_USER"
export USERFULLNAME="Live session user"
export HOST="$LIVE_HOST"
export BUILD_SYSTEM="Ubuntu"
export FLAVOUR="Ammonite"
EOF
  # dconf system defaults
  mkdir -p "$ROOTFS/etc/dconf/profile" "$ROOTFS/etc/dconf/db/local.d"
  printf 'user-db:user\nsystem-db:local\n' > "$ROOTFS/etc/dconf/profile/user"
  local uuids=() u
  for u in ammonite-desktop@webaugur.com apps-menu@gnome-shell-extensions.gcampax.github.com \
           places-menu@gnome-shell-extensions.gcampax.github.com top-menubar@webaugur.com; do
    [ -f "$ROOTFS/usr/share/gnome-shell/extensions/$u/metadata.json" ] || die "extension $u not installed"
    uuids+=("'$u'")
  done
  local list; list=$(IFS=,; echo "${uuids[*]}"); list=${list//,/, }
  cat > "$ROOTFS/etc/dconf/db/local.d/00-ammonite" <<EOF
# Ammonite Live defaults
[org/gnome/shell]
enabled-extensions=[$list]
disable-user-extensions=false
welcome-dialog-last-shown-version='999'

[org/gnome/desktop/interface]
icon-theme='Yaru'

[org/gnome/desktop/screensaver]
lock-enabled=false

[org/gnome/desktop/session]
idle-delay=uint32 0
EOF
  # 2026-12-25 (#47): 10-ammonite-manage-all.conf and autologin are shipped by ammonite-live-config
  # (installed in stage_slim once gdm3 is purged).
  mount_chroot
  in_chroot dconf update
  in_chroot systemctl enable NetworkManager.service
  # Bluetooth/rfkill must stay usable.
  in_chroot systemctl --global unmask org.gnome.SettingsDaemon.Rfkill.service 2>/dev/null || true
  # 2026-12-18 (IND-81): bluez + Wi-Fi backend enabled
  in_chroot systemctl enable bluetooth.service wpa_supplicant.service
  in_chroot update-initramfs -u -k all
  umount_chroot
}

# Lean IndianaDell tuning for the live image (2026-12-12):
#  - NetworkManager-wait-online.service disabled (no 10-30 s offline boot hang)
#  - dynamic zram swap (zram-swap.service + ammonite-zram-setup, sized at boot)
#  - /etc/sysctl.d/60-zram.conf (swappiness 100, page-cluster 0)
apply_lean_tuning() {
  log "lean tuning: verify ammonite-zram (#47) and disable NetworkManager-wait-online"
  mount_chroot
  if ! in_chroot dpkg-query -W -f='${db:Status-Status}
' ammonite-zram 2>/dev/null | grep -qx installed; then
    in_chroot apt-get install -y --no-install-recommends ammonite-zram
  fi
  in_chroot systemctl disable NetworkManager-wait-online.service || true
  in_chroot systemctl enable zram-swap.service
  in_chroot systemd-analyze verify zram-swap.service
  umount_chroot
}

stage_slim() {
  mount_chroot; slim_rootfs; umount_chroot
}

stage_cleanup() {
  apply_lean_tuning
  log "cleanup"
  mount_chroot
  in_chroot apt-get clean
  umount_chroot
  rm -rf "$ROOTFS"/var/lib/apt/lists/*_Packages "$ROOTFS"/var/lib/apt/lists/*_Translation-* \
         "$ROOTFS"/tmp/* "$ROOTFS"/var/tmp/* "$ROOTFS"/var/cache/apt/*.bin
  : > "$ROOTFS/etc/machine-id"; rm -f "$ROOTFS/var/lib/dbus/machine-id"
  find "$ROOTFS/var/log" -type f -exec truncate -s 0 {} +
}

stage_iso() {
  mount_chroot; build_iso; umount_chroot
}

ALL=(debootstrap base-config packages local live-config slim cleanup iso)
if [ $# -gt 0 ]; then STAGES=("$@"); FORCE=1; else STAGES=("${ALL[@]}"); fi
for st in "${STAGES[@]}"; do
  fn="stage_${st//-/_}"; declare -F "$fn" >/dev/null || die "unknown stage $st"
  if [ "${FORCE:-0}" != 1 ] && [ -e "$STAMPS/$st" ]; then log "skip $st (done)"; continue; fi
  t=$SECONDS; "$fn"; touch "$STAMPS/$st"; log "stage $st done in $((SECONDS-t))s"
done
