#!/bin/bash
# lib-uefi.sh - UEFI-only systemd-boot raw disk image packaging (webaugur/ammonite#64).
# Sourced by every Live ISO builder. Uses mtools; no loop mounts or root needed.
# 2026-12-29 (webaugur/ammonite-live#1): the kernel and initrd ship only on the ESP
# (/ammonite/vmlinuz, /ammonite/initrd). They stay in the staging casper/ directory
# for building the ESP, but are left out of the final ISO9660 tree.
# 2026-12-29 (webaugur/ammonite-live#3): the output is a raw GPT disk image (.img) for
# USB sticks and VMs attached as a disk. ISO / El Torito CD boot is dropped
# (ammonite-live#2, won't fix). The ISO9660 data partition stays, so the volume label
# AMMONITE_2604 still satisfies root=live:CDLABEL=AMMONITE_2604 and xorriso can still
# read older .iso inputs and new .img inputs the same way.
# 2026-12-29 (webaugur/ammonite-live#4): a small ext4 "persistence" partition is
# appended last. On a persistent boot the packaged 97ammonite-persist dracut module
# (ammonite-live-config >= 0.2.0-1) grows it to fill the stick.

# GPT type GUID of the persistence partition; must match 10-persistence.conf in
# ammonite-live-config's 97ammonite-persist module.
AMMONITE_PERSIST_GUID=6f1c3a52-9b7e-4d0a-8c41-a33e0d5b7e19

uefi_error() { printf 'ERROR: %s\n' "$*" >&2; return 1; }

require_uefi_tools() {
  local t
  for t in xorriso mformat mcopy mmd truncate mkfs.ext4; do
    command -v "$t" >/dev/null 2>&1 || [ -x "/usr/sbin/$t" ] || { uefi_error "missing $t (install xorriso, mtools, e2fsprogs and coreutils)"; return 1; }
  done
}

find_systemd_boot() {
  local root="${1:-}" p
  local candidates=()
  [ -z "$root" ] || candidates+=("$root/usr/lib/systemd/boot/efi/systemd-bootx64.efi")
  candidates+=(/usr/lib/systemd/boot/efi/systemd-bootx64.efi)
  for p in "${candidates[@]}"; do
    if [ -s "$p" ] && [ -r "$p" ]; then printf '%s\n' "$p"; return 0; fi
  done
  uefi_error "systemd-bootx64.efi not found in the live rootfs or on the host; install systemd-boot-efi (not systemd-boot)"
}

# Restore the input image's kernel and initrd into the staging casper/ directory.
# Input may be an older .iso or a new .img; both are ISO9660 inside a GPT.
# Normal path: read them from the input's GPT EFI system partition, which is
# the only place newer images store them. Older ISOs (legacy GRUB, or systemd-boot
# ISOs built before ammonite-live#1) still carry casper/ copies in ISO9660; those
# are used when the ESP is missing or lacks the files.
restore_uefi_boot_files() {
  local iso="$1" stage="$2" start="" f esp_ok=1 tmpd
  start=$(xorriso -indev "$iso" -report_system_area plain 2>/dev/null | awk '
    /^GPT type GUID/ && $NF == "28732ac11ff8d211ba4b00a0c93ec93b" { esp=$5 }
    /^GPT start and size/ && esp != "" && $6 == esp { print $7; exit }')
  mkdir -p "$stage/casper" || return 1
  if [ -n "$start" ]; then
    tmpd=$(mktemp -d "$stage/casper/.ammonite-esp.XXXXXX") || return 1
    for f in vmlinuz initrd; do
      if ! mcopy -o -i "$iso@@$((start * 512))" "::/ammonite/$f" "$tmpd/$f" 2>/dev/null || [ ! -s "$tmpd/$f" ]; then
        esp_ok=0
      fi
    done
    if [ "$esp_ok" = 1 ]; then
      for f in vmlinuz initrd; do mv -f -- "$tmpd/$f" "$stage/casper/$f" || { rm -rf -- "$tmpd"; return 1; }; done
      rm -rf -- "$tmpd"
      return 0
    fi
    rm -rf -- "$tmpd"
  fi
  if [ -s "$stage/casper/vmlinuz" ] && [ -s "$stage/casper/initrd" ]; then return 0; fi
  uefi_error "$iso has no kernel/initrd on a GPT EFI system partition and no casper/vmlinuz + casper/initrd"
  return 1
}

clean_legacy_boot() {
  local stage="$1"
  [ -n "$stage" ] && [ -d "$stage" ] || { uefi_error "missing image staging directory"; return 1; }
  rm -rf -- "$stage/boot/grub" "$stage/efi" "$stage/EFI" "$stage/efi.img" \
    "$stage/boot.catalog" "$stage/isolinux" "$stage/System" "$stage/mach_kernel" || return 1
  if [ -d "$stage/boot" ] && [ -z "$(ls -A "$stage/boot")" ]; then rmdir "$stage/boot"; fi
  return 0
}

# build_efi_img IMAGE STAGING ROOTFS VOLID [ROOTHASH]
build_efi_img() (
  set -euo pipefail
  img="$1"; stage="$2"; root="$3"; volid="${4:-AMMONITE_2604}"; rh="${5:-}"
  require_uefi_tools
  loader=$(find_systemd_boot "$root")
  for f in vmlinuz initrd; do
    [ -s "$stage/casper/$f" ] || { uefi_error "missing $stage/casper/$f"; exit 1; }
    [ "$(stat -c %s "$stage/casper/$f")" -lt 4294967296 ] || { uefi_error "$f is too large for FAT32"; exit 1; }
  done
  if [ -n "$rh" ] && ! [[ "$rh" =~ ^[0-9a-f]{64}$ ]]; then uefi_error "invalid dm-verity root hash"; exit 1; fi
  bytes=$(( $(stat -c %s "$stage/casper/vmlinuz") + $(stat -c %s "$stage/casper/initrd") ))
  size_mb=$(( (bytes + 1048575) / 1048576 + 32 ))
  [ "$size_mb" -ge 64 ] || size_mb=64

  cfg=$(mktemp -d "$(dirname "$img")/.ammonite-loader.XXXXXX")
  trap 'rm -rf -- "$cfg"' EXIT
  cat > "$cfg/loader.conf" <<'EOF'
default ammonite-live.conf
timeout 0
console-mode max
editor yes
EOF
  base="root=live:CDLABEL=$volid rd.live.image rd.live.dir=casper rd.live.squashimg=filesystem.squashfs rd.live.overlay.overlayfs=1 ammonite.verity=1"
  quiet="quiet splash loglevel=3 systemd.show_status=no rd.udev.log_level=3 vt.global_cursor_default=0 plymouth.enable=0"
  entry() {
    local name="$1" title="$2" order="$3" opts="$base $4"
    [ -z "$rh" ] || opts="$opts ammonite.verity_roothash=$rh"
    printf 'title %s\nsort-key %s\nlinux /ammonite/vmlinuz\ninitrd /ammonite/initrd\noptions %s\n' \
      "$title" "$order" "$opts" > "$cfg/$name.conf"
  }
  # ammonite.persist=1 instead of rd.overlay=LABEL=...: dracut 110 would mount a
  # matching label from any disk, and dmsquash-live waits for Enter when it is
  # missing. Without this flag dracut uses a temporary overlay.
  persist="ammonite.persist=1"
  entry ammonite-live "Ammonite Live 26.04" 1 "$persist $quiet"
  entry ammonite-fresh "Ammonite Live (fresh, no persistence)" 2 "$quiet"
  entry ammonite-recovery "Ammonite Recovery" 3 "ammonite.recovery=1 $quiet"
  entry ammonite-serial "Ammonite Live (Serial console, text boot log)" 4 "$persist console=tty0 console=ttyS0,115200n8 plymouth.enable=0"
  entry ammonite-safe-graphics "Ammonite Live (Safe graphics)" 5 "$persist nomodeset plymouth.enable=0"

  rm -f -- "$img"
  truncate -s "${size_mb}M" "$img"
  mformat -i "$img" -F ::
  mmd -i "$img" ::/EFI ::/EFI/BOOT ::/loader ::/loader/entries ::/ammonite
  mcopy -o -i "$img" "$loader" ::/EFI/BOOT/BOOTX64.EFI
  mcopy -o -i "$img" "$cfg/loader.conf" ::/loader/loader.conf
  for f in "$cfg"/ammonite-*.conf; do
    mcopy -o -i "$img" "$f" "::/loader/entries/$(basename "$f")"
    printf '%s:\n' "$(basename "$f")"
    cat "$f"
  done
  mcopy -o -i "$img" "$stage/casper/vmlinuz" ::/ammonite/vmlinuz
  mcopy -o -i "$img" "$stage/casper/initrd" ::/ammonite/initrd
)

# build_persist_img IMAGE
# Empty 16 MiB ext4 filesystem labeled "persistence" in a regular file. 4 KiB
# blocks and one inode per 8 KiB keep it usable after it is grown on first boot.
# The initrd creates the overlay directories as root.
build_persist_img() (
  set -euo pipefail
  PATH="$PATH:/usr/sbin:/sbin"
  rm -f -- "$1"
  truncate -s 16M "$1"
  mkfs.ext4 -q -F -t ext4 -b 4096 -i 8192 -m 0 -L persistence -E root_owner=0:0 "$1"
)

# build_uefi_img STAGING OUTPUT VOLID ROOTFS [ROOTHASH]
# Writes a raw GPT disk image (ammonite-live#3). Call only after the final initrd
# (including any dm-verity roothash) is staged.
# Layout written by xorriso: protective MBR, GPT, partition 1 = ISO9660 data
# (label VOLID, casper/filesystem.squashfs + filesystem.verity), partition 2 =
# appended FAT32 ESP (systemd-boot, /ammonite/vmlinuz, /ammonite/initrd),
# partition 3 = ext4 persistence, backup GPT at the end of the file. No El Torito boot record or boot catalog.
build_uefi_img() (
  set -euo pipefail
  stage="$1"; out="$2"; volid="${3:-AMMONITE_2604}"; root="$4"; rh="${5:-}"
  require_uefi_tools
  clean_legacy_boot "$stage"
  mkdir -p "$(dirname "$out")"
  tmp=$(mktemp -d "$(dirname "$stage")/.ammonite-uefi.XXXXXX")
  outtmp=""
  trap 'rm -rf -- "$tmp"; if [ -n "$outtmp" ]; then rm -rf -- "$outtmp"; fi' EXIT
  build_efi_img "$tmp/efi.img" "$stage" "$root" "$volid" "$rh"
  build_persist_img "$tmp/persistence.img"
  # Mirror only the small boot manager into the ISO9660 data partition; the kernel
  # and initrd are loaded from the ESP.
  mkdir -p "$stage/EFI/BOOT"
  cp "$(find_systemd_boot "$root")" "$stage/EFI/BOOT/BOOTX64.EFI"
  outtmp=$(mktemp -d "$(dirname "$out")/.ammonite-img.XXXXXX")
  # -append_partition + -appended_part_as_gpt produce the GPT disk layout on their
  # own (verified without any El Torito option). No -e / -no-emul-boot, so the
  # image has no El Torito catalog and is not meant to boot as a CD.
  # ammonite-live#1: the ESP already holds the kernel and initrd, so do not also
  # write the staging casper/ copies into ISO9660. The staging files themselves
  # are kept for the ESP build and later checks.
  # -no-pad drops xorriso's 300 KiB CD padding, which otherwise becomes a "Gap1"
  # partition after the last appended one and would block growth.
  # -partition_offset 16 gives partition 1 its own ISO9660 superblock. The initrd
  # mounts that partition, because a mounted whole disk would exclude the
  # persistence partition.
  xorriso -as mkisofs -o "$outtmp/image.img" -V "$volid" -r -no-pad -partition_offset 16 \
    -x "$stage/casper/vmlinuz" -x "$stage/casper/initrd" \
    -append_partition 2 0xef "$tmp/efi.img" \
    -append_partition 3 "$AMMONITE_PERSIST_GUID" "$tmp/persistence.img" \
    -appended_part_as_gpt \
    "$stage"
  chmod 644 "$outtmp/image.img"
  mv -f -- "$outtmp/image.img" "$out"
)

# Compatibility name for older callers.
build_uefi_iso() { build_uefi_img "$@"; }

# live_default_input DIR BASENAME
# Prefer DIR/BASENAME.img when it exists, otherwise DIR/BASENAME.iso (older inputs).
live_default_input() {
  if [ -f "$1/$2.img" ]; then printf '%s\n' "$1/$2.img"; else printf '%s\n' "$1/$2.iso"; fi
}
