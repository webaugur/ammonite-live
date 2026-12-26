#!/bin/bash
# finish-repack.sh - Resume an interrupted respin-latest.sh after mksquashfs completed.
# Runs dm-verity hash generation, initrd roothash append, grub.cfg update, xorriso repack,
# and the initrd/feature verification checks against existing work/rootfs + work/iso-staging.
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE")
IN="${1:-$LIVE/ammonite-live-26.04-amd64.iso}"
OUT="${2:-$LIVE/release/ammonite-live-26.04-amd64.iso}"
W="${WORKDIR:-$LIVE/work}"
R="$W/rootfs"
S="$W/iso-staging"
T0=$SECONDS
log() { printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

command -v veritysetup >/dev/null || { echo "veritysetup not found; install cryptsetup-bin first" >&2; exit 1; }
[ -s "$S/casper/filesystem.squashfs" ] || { echo "missing $S/casper/filesystem.squashfs" >&2; exit 1; }
# shellcheck disable=SC2012
K=$(ls "$R/lib/modules" | sort -V | tail -1)
[ -s "$R/boot/initrd.img-$K" ] || { echo "missing $R/boot/initrd.img-$K" >&2; exit 1; }

log "veritysetup format (sha256, 4096/4096)"
rm -f "$S/casper/filesystem.verity"
veritysetup format --hash=sha256 --data-block-size=4096 --hash-block-size=4096 \
  "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity" | tee "$W/verity-format.txt"
RH=$(awk '/^Root hash:/{print $3}' "$W/verity-format.txt")
[ "${#RH}" = 64 ] || { echo "no root hash" >&2; exit 1; }
echo "$RH" > "$W/verity-roothash.txt"
veritysetup verify "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity" "$RH" && echo "VERIFY_OK $RH"

log "initrd + appended cpio /conf/ammonite-verity.roothash"
cp "$R/boot/initrd.img-$K" "$S/casper/initrd"
sz=$(stat -c %s "$S/casper/initrd"); pad=$(( (512 - sz % 512) % 512 ))
head -c "$pad" /dev/zero >> "$S/casper/initrd"
T=$(mktemp -d); mkdir -p "$T/conf"; echo "$RH" > "$T/conf/ammonite-verity.roothash"; chmod 644 "$T/conf/ammonite-verity.roothash"
( cd "$T" && printf 'conf\nconf/ammonite-verity.roothash\n' | cpio -o -H newc -R 0:0 --quiet ) >> "$S/casper/initrd"
rm -rf "$T"

log "grub.cfg: ammonite.verity_roothash on every dracut live entry"
# #41: standalone repacks may start from a GRUB config written before the recovery entry existed.
if ! grep -q 'ammonite.recovery=1' "$S/boot/grub/grub.cfg"; then
  _live_line=$(grep -m1 -E '^ *linux /casper/vmlinuz .*root=live:' "$S/boot/grub/grub.cfg" || true)
  [ -n "$_live_line" ] || { echo "ERROR: no live GRUB entry from which to create the recovery entry" >&2; exit 1; }
  {
    echo 'menuentry "Ammonite Recovery (boot or repair an installed system)" --id ammonite-recovery {'
    echo "$_live_line ammonite.recovery=1"
    echo '    initrd /casper/initrd'
    echo '}'
  } >> "$S/boot/grub/grub.cfg"
fi
sed -i -E -e '/^set timeout_style=/d' -e 's/^set timeout=.*/set timeout=3\nset timeout_style=menu/' "$S/boot/grub/grub.cfg"
sed -i -E "s#( ammonite\.verity_roothash=[0-9a-f]+)##g" "$S/boot/grub/grub.cfg"
sed -i -E "s#^( *linux /casper/vmlinuz .*)#\1 ammonite.verity_roothash=$RH#" "$S/boot/grub/grub.cfg"
grep -n 'linux ' "$S/boot/grub/grub.cfg"

log "xorriso repack -> $OUT"
mkdir -p "$(dirname "$OUT")"
rm -f "$OUT" "$S/boot.catalog"
xorriso -as mkisofs -o "$OUT" -V "$(xorriso -indev "$IN" -pvd_info 2>/dev/null | sed -n 's/^Volume Id *: //p')" \
  --grub2-mbr --interval:local_fs:0s-15s:zero_mbrpt,zero_gpt,zero_apm:"$IN" \
  --protective-msdos-label -partition_cyl_align off -partition_offset 0 -partition_hd_cyl 92 -partition_sec_hd 32 \
  -apm-block-size 2048 -hfsplus -efi-boot-part --efi-boot-image \
  -c /boot.catalog -b /boot/grub/i386-pc/eltorito.img -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
  -eltorito-alt-boot -e /efi.img -no-emul-boot -boot-load-size 5760 \
  -r "$S" 2>&1 | tail -3
( cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" && cat "$(basename "$OUT").sha256" )

log "initrd check"
LIST=$(lsinitrd "$S/casper/initrd" 2>/dev/null || true)
for want in usr/bin/ammonite-splash themes/default/theme.json virtio-gpu.ko snd-hda-intel.ko ammonite-verity; do
  if printf '%s\n' "$LIST" | grep -q "$want"; then echo "initrd has $want"; else echo "WARNING: initrd lacks $want"; fi
done
if printf '%s\n' "$LIST" | grep -q 'bin/plymouthd'; then echo "WARNING: plymouthd is in the initrd"; else echo "plymouthd not in the initrd"; fi

log "feature check"
miss=0
for f in usr/bin/ammonite-time-slider usr/share/applications/com.webaugur.Ammonite.TimeSlider.desktop \
         "etc/skel/.local/share/nautilus/scripts/Time Slider" etc/ammonite/snapshot.conf \
         usr/sbin/beadm usr/sbin/indiana-be-apt-snapshot usr/lib/dracut/modules.d/90indiana-be/indiana-be-pivot.sh etc/apt/apt.conf.d/80indiana-be-snapshot \
         usr/sbin/dtrace-kit usr/bin/dtrace-kit usr/sbin/zfs usr/sbin/zpool usr/sbin/ammonite-snapshot usr/lib/systemd/system/ammonite-snapshot.timer usr/bin/bpftrace usr/sbin/mkfs.fat usr/sbin/sgdisk \
         usr/bin/efibootmgr usr/bin/ukify usr/bin/rsync usr/sbin/debootstrap usr/lib/dracut/modules.d/95ammonite-verity/module-setup.sh usr/lib/dracut/modules.d/80ammonite-initramfs/module-setup.sh \
         etc/opt/chrome/policies/managed/chrome-polish.json etc/opt/chrome/policies/managed/indianadell-no-ai.json \
         etc/opt/chrome/policies/managed/hardware-acceleration.json etc/chromium/policies/managed/chrome-polish.json \
         usr/bin/ammonite-chrome usr/share/ammonite-chrome/clans/wallpapers/wildpotato-dark.jpg \
         usr/sbin/ammonite-install usr/share/ammonite-install/setup-efi-uki.sh usr/share/applications/ammonite-install.desktop \
         "etc/skel/Desktop/Install Ammonite OS.desktop" usr/bin/ammonite-recovery usr/libexec/ammonite-recovery-helper usr/share/pixmaps/ammonite-recovery.png usr/share/applications/ammonite-recovery.desktop "etc/skel/Desktop/Ammonite Recovery.desktop" etc/modules-load.d/zfs.conf usr/sbin/gparted usr/bin/gnome-disks usr/bin/testdisk \
         usr/sbin/ammonite-zram-setup usr/lib/systemd/system/zram-swap.service etc/systemd/system/swap.target.wants/zram-swap.service \
         etc/sysctl.d/60-zram.conf usr/libexec/ammonite-dm-presence usr/libexec/ammonite-trust-desktop-icons \
         etc/systemd/system/ammonite-autologin.service usr/share/glib-2.0/schemas/org.freedesktop.Tracker3.Miner.Files.gschema.xml \
         usr/share/icons/Ammonite-Cherokee-WildPotato/index.theme; do
  if [ -e "$R/$f" ]; then echo "have /$f"; else echo "MISSING /$f"; miss=1; fi
done
nbt=$(find "$R/usr/share/indiana-dtrace" -name '*.bt' | wc -l)
echo "dtrace-kit .bt scripts: $nbt"; [ "$nbt" -eq 7 ] || miss=1
ndeb=$(find "$R/usr/share/ammonite-install/debs" -name "*.deb" | wc -l); echo "installer offline .debs: $ndeb"; [ "$ndeb" -ge 2 ] || miss=1
[ "$miss" = 0 ] || echo "WARNING: some features are missing (see above)"

[ -n "${SUDO_UID:-}" ] && chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$OUT" "$OUT.sha256" "$(dirname "$OUT")"
log "done in $((SECONDS-T0))s: $OUT ($(stat -c %s "$OUT") bytes)"
