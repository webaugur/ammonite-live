# lib-slim.sh - Ammonite Live "slim" package removal + gdm3-free autologin.
# Sourced (after lib-live.sh) by build-base.sh (stage "slim") and slim-rootfs.sh.
# Expects: WORKDIR, ROOTFS, in_chroot, log, die (lib-live.sh) and a mounted chroot.
#
# 2026-12-12 Indiana: first version (David approved removing gdm3, Ubuntu
# telemetry and every hard-pinned Optional package from the package audit,
# keeping file/libmagic and gnome-control-center; plymouth stays until
# ammonite-splash is KVM-boot-tested).
#
# What it does, in order:
#  1. apt-mark manual the kept kernel/module + 17 firmware/microcode packages
#     (so dropping the linux-firmware / linux-image-generic metas removes nothing else)
#  2. installs debs-slim/*.deb: ammonite-wallpapers (Provides ubuntu-wallpapers) and
#     the ammonite-stub-* packages from scripts/slim/build-stubs.sh. Their
#     Conflicts/Replaces remove libinsights0, libsmbclient0, libsane1,
#     gstreamer1.0-plugins-good and cpp in the same transaction
#  3. purges SLIM_PURGE (only the ones installed) + autoremove --purge
#  4. installs the direct Wayland autologin (ammonite-autologin.service)

SLIM_DEBS_DIR="${SLIM_DEBS_DIR:-$WORKDIR/debs-slim}"
LIVE_USER="${LIVE_USER:-user}"

SLIM_FIRMWARE_KEEP=(linux-firmware-nvidia-graphics linux-firmware-intel-wireless
  linux-firmware-qualcomm-wireless linux-firmware-amd-graphics linux-firmware-mediatek
  linux-firmware-intel-graphics linux-firmware-broadcom-wireless linux-firmware-marvell-wireless
  linux-firmware-amd-misc linux-firmware-realtek linux-firmware-intel-misc linux-firmware-misc
  linux-firmware-qlogic linux-firmware-netronome intel-microcode amd64-microcode iucode-tool)

SLIM_PURGE=(
  # display manager (replaced by ammonite-autologin.service); libgdm1 and
  # gir1.2-gdm-1.0 stay: gnome-shell Depends on them and imports gi://Gdm
  gdm3
  # replaced by ammonite-wallpapers
  ubuntu-wallpapers ubuntu-wallpapers-resolute
  # 2026-12-18: no SMB/NFS server side at all; inbound file access is SSH-only
  samba samba-common-bin wsdd nfs-common nfs-kernel-server rpcbind
  # 2026-12-18: unused boot services (nothing depends on these packages)
  networkd-dispatcher rsyslog
  # Samba behind libsmbclient0 (ammonite-stub-smbclient)
  samba-libs libldb2
  # SANE / Net-SNMP / Perl / Poppler behind libsane1 (ammonite-stub-sane)
  libsane-common libsnmp40t64 libsnmp-base libperl5.40 perl-modules-5.40
  libpoppler-glib8t64 libpoppler156
  # behind gstreamer1.0-plugins-good (ammonite-stub-gst-good)
  libvpx12
  # behind cpp (ammonite-stub-cpp)
  cpp-15 cpp-15-x86-64-linux-gnu cpp-x86-64-linux-gnu libisl23 libmpc3
  # non-PC firmware (switch ASICs, Qualcomm SoC/Adreno) + metapackages
  linux-firmware-qualcomm-misc linux-firmware-qualcomm-graphics
  linux-firmware-marvell-prestera linux-firmware-mellanox-spectrum
  linux-firmware linux-image-generic
)

_slim_installed() {  # print the arguments that are installed in the rootfs
  local p
  for p in "$@"; do
    in_chroot dpkg-query -W -f='${db:Status-Status}\n' "$p" 2>/dev/null | grep -qx installed && echo "$p"
  done
  return 0
}

slim_rootfs() {
  local k keep purge debs
  k="$(latest_kernel)"; [ -n "$k" ] || die "no kernel in rootfs/boot"
  shopt -s nullglob; debs=("$SLIM_DEBS_DIR"/*.deb); shopt -u nullglob
  [ ${#debs[@]} -gt 0 ] || die "no .debs in $SLIM_DEBS_DIR (run scripts/slim/build-stubs.sh and add ammonite-wallpapers)"
  ls "$SLIM_DEBS_DIR"/ammonite-wallpapers_*.deb >/dev/null 2>&1 || die "ammonite-wallpapers .deb missing from $SLIM_DEBS_DIR"

  log "slim: apt-mark manual kernel $k + firmware keepers"
  mapfile -t keep < <(_slim_installed linux-image-$k linux-modules-$k linux-main-modules-zfs-$k \
    linux-main-modules-v4l2loopback-$k linux-modules-extra-$k "${SLIM_FIRMWARE_KEEP[@]}")
  [ ${#keep[@]} -gt 0 ] && in_chroot apt-mark manual "${keep[@]}" >/dev/null

  log "slim: install ${#debs[@]} replacement .debs"
  rm -rf "$ROOTFS/tmp/slim"; mkdir -p "$ROOTFS/tmp/slim"; cp "${debs[@]}" "$ROOTFS/tmp/slim/"
  in_chroot sh -c 'apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confold /tmp/slim/*.deb'
  rm -rf "$ROOTFS/tmp/slim"

  mapfile -t purge < <(_slim_installed "${SLIM_PURGE[@]}")
  if [ ${#purge[@]} -gt 0 ]; then
    log "slim: purge ${#purge[@]} packages: ${purge[*]}"
    in_chroot apt-get purge -y "${purge[@]}"
  fi
  in_chroot apt-get autoremove --purge -y
  # 2026-12-18: zfs-share.service (zfsutils-linux) exports sharesmb/sharenfs shares; mask it
  ln -sf /dev/null "$ROOTFS/etc/systemd/system/zfs-share.service"
  # 2026-12-18: mask unused boot services; owning packages stay (grub2-common,
  # lvm2, ubuntu-drivers-common, cups-daemon).
  # 2026-12-18 (IND-81): wpa_supplicant.service is NOT masked: NetworkManager needs it for Wi-Fi.
  # systemd-udev-settle is NOT masked: zfs-import-cache/zfs-load-module Require it.
  for u in grub-initrd-fallback.service grub2-common.service lvm2-monitor.service gpu-manager.service cups.service cups.socket cups.path cups-browsed.service; do
    ln -sf /dev/null "$ROOTFS/etc/systemd/system/$u"
  done
  # gdm3 postrm can leave its alias behind
  if [ -L "$ROOTFS/etc/systemd/system/display-manager.service" ] && \
     ! readlink "$ROOTFS/etc/systemd/system/display-manager.service" | grep -q ammonite-autologin; then
    rm -f "$ROOTFS/etc/systemd/system/display-manager.service"
  fi
  install_direct_autologin
  in_chroot dconf update
}

# Direct Wayland autologin without a display manager: systemd opens a logind
# session (PAM "ammonite-autologin": account + session phases only, pam_systemd
# registers it on seat0/vt1 as class=user type=wayland) and runs gnome-session
# as the casper live user on tty1. Same pattern as the cage(1) kiosk unit.
install_direct_autologin() {
  log "autologin: ammonite-autologin.service (tty1, user $LIVE_USER, GNOME on Wayland)"
  install -D -m 644 /dev/stdin "$ROOTFS/etc/pam.d/ammonite-autologin" <<'PAM'
#%PAM-1.0
# Ammonite Live: PAM stack for ammonite-autologin.service (passwordless live
# autologin; systemd PAMName= runs only the account and session phases).
@include common-account
session  required  pam_loginuid.so
session  optional  pam_keyinit.so force revoke
session  required  pam_limits.so
session  required  pam_env.so readenv=1
session  required  pam_env.so readenv=1 envfile=/etc/default/locale
@include common-session
PAM
  install -D -m 644 /dev/stdin "$ROOTFS/etc/systemd/system/ammonite-autologin.service" <<UNIT
# Ammonite Live: direct GNOME (Wayland) autologin on tty1 - no display manager.
# gdm3 removed 2026-12-12. Logging out restarts the session; after 3 failures in
# 60 s it gives up and a text login appears on tty1 instead.
[Unit]
Description=Ammonite Live autologin (GNOME on Wayland, tty1)
Wants=dbus.socket systemd-logind.service
After=systemd-user-sessions.service systemd-logind.service dbus.socket
After=plymouth-quit.service plymouth-quit-wait.service getty@tty1.service
Conflicts=getty@tty1.service
OnFailure=getty@tty1.service
StartLimitIntervalSec=60
StartLimitBurst=3

[Service]
Type=simple
User=$LIVE_USER
WorkingDirectory=~
PAMName=ammonite-autologin
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
TTYVTDisallocate=yes
StandardInput=tty-fail
StandardOutput=journal
StandardError=journal
UtmpIdentifier=tty1
UtmpMode=user
Environment=XDG_SESSION_TYPE=wayland XDG_SESSION_CLASS=user XDG_SESSION_DESKTOP=gnome XDG_CURRENT_DESKTOP=GNOME
ExecStartPre=+-/usr/bin/chvt 1
ExecStart=/usr/bin/gnome-session --session=gnome
Restart=always
RestartSec=2

[Install]
WantedBy=graphical.target
Alias=display-manager.service
UNIT
  # Without GDM the GNOME Shell unlock dialog has no GDM to authenticate
  # against, so locking is disabled outright (it already never auto-locks).
  install -D -m 644 /dev/stdin "$ROOTFS/etc/dconf/db/local.d/01-ammonite-nogdm" <<'DCONF'
# Ammonite Live: no display manager -> no lock screen / user switching
[org/gnome/desktop/lockdown]
disable-lock-screen=true
disable-user-switching=true
DCONF
  in_chroot systemctl disable gdm3.service >/dev/null 2>&1 || true
  in_chroot systemctl enable ammonite-autologin.service
  in_chroot systemctl set-default graphical.target
  in_chroot systemd-analyze verify /etc/systemd/system/ammonite-autologin.service || die "ammonite-autologin.service failed systemd-analyze verify"
}
