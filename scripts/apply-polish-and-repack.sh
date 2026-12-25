#!/bin/bash
# apply-polish-and-repack.sh - apply the 2026-12-13 boot/desktop/shutdown polish fixes onto the
# existing work/rootfs + work/iso-staging (no apt, no full respin), rebuild the initrd and
# filesystem.squashfs, then run finish-repack.sh (dm-verity, initrd roothash, xorriso ISO).
#   sudo bash scripts/apply-polish-and-repack.sh              # apply + repack
#   sudo bash scripts/apply-polish-and-repack.sh --overlay-only  # apply only (used by respin-latest.sh)
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE")
W="${WORKDIR:-$LIVE/work}"
R="$W/rootfs"
S="$W/iso-staging"
ZL="${ZSTD_LEVEL:-15}"
MODE=${1:-}
log() { printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0" >&2; exit 1; }
[ -d "$R/etc/dconf/db/local.d" ] || { echo "missing $R/etc/dconf/db/local.d" >&2; exit 1; }

log "1a kernel cmdline: quiet loglevel=3 vt.global_cursor_default=0 plymouth.enable=0"
for arg in loglevel=3 vt.global_cursor_default=0 plymouth.enable=0; do
  sed -i -E "/^ *linux \/casper\/vmlinuz/{/ ${arg}( |$)/!s/ ---$/ ${arg} ---/}" "$S/boot/grub/grub.cfg"
done
grep -n 'linux /casper' "$S/boot/grub/grub.cfg"

# 1b (#44): plymouth's initramfs scripts are no longer deleted. plymouth.enable=0 on the kernel
# command line (1a) keeps plymouthd from starting, and the Plymouth units are masked by
# ammonite-splash >= 0.1.14-1 postinst.

# 1c, 2b, 2c, 3 (#47): autologin TTY settings, ammonite-dm-presence (script, D-Bus policy,
# service, After=), desktop .desktop launcher trust/activation (ammonite-launch-desktop.desktop,
# /etc/xdg/mimeapps.list, ammonite-trust-desktop-icons + autostart), lock-warning-shown marker,
# and /var/crash are now shipped by ammonite-live-config >= 0.1.0-1.
log "check ammonite-live-config >= 0.1.0-1 (#47)"
LV=$(chroot "$R" dpkg-query -W -f='${Version}' ammonite-live-config 2>/dev/null || true)
if [ -z "$LV" ] || dpkg --compare-versions "$LV" lt 0.1.0-1; then
  echo "ERROR: ammonite-live-config >= 0.1.0-1 is required (found: ${LV:-none})" >&2
  exit 1
fi

log "4 shutdown/boot console text: /var/crash is missing from the slimmed rootfs (casper touches /root/var/crash/crash.init)"
# /var/crash is created by ammonite-live-config postinst (#47); casper patch stays until #41.
if ! grep -q 'mkdir -p /root/var/crash' "$R/usr/share/initramfs-tools/scripts/casper"; then
  sed -i '/^ *touch \/root\/var\/crash\/crash\.init/i\    mkdir -p /root/var/crash 2>/dev/null || true' "$R/usr/share/initramfs-tools/scripts/casper"
fi
grep -n -B1 'crash.init' "$R/usr/share/initramfs-tools/scripts/casper"

log "compile dconf + rebuild initrd (chroot)"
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
K=$(ls "$R/lib/modules" | sort -V | tail -1)
chroot "$R" update-initramfs -u -k "$K"
strings "$R/etc/dconf/db/local" | grep -q start-in-overview && echo "dconf: start-in-overview compiled" || echo "WARNING: dconf db lacks start-in-overview"
LIST=$(chroot "$R" lsinitramfs "/boot/initrd.img-$K" 2>/dev/null || true)
if printf '%s\n' "$LIST" | grep -q 'bin/plymouthd'; then echo "WARNING: plymouthd is in the initrd"; else echo "plymouthd not in the initrd"; fi
if printf '%s\n' "$LIST" | grep -q 'init-top/ammonite-splash' && ! grep -q 'boot=casper' "$R/usr/share/initramfs-tools/scripts/init-top/ammonite-splash"; then echo "WARNING: initrd splash script does not skip casper (needs ammonite-splash >= 0.1.14-1)"; else echo "initrd: splash skipped on casper (plays once from systemd)"; fi
cleanup; trap - EXIT; mounted=""

if [ "$MODE" = "--overlay-only" ]; then log "overlay applied (no repack)"; exit 0; fi

log "rebuild filesystem.squashfs (zstd-$ZL)"
rm -f "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity"
mksquashfs "$R" "$S/casper/filesystem.squashfs" -noappend -no-progress -comp zstd -Xcompression-level "$ZL" \
  -wildcards -e 'proc/*' 'sys/*' 'dev/*' 'run/*' 'tmp/*' 'var/tmp/*' 'etc/resolv.conf.ammsave' \
  'usr/share/initramfs-tools/scripts/casper.ammonite-orig' >/dev/null

exec bash "$HERE/finish-repack.sh"
