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
  # 2026-12-25 (#41): unified dracut + dmsquash-live replaces casper + initramfs-tools
  casper initramfs-tools initramfs-tools-core zfs-initramfs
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
  # 2026-12-25 (#47): zfs-share and unused boot service masks are shipped by ammonite-desktop.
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
  log "autologin & live session glue: install ammonite-live-config (#47)"
  # Remove any unowned bootstrap-only files so dpkg installs the packaged conffiles cleanly.
  local rel
  for rel in etc/apt/preferences.d/no-bloat.pref etc/apt/apt.conf.d/99ammonite-norecommends              etc/NetworkManager/conf.d/10-ammonite-manage-all.conf etc/pam.d/ammonite-autologin              etc/systemd/system/ammonite-autologin.service etc/dconf/db/local.d/01-ammonite-nogdm; do
    if [ -e "$ROOTFS/$rel" ] && ! in_chroot dpkg-query -S "/$rel" >/dev/null 2>&1; then
      rm -f "$ROOTFS/$rel"
    fi
  done
  in_chroot apt-get install -y --no-install-recommends ammonite-live-config
  in_chroot systemd-analyze verify /etc/systemd/system/ammonite-autologin.service || die "ammonite-autologin.service failed systemd-analyze verify"
}
