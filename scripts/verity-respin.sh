#!/bin/bash
# verity-respin.sh - replace casper's MD5 check with dm-verity (SHA-256) and respin
# ammonite-live-26.04-amd64.iso without grub-mkrescue (xorriso boot replay keeps the
# exact hybrid BIOS+UEFI boot setup of the input ISO).
# Usage: sudo WORKDIR=/path ./verity-respin.sh IN.iso OUT.iso
#   needs: unsquashfs mksquashfs veritysetup xorriso cpio (host); network for apt in chroot
# 2026-12-12 Indiana: first version.
# 2026-12-13 Grok Bot: casper patch is idempotent (respin-latest.sh feeds it a rootfs from a verity ISO).
set -euo pipefail
IN=$(readlink -f "$1"); OUT=$(readlink -f -m "$2")
W="${WORKDIR:-$(pwd)}"; R="$W/rootfs"; S="$W/iso-staging"; ZL="${ZSTD_LEVEL:-15}"
export LC_ALL=C.UTF-8
log(){ printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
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
  log "extract ISO + rootfs"
  rm -rf "$S"; mkdir -p "$S"; xorriso -osirrox on -indev "$IN" -extract / "$S" >/dev/null 2>&1; chmod -R u+w "$S"
  unsquashfs -q -d "$R" "$S/casper/filesystem.squashfs" >/dev/null
fi
K=$(ls "$R/lib/modules" | sort -V | tail -1)

log "kill MD5: mask casper-md5check.service, drop /md5sum.txt"
ln -sf /dev/null "$R/etc/systemd/system/casper-md5check.service"
rm -f "$S/md5sum.txt"

log "install cryptsetup-bin (veritysetup) in rootfs"
chroot_up
if [ ! -x "$R/usr/sbin/veritysetup" ]; then
  inch apt-get update -qq
  inch apt-get install -y --no-install-recommends cryptsetup-bin
  inch apt-get clean
  rm -rf "$R"/var/lib/apt/lists/*_Packages "$R"/var/lib/apt/lists/*_Translation-* "$R"/var/cache/apt/*.bin
fi

log "initramfs hook + casper patch"
install -D -m 755 /dev/stdin "$R/etc/initramfs-tools/hooks/ammonite-verity" <<'HOOK'
#!/bin/sh
# Ammonite Live: dm-verity (SHA-256) for /casper/filesystem.squashfs
PREREQ=""
prereqs() { echo "$PREREQ"; }
case "$1" in prereqs) prereqs; exit 0 ;; esac
. /usr/share/initramfs-tools/hook-functions
copy_exec /usr/sbin/veritysetup /sbin
copy_exec /usr/sbin/dmsetup /sbin
copy_exec /usr/sbin/losetup /sbin
manual_add_modules dm-verity dm-mod loop squashfs sha256_generic sha256-ssse3 sha256_x86_64
exit 0
HOOK
install -D -m 644 /dev/stdin "$R/usr/share/initramfs-tools/scripts/ammonite-verity-functions" <<'FUNCS'
# Ammonite Live: dm-verity (SHA-256) open for casper's filesystem.squashfs. Sourced by casper.
# Root hash: /conf/ammonite-verity.roothash (appended to the initrd) and/or
# ammonite.verity_roothash=<hex> on the kernel cmdline; if both are present they must match.
# Fails closed: never falls back to the unverified squashfs.
ammonite_verity_fail() {
    echo "ammonite-verity: FATAL: $* - refusing to boot an unverified filesystem.squashfs" > /dev/kmsg 2>/dev/null
    echo "ammonite-verity: $*" >> /run/ammonite-verity.log 2>/dev/null
    while :; do
        echo "ammonite-verity: FATAL: $* - refusing to boot an unverified filesystem.squashfs" > /dev/console 2>/dev/null
        panic "ammonite-verity: $*" < /dev/console > /dev/console 2>&1
    done
}
ammonite_verity_open() {
    av_img="$1"; av_hash="$2"; av_name=ammonite-rootfs
    if [ -b "/dev/mapper/$av_name" ]; then echo "/dev/mapper/$av_name"; return 0; fi
    [ -e "$av_hash" ] || ammonite_verity_fail "hash tree $av_hash is missing"
    av_cmd=""; for av_x in $(cat /proc/cmdline); do
        case "$av_x" in ammonite.verity_roothash=*) av_cmd="${av_x#ammonite.verity_roothash=}" ;; esac
    done
    av_ird=""; [ -r /conf/ammonite-verity.roothash ] && read -r av_ird < /conf/ammonite-verity.roothash
    if [ -n "$av_cmd" ] && [ -n "$av_ird" ] && [ "$av_cmd" != "$av_ird" ]; then
        ammonite_verity_fail "root hash mismatch: cmdline $av_cmd vs initrd $av_ird"
    fi
    av_rh="${av_ird:-$av_cmd}"; av_src=initrd; [ -n "$av_ird" ] || av_src=cmdline
    [ -n "$av_cmd" ] && [ -n "$av_ird" ] && av_src="initrd+cmdline"
    case "$av_rh" in ""|*[!0-9a-f]*) ammonite_verity_fail "no valid root hash (initrd or ammonite.verity_roothash=)" ;; esac
    [ "${#av_rh}" -eq 64 ] || ammonite_verity_fail "root hash is not 64 hex chars"
    modprobe -q dm-verity 2>/dev/null
    av_dl=$(losetup -f --show -r "$av_img") || ammonite_verity_fail "losetup $av_img failed"
    av_hl=$(losetup -f --show -r "$av_hash") || ammonite_verity_fail "losetup $av_hash failed"
    veritysetup open "$av_dl" "$av_name" "$av_hl" "$av_rh" >&2 \
        || ammonite_verity_fail "veritysetup open failed (bad root hash or corrupt hash tree)"
    [ -b "/dev/mapper/$av_name" ] || dmsetup mknodes >&2
    [ -b "/dev/mapper/$av_name" ] || ammonite_verity_fail "/dev/mapper/$av_name did not appear"
    av_st=$(dmsetup status "$av_name" 2>&1)
    case "$av_st" in *" verity V"*) ;; *) ammonite_verity_fail "dm-verity status not valid: $av_st" ;; esac
    echo "ammonite-verity: $av_img verified via $av_hash, root hash $av_rh ($av_src), $av_st" > /dev/kmsg 2>/dev/null
    echo "data=$av_dl hash=$av_hl roothash=$av_rh source=$av_src status=$av_st" >> /run/ammonite-verity.log
    echo "/dev/mapper/$av_name"
}
FUNCS
C="$R/usr/share/initramfs-tools/scripts/casper"
# 2026-12-13: a rootfs unpacked from a verity ISO already has the patched casper script (the
# .ammonite-orig copy is excluded from the squashfs) - keep it instead of failing the pattern check.
if grep -q ammonite_verity_open "$C" && [ ! -e "$C.ammonite-orig" ]; then
  log "casper already patched for dm-verity (rootfs from a verity ISO)"
else
[ -e "$C.ammonite-orig" ] || cp -a "$C" "$C.ammonite-orig"
cp -a "$C.ammonite-orig" "$C"
python3 - "$C" <<'PY'
import sys
p=sys.argv[1]; s=open(p).read()
old='''        *.squashfs|*.ext2)
            echo $(setup_loop "$1" "loop" "/sys/block/loop*")'''
new='''        *.squashfs)
            # Ammonite: dm-verity (SHA-256) when a hash tree or an embedded root hash exists
            if [ -e "${1%.squashfs}.verity" ] || [ -s /conf/ammonite-verity.roothash ]; then
                ammonite_verity_open "$1" "${1%.squashfs}.verity"
            else
                echo $(setup_loop "$1" "loop" "/sys/block/loop*")
            fi
            ;;
        *.ext2)
            echo $(setup_loop "$1" "loop" "/sys/block/loop*")'''
assert s.count(old)==1, "casper get_backing_device pattern not found"
s=s.replace(old,new)
anchor='get_backing_device() {'
assert s.count(anchor)==1
s=s.replace(anchor,'. /scripts/ammonite-verity-functions\n\n'+anchor)
open(p,'w').write(s)
PY
fi
sed -n '/^get_backing_device() {/,/^}/p' "$C"

log "update-initramfs -u -k $K"
inch update-initramfs -u -k "$K"
cleanup

log "manifest, size, mksquashfs zstd-$ZL"
chroot "$R" dpkg-query -W --showformat='${Package} ${Version}\n' > "$S/casper/filesystem.manifest"
du -sx --block-size=1 "$R" | cut -f1 > "$S/casper/filesystem.size"
cp "$R/boot/vmlinuz-$K" "$S/casper/vmlinuz"
rm -f "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity"
mksquashfs "$R" "$S/casper/filesystem.squashfs" -noappend -no-progress -comp zstd -Xcompression-level "$ZL" \
  -wildcards -e 'proc/*' 'sys/*' 'dev/*' 'run/*' 'tmp/*' 'var/tmp/*' 'etc/resolv.conf.ammsave' \
  'usr/share/initramfs-tools/scripts/casper.ammonite-orig' >/dev/null

log "veritysetup format (sha256, 4096/4096)"
veritysetup format --hash=sha256 --data-block-size=4096 --hash-block-size=4096 \
  "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity" | tee "$W/verity-format.txt"
RH=$(awk '/^Root hash:/{print $3}' "$W/verity-format.txt"); [ "${#RH}" = 64 ] || { echo "no root hash" >&2; exit 1; }
echo "$RH" > "$W/verity-roothash.txt"
veritysetup verify "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity" "$RH" && echo "VERIFY_OK $RH"

log "initrd + appended cpio /conf/ammonite-verity.roothash"
cp "$R/boot/initrd.img-$K" "$S/casper/initrd"
sz=$(stat -c %s "$S/casper/initrd"); pad=$(( (512 - sz % 512) % 512 )); head -c "$pad" /dev/zero >> "$S/casper/initrd"
T=$(mktemp -d); mkdir -p "$T/conf"; echo "$RH" > "$T/conf/ammonite-verity.roothash"; chmod 644 "$T/conf/ammonite-verity.roothash"
( cd "$T" && printf 'conf\nconf/ammonite-verity.roothash\n' | cpio -o -H newc -R 0:0 --quiet ) >> "$S/casper/initrd"; rm -rf "$T"

log "grub.cfg: ammonite.verity_roothash on every casper entry"
sed -i -E -e '/^set timeout_style=/d' -e 's/^set timeout=.*/set timeout=0\nset timeout_style=hidden/' "$S/boot/grub/grub.cfg"
sed -i -E "s#^( *linux /casper/vmlinuz boot=casper)( ammonite.verity_roothash=[0-9a-f]+)?#\1 ammonite.verity_roothash=$RH#" "$S/boot/grub/grub.cfg"
grep -n 'linux ' "$S/boot/grub/grub.cfg"


# --- repack (replaces the xorriso -boot_image replay block, which fails with
# "Overlapping GPT entries" on grub-mkrescue ISOs): mkisofs options from
# xorriso -report_el_torito as_mkisofs on the input ISO.
rm -f "$OUT" "$S/boot.catalog"
xorriso -as mkisofs -o "$OUT" -V "$(xorriso -indev "$IN" -pvd_info 2>/dev/null | sed -n 's/^Volume Id *: //p')" \
  --grub2-mbr --interval:local_fs:0s-15s:zero_mbrpt,zero_gpt,zero_apm:"$IN" \
  --protective-msdos-label -partition_cyl_align off -partition_offset 0 -partition_hd_cyl 92 -partition_sec_hd 32 \
  -apm-block-size 2048 -hfsplus -efi-boot-part --efi-boot-image \
  -c /boot.catalog -b /boot/grub/i386-pc/eltorito.img -no-emul-boot -boot-load-size 4 -boot-info-table --grub2-boot-info \
  -eltorito-alt-boot -e /efi.img -no-emul-boot -boot-load-size 5760 \
  -r "$S" 2>&1 | tail -3
( cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" && cat "$(basename "$OUT").sha256" )
log done
