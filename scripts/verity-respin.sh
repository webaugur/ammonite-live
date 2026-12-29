#!/bin/bash
# verity-respin.sh - build dracut Live initrd with packaged ammonite-verity
# (95ammonite-verity + 70dmsquash-live), generate SHA-256 dm-verity hash tree,
# append /conf/ammonite-verity.roothash to the initrd, stamp systemd-boot loader entries, and respin
# ammonite-live-26.04-amd64.img with xorriso (UEFI-only systemd-boot raw GPT disk image, ammonite-live#3).
#
# Usage: sudo WORKDIR=/path ./verity-respin.sh IN.iso|IN.img OUT.img
#   needs: unsquashfs mksquashfs veritysetup xorriso mtools cpio (host); network for apt in chroot
# 2026-12-12 Indiana: first version (initramfs-tools + casper).
# 2026-12-25 Indiana (webaugur/ammonite#41 Phase 1): migrated to dracut + 70dmsquash-live
#   + packaged ammonite-verity (>= 0.1.0-1). Removed unpackaged initramfs-tools hooks and
#   casper patching. Ready for Phase 2 graphical recovery selector and QEMU boot test.
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")")
IN=$(readlink -f "$1"); OUT=$(readlink -f -m "$2")
W="${WORKDIR:-$(pwd)}"; R="$W/rootfs"; S="$W/iso-staging"; ZL="${ZSTD_LEVEL:-15}"
DRACUT_LIVE_MODULES="${DRACUT_LIVE_MODULES:-dmsquash-live ammonite-verity ammonite-initramfs ammonite-splash zfs indiana-be ammonite-live-zfs ammonite-persist dm lvm crypt mdraid fs-lib btrfs rootfs-block kernel-modules overlayfs}"
DRACUT_LIVE_DRIVERS="${DRACUT_LIVE_DRIVERS:-xfs ext4 btrfs squashfs overlay dm-verity}"
export LC_ALL=C.UTF-8
log(){ printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
# shellcheck source=lib-uefi.sh
. "$HERE/lib-uefi.sh"
require_uefi_tools || exit 1
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
MNT=()
cleanup(){ rm -f "$R/usr/sbin/policy-rc.d"; [ -e "$R/etc/resolv.conf.ammsave" ] && mv -f "$R/etc/resolv.conf.ammsave" "$R/etc/resolv.conf"; for ((i=${#MNT[@]}-1;i>=0;i--)); do umount -l "${MNT[$i]}" 2>/dev/null||true; done; MNT=(); }
trap cleanup EXIT
chroot_up(){ mount --bind /dev "$R/dev"; MNT+=("$R/dev"); mount -t devpts devpts "$R/dev/pts"; MNT+=("$R/dev/pts")
  mount -t proc proc "$R/proc"; MNT+=("$R/proc"); mount -t sysfs sysfs "$R/sys"; MNT+=("$R/sys")
  mount -t tmpfs -o mode=755 tmpfs "$R/run"; MNT+=("$R/run")
  printf '#!/bin/sh\nexit 101\n' > "$R/usr/sbin/policy-rc.d"; chmod 755 "$R/usr/sbin/policy-rc.d"
  mv -f "$R/etc/resolv.conf" "$R/etc/resolv.conf.ammsave" 2>/dev/null || true; cp -L /etc/resolv.conf "$R/etc/resolv.conf"; }
inch(){ chroot "$R" /usr/bin/env -i HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive "$@"; }

if [ ! -x "$R/usr/bin/dpkg" ]; then
  log "extract input image + rootfs"
  rm -rf "$S"; mkdir -p "$S"; xorriso -osirrox on -indev "$IN" -extract / "$S" >/dev/null 2>&1; chmod -R u+w "$S"
  restore_uefi_boot_files "$IN" "$S"
  unsquashfs -q -d "$R" "$S/casper/filesystem.squashfs" >/dev/null
fi
K=$(ls "$R/lib/modules" | sort -V | tail -1)
rm -f "$S/md5sum.txt"

log "ensure dracut + ammonite-verity (>= 0.1.0-1) in rootfs"
chroot_up
if [ ! -d "$R/usr/lib/dracut/modules.d/95ammonite-verity" ] || [ ! -x "$R/usr/bin/dracut" ]; then
  inch apt-get update -qq
  inch apt-get install -y --no-install-recommends dracut ammonite-verity cryptsetup-bin
  inch apt-get clean
  rm -rf "$R"/var/lib/apt/lists/*_Packages "$R"/var/lib/apt/lists/*_Translation-* "$R"/var/cache/apt/*.bin
fi
# #64: install only the EFI binary package inside the live rootfs.
if [ ! -s "$R/usr/lib/systemd/boot/efi/systemd-bootx64.efi" ]; then
  inch apt-get update -qq
  inch apt-get install -y --no-install-recommends systemd-boot-efi
  inch apt-get clean
  rm -rf "$R"/var/lib/apt/lists/*_Packages "$R"/var/lib/apt/lists/*_Translation-* "$R"/var/cache/apt/*.bin
fi
# ammonite-live#4: older inputs (for example respin-thumper.sh) may predate the persistence module.
if [ ! -f "$R/usr/lib/dracut/modules.d/97ammonite-persist/module-setup.sh" ]; then
  inch apt-get update -qq
  inch apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold ammonite-live-config
  inch apt-get clean
  rm -rf "$R"/var/lib/apt/lists/*_Packages "$R"/var/lib/apt/lists/*_Translation-* "$R"/var/cache/apt/*.bin
fi
[ -x "$R/usr/lib/dracut/modules.d/95ammonite-verity/module-setup.sh" ]   || { echo "ERROR: 95ammonite-verity module missing in rootfs" >&2; exit 1; }

# Drop any legacy unpackaged initramfs-tools verity files left over from older input ISOs.
rm -f "$R/etc/initramfs-tools/hooks/ammonite-verity"       "$R/usr/share/initramfs-tools/scripts/ammonite-verity-functions"       "$R/usr/share/initramfs-tools/scripts/casper.ammonite-orig"

# #41: never build a live initrd with zfs unless the packaged live-root guard is installed.
for _guard in usr/lib/dracut/modules.d/90zfs/module-setup.sh usr/lib/dracut/modules.d/90indiana-be/module-setup.sh usr/lib/dracut/modules.d/96ammonite-live-zfs/module-setup.sh usr/lib/dracut/modules.d/97ammonite-persist/module-setup.sh; do
  [ -f "$R/$_guard" ] || { echo "ERROR: missing /$_guard; install zfs-dracut, ammonite-beadm ammonite-initramfs >= 0.2.0-1 (#41) and ammonite-live-config >= 0.2.0-1 (ammonite-live#4)" >&2; exit 1; }
done
log "dracut live initrd for $K (95ammonite-verity + 70dmsquash-live)"
inch dracut --force --no-hostonly --kver "$K"   --add "$DRACUT_LIVE_MODULES"   --add-drivers "$DRACUT_LIVE_DRIVERS"   --omit "plymouth"   "/boot/initrd.img-$K"
cleanup

log "manifest, size, mksquashfs zstd-$ZL"
chroot "$R" dpkg-query -W --showformat='${Package} ${Version}\n' > "$S/casper/filesystem.manifest"
du -sx --block-size=1 "$R" | cut -f1 > "$S/casper/filesystem.size"
cp "$R/boot/vmlinuz-$K" "$S/casper/vmlinuz"
rm -f "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity"
mksquashfs "$R" "$S/casper/filesystem.squashfs" -noappend -no-progress -comp zstd -Xcompression-level "$ZL"   -wildcards -e 'proc/*' 'sys/*' 'dev/*' 'run/*' 'tmp/*' 'var/tmp/*' 'etc/resolv.conf.ammsave' >/dev/null

log "veritysetup format (sha256, 4096/4096)"
veritysetup format --hash=sha256 --data-block-size=4096 --hash-block-size=4096   "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity" | tee "$W/verity-format.txt"
RH=$(awk '/^Root hash:/{print $3}' "$W/verity-format.txt"); [ "${#RH}" = 64 ] || { echo "no root hash" >&2; exit 1; }
echo "$RH" > "$W/verity-roothash.txt"
veritysetup verify "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity" "$RH" && echo "VERIFY_OK $RH"

log "initrd + appended cpio /conf/ammonite-verity.roothash"
cp "$R/boot/initrd.img-$K" "$S/casper/initrd"
sz=$(stat -c %s "$S/casper/initrd"); pad=$(( (512 - sz % 512) % 512 )); head -c "$pad" /dev/zero >> "$S/casper/initrd"
T=$(mktemp -d); mkdir -p "$T/conf"; echo "$RH" > "$T/conf/ammonite-verity.roothash"; chmod 644 "$T/conf/ammonite-verity.roothash"
( cd "$T" && printf 'conf\nconf/ammonite-verity.roothash\n' | cpio -o -H newc -R 0:0 --quiet ) >> "$S/casper/initrd"; rm -rf "$T"

VOLID="$(xorriso -indev "$IN" -pvd_info 2>/dev/null | sed -n 's/^Volume Id *: //p')"
VOLID="${VOLID:-AMMONITE_2604}"

log "UEFI-only systemd-boot disk image: dracut dmsquash-live + ammonite.verity_roothash=$RH (CDLABEL=$VOLID)"
build_uefi_img "$S" "$OUT" "$VOLID" "$R" "$RH"
( cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" && cat "$(basename "$OUT").sha256" )
log done
