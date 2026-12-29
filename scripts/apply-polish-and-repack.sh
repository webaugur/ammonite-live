#!/bin/bash
# apply-polish-and-repack.sh - apply boot/desktop/shutdown polish onto the
# existing work/rootfs + work/iso-staging (no apt, no full respin), rebuild the
# dracut initrd and filesystem.squashfs, then run finish-repack.sh (dm-verity,
# initrd roothash, xorriso raw disk image).
#   sudo bash scripts/apply-polish-and-repack.sh              # apply + repack
#   sudo bash scripts/apply-polish-and-repack.sh --overlay-only  # apply only (used by respin-latest.sh)
# 2026-12-25 (#41): migrated from initramfs-tools + casper to dracut + 95ammonite-verity.
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE")
W="${WORKDIR:-$LIVE/work}"
R="$W/rootfs"
S="$W/iso-staging"
ZL="${ZSTD_LEVEL:-15}"
MODE=${1:-}
DRACUT_LIVE_MODULES="${DRACUT_LIVE_MODULES:-dmsquash-live ammonite-verity ammonite-initramfs ammonite-splash zfs indiana-be ammonite-live-zfs ammonite-persist dm lvm crypt mdraid fs-lib btrfs rootfs-block kernel-modules overlayfs}"
DRACUT_LIVE_DRIVERS="${DRACUT_LIVE_DRIVERS:-xfs ext4 btrfs squashfs overlay dm-verity}"
log() { printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0" >&2; exit 1; }
[ -d "$R/etc/dconf/db/local.d" ] || { echo "missing $R/etc/dconf/db/local.d" >&2; exit 1; }

# #64: finish-repack.sh and verity-respin.sh generate all systemd-boot entries,
# including the quiet graphical kernel options, after the final initrd is ready.
# shellcheck source=lib-uefi.sh
. "$HERE/lib-uefi.sh"
require_uefi_tools || exit 1

# 1b (#44): plymouth.enable=0 on the kernel command line keeps plymouthd from starting,
# and Plymouth units are masked by ammonite-splash >= 0.1.14-1 postinst.
# 1c, 2b, 2c, 3, 4 (#47, #41): autologin, ammonite-dm-presence, launcher trust, and /var/crash
# are shipped by ammonite-live-config >= 0.1.2-1 (casper removed).
log "check ammonite-live-config >= 0.2.0-1 (#47, ammonite-live#4)"
LV=$(chroot "$R" dpkg-query -W -f='${Version}' ammonite-live-config 2>/dev/null || true)
if [ -z "$LV" ] || dpkg --compare-versions "$LV" lt 0.2.0-1; then
  echo "ERROR: ammonite-live-config >= 0.2.0-1 is required (found: ${LV:-none})" >&2
  exit 1
fi

log "compile dconf + rebuild dracut initrd (chroot)"
mounted=""
for m in dev proc sys; do
  if ! mountpoint -q "$R/$m"; then mount --bind "/$m" "$R/$m"; mounted="$mounted $m"; fi
done
cleanup() {
  for m in $mounted; do umount "$R/$m" 2>/dev/null || true; done
}
trap cleanup EXIT
chroot "$R" dconf update
chroot "$R" update-desktop-database /usr/share/applications 2>/dev/null || true
# shellcheck disable=SC2012
# #41: never build a live initrd with zfs unless the packaged live-root guard is installed.
for _guard in usr/lib/dracut/modules.d/90zfs/module-setup.sh usr/lib/dracut/modules.d/90indiana-be/module-setup.sh usr/lib/dracut/modules.d/96ammonite-live-zfs/module-setup.sh usr/lib/dracut/modules.d/97ammonite-persist/module-setup.sh; do
  [ -f "$R/$_guard" ] || { echo "ERROR: missing /$_guard; install zfs-dracut, ammonite-beadm ammonite-initramfs >= 0.2.0-1 (#41) and ammonite-live-config >= 0.2.0-1 (ammonite-live#4)" >&2; exit 1; }
done
K=$(ls "$R/lib/modules" | sort -V | tail -1)
chroot "$R" dracut --force --no-hostonly --kver "$K" \
  --add "$DRACUT_LIVE_MODULES" \
  --add-drivers "$DRACUT_LIVE_DRIVERS" \
  --omit "plymouth" \
  "/boot/initrd.img-$K"
strings "$R/etc/dconf/db/local" | grep -q start-in-overview && echo "dconf: start-in-overview compiled" || echo "WARNING: dconf db lacks start-in-overview"
LIST=$(chroot "$R" lsinitrd "/boot/initrd.img-$K" 2>/dev/null || true)
if printf '%s\n' "$LIST" | grep -q 'bin/plymouthd'; then echo "WARNING: plymouthd is in the initrd"; else echo "plymouthd not in the initrd"; fi
if printf '%s\n' "$LIST" | grep -q 'ammonite-verity-live-root'; then echo "initrd has ammonite-verity-live-root"; else echo "WARNING: initrd lacks ammonite-verity-live-root"; fi
cleanup; trap - EXIT; mounted=""

if [ "$MODE" = "--overlay-only" ]; then log "overlay applied (no repack)"; exit 0; fi

log "rebuild filesystem.squashfs (zstd-$ZL)"
rm -f "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity"
mksquashfs "$R" "$S/casper/filesystem.squashfs" -noappend -no-progress -comp zstd -Xcompression-level "$ZL" \
  -wildcards -e 'proc/*' 'sys/*' 'dev/*' 'run/*' 'tmp/*' 'var/tmp/*' 'etc/resolv.conf.ammsave' >/dev/null

exec bash "$HERE/finish-repack.sh"
