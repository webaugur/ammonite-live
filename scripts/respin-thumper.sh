#!/bin/bash
# respin-thumper.sh - build the Thumper LLM Server image as a layer on top of the Ammonite OS Live image.
# Extracts the current Ammonite Live image into WORKDIR (work-thumper/), enables Ubuntu "restricted",
# installs the NVIDIA 580-server driver + LLM server tools and the thumper-llm .deb in a chroot,
# enables llama-server.service, then hands over to verity-respin.sh (initrd rebuild, mksquashfs,
# dm-verity, UEFI-only systemd-boot repack). Every Ammonite OS respin therefore flows into Thumper.
#
# Usage: sudo bash scripts/respin-thumper.sh [--in IN.iso|IN.img] [--out OUT.img] [--thumper-deb PATH] [extra.deb ...]
#   default IN:  ../release/ammonite-live-26.04-amd64.img if it exists, else ../release/ammonite-live-26.04-amd64.iso (left untouched)
#   default OUT: ../release/thumper-llm-server-26.04-amd64.img (+ .img.sha256, chowned to the sudo user)
#   default .deb: newest thumper-llm_*.deb in ../thumper-llm/out, ../thumper-llm/packaging/out,
#                 ../thumper-llm, or ../ammonite-gh-pages/pool (searched in that order)
# Env: WORKDIR (default ../work-thumper), ZSTD_LEVEL (default 15). Needs network (apt in the chroot).
# 2026-12-18 Grok Bot: first version (Thumper LLM Server ISO rebase, agreed with The Brain).
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE"); GA=$(dirname "$LIVE")
IN=""
OUT="$LIVE/release/thumper-llm-server-26.04-amd64.img"
export WORKDIR="${WORKDIR:-$LIVE/work-thumper}"
DEBS=()
while [ $# -gt 0 ]; do
  case $1 in
    --in) [ $# -ge 2 ] || { echo "--in needs a path" >&2; exit 2; }; IN=$(readlink -f -m "$2"); shift 2 ;;
    --out) [ $# -ge 2 ] || { echo "--out needs a path" >&2; exit 2; }; OUT=$(readlink -f -m "$2"); shift 2 ;;
    --thumper-deb) [ $# -ge 2 ] || { echo "--thumper-deb needs a path" >&2; exit 2; }
                   DEBS+=("$(readlink -f -m "$2")"); shift 2 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *.deb) DEBS+=("$(readlink -f -m "$1")"); shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
if [ ${#DEBS[@]} = 0 ]; then
  for dir in "$GA/thumper-llm/dist" "$GA/thumper-llm/out" "$GA/thumper-llm/packaging/out" "$GA/thumper-llm" "$GA/ammonite-gh-pages/pool"; do
    [ -d "$dir" ] || continue
    newest=$(find "$dir" -maxdepth 1 -type f -name 'thumper-llm_*.deb' -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2-)
    if [ -n "$newest" ]; then DEBS+=("$newest"); echo "thumper-llm .deb (newest in $dir): $(basename "$newest")"; break; fi
  done
  [ ${#DEBS[@]} -gt 0 ] || { echo "no thumper-llm_*.deb found in $GA/thumper-llm/{dist,out,packaging/out,}, $GA/ammonite-gh-pages/pool; pass --thumper-deb PATH" >&2; exit 1; }
fi

# apt packages: NVIDIA 580-server (TITAN Xp, sm_61; lives in restricted) + LLM server tools
APT_PKGS=(nvidia-driver-580-server nvidia-utils-580-server numactl pciutils curl jq lm-sensors python3)

# shellcheck source=lib-live.sh
. "$HERE/lib-live.sh"
export PATH="$PATH:/usr/sbin:/sbin"
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
[ -n "$IN" ] || IN=$(live_default_input "$LIVE/release" ammonite-live-26.04-amd64)
[ -f "$IN" ] || die "no input image: $IN (build the Ammonite Live image first: sudo bash $HERE/respin-latest.sh)"
[ "$IN" != "$OUT" ] || die "--out must differ from --in"
for d in "${DEBS[@]}"; do [ -f "$d" ] || die "not found: $d"; done
for d in "${DEBS[@]}"; do dpkg-deb -f "$d" Package >/dev/null 2>&1 || die "not a .deb: $d"; done
require_uefi_tools || exit 1
for t in xorriso unsquashfs mksquashfs cpio chroot veritysetup; do command -v "$t" >/dev/null || die "missing $t"; done
mkdir -p "$WORKDIR" "$(dirname "$OUT")"
avail=$(df -Pk "$WORKDIR" | awk 'NR==2 {print $4}')
[ "$avail" -ge 14680064 ] || die "need 14 GiB free under $WORKDIR (have $((avail/1048576)) GiB)"
T0=$SECONDS
trap umount_chroot EXIT
umount_chroot   # stale mounts from an interrupted run
if [ -e "$ROOTFS" ] || [ -e "$STAGING" ]; then
  log "removing previous work tree"; rm -rf --one-file-system "$ROOTFS" "$STAGING"
fi

log "extract $IN"
mkdir -p "$STAGING"
xorriso -osirrox on -indev "$IN" -extract / "$STAGING" >/dev/null 2>&1
chmod -R u+w "$STAGING"
restore_uefi_boot_files "$IN" "$STAGING"
clean_legacy_boot "$STAGING"
[ -f "$STAGING/casper/filesystem.squashfs" ] || die "$IN has no casper/filesystem.squashfs"
unsquashfs -q -d "$ROOTFS" "$STAGING/casper/filesystem.squashfs" >/dev/null
rm -f "$STAGING/casper/filesystem.squashfs" "$STAGING/casper/filesystem.verity"
[ -x "$ROOTFS/usr/bin/dpkg" ] || die "unsquashfs produced no rootfs"

mount_chroot

log "apt sources: enable restricted (NVIDIA driver)"
SRC="$ROOTFS/etc/apt/sources.list.d/ubuntu.sources"
[ -f "$SRC" ] || die "missing $SRC"
# deb822: add "restricted" to every Components: line that lacks it (idempotent).
awk '
  /^Components:/ {
    for (i = 2; i <= NF; i++) if ($i == "restricted") { print; next }
    print $0 " restricted"; next
  }
  { print }
' "$SRC" > "$SRC.thumper-tmp" && mv -f "$SRC.thumper-tmp" "$SRC"
grep -q '^Components:.*\<restricted\>' "$SRC" || die "could not enable restricted in $SRC"
grep '^Components:' "$SRC" | sort -u

log "installing ${APT_PKGS[*]} + ${#DEBS[@]} .deb(s)"
rm -rf "$ROOTFS/tmp/thumper-debs"; mkdir -p "$ROOTFS/tmp/thumper-debs"
cp "${DEBS[@]}" "$ROOTFS/tmp/thumper-debs/"
ls -1 "$ROOTFS/tmp/thumper-debs"
in_chroot apt-get update
in_chroot sh -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@" /tmp/thumper-debs/*.deb' \
  sh "${APT_PKGS[@]}"
rm -rf "$ROOTFS/tmp/thumper-debs"

log "enable llama-server.service"
[ -e "$ROOTFS/usr/lib/systemd/system/llama-server.service" ] || [ -e "$ROOTFS/lib/systemd/system/llama-server.service" ] \
  || [ -e "$ROOTFS/etc/systemd/system/llama-server.service" ] || die "llama-server.service not installed (is it in the thumper-llm .deb?)"
in_chroot systemctl enable llama-server.service || die "systemctl enable llama-server.service failed"
# David: keep the Ammonite desktop on Thumper (live + installed) for local troubleshooting.
DT=$(in_chroot systemctl get-default 2>/dev/null || true); log "default target: ${DT:-unknown}"

in_chroot apt-get clean
# keep the apt package lists, only drop download caches (same as respin-latest.sh)
rm -rf "$ROOTFS"/var/cache/apt/*.bin
: > "$ROOTFS/etc/machine-id"
umount_chroot

log "verity-respin.sh (initrd, squashfs, dm-verity, disk image)"
bash "$HERE/verity-respin.sh" "$IN" "$OUT"

log "feature check"
rootfs_has() {
  local p="$1" tgt hop=0
  while [ -L "$ROOTFS/$p" ] && [ "$hop" -lt 8 ]; do
    tgt=$(readlink "$ROOTFS/$p")
    case $tgt in
      /*) p="${tgt#/}" ;;
      *)  p="$(dirname "$p")/$tgt" ;;
    esac
    hop=$((hop + 1))
  done
  [ -e "$ROOTFS/$p" ]
}
miss=0
for f in usr/bin/nvidia-smi usr/bin/numactl usr/bin/jq usr/bin/sensors \
         etc/systemd/system/multi-user.target.wants/llama-server.service; do
  if rootfs_has "$f"; then echo "have /$f"; else echo "MISSING /$f"; miss=1; fi
done
if rootfs_has "usr/bin/llama-server" || rootfs_has "usr/local/bin/llama-server"; then echo "have llama-server"; else echo "MISSING llama-server (usr/bin or usr/local/bin)"; miss=1; fi
ls "$ROOTFS"/lib/modules/*/updates/dkms/nvidia.ko* "$ROOTFS"/lib/modules/*/kernel/nvidia*/nvidia.ko* 2>/dev/null | sed "s|$ROOTFS||;s|^|have |" | head -3 || true
[ "$miss" = 0 ] || die "some Thumper features are missing (see above); $OUT may be incomplete"

[ -n "${SUDO_UID:-}" ] && chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$OUT" "$OUT.sha256"
log "done in $((SECONDS-T0))s: $OUT ($(stat -c %s "$OUT") bytes)"
