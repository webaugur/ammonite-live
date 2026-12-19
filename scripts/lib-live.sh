#!/bin/bash
# lib-live.sh - shared helpers for build-base.sh and inject-debs.sh
# Sourced, not executed. Expects WORKDIR to be set by the caller.
#
# Layout (all under WORKDIR):
#   rootfs/       unpacked live root filesystem (kept between runs for respins)
#   iso-staging/  ISO tree: casper/, boot/grub/grub.cfg, .disk/, md5sum.txt
#   debs/         drop-in folder for local .debs
#   assets/       ammonite-archive-keyring.gpg
#   extensions/   top-menubar@webaugur.com source
#   images/       output ISO

: "${WORKDIR:?WORKDIR must be set}"
ROOTFS="$WORKDIR/rootfs"
STAGING="$WORKDIR/iso-staging"
IMAGES="$WORKDIR/images"
ISO_NAME="${ISO_NAME:-ammonite-live-26.04-amd64.iso}"
ISO_VOLID="${ISO_VOLID:-AMMONITE_2604}"
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
mkdir -p "$WORKDIR/logs"

log() { printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---- chroot bind mounts -------------------------------------------------
# Track what we mounted so the EXIT trap only undoes our own mounts.
_MOUNTED=()
mount_chroot() {
  local p
  for p in dev dev/pts proc sys run; do
    mkdir -p "$ROOTFS/$p"
    if ! mountpoint -q "$ROOTFS/$p"; then
      case "$p" in
        dev)     mount --bind /dev "$ROOTFS/dev" ;;
        dev/pts) mount -t devpts -o gid=5,mode=620,ptmxmode=666 devpts "$ROOTFS/dev/pts" ;;
        proc)    mount -t proc proc "$ROOTFS/proc" ;;
        sys)     mount -t sysfs sysfs "$ROOTFS/sys" ;;
        run)     mount -t tmpfs -o mode=755 tmpfs "$ROOTFS/run" ;;
      esac
      _MOUNTED+=("$ROOTFS/$p")
    fi
  done
  # Keep services from starting inside the chroot.
  printf '#!/bin/sh\nexit 101\n' > "$ROOTFS/usr/sbin/policy-rc.d"
  chmod 755 "$ROOTFS/usr/sbin/policy-rc.d"
  # Name resolution for apt inside the chroot (original restored on unmount).
  if [ -e "$ROOTFS/etc/resolv.conf" ] || [ -L "$ROOTFS/etc/resolv.conf" ]; then
    mv -f "$ROOTFS/etc/resolv.conf" "$ROOTFS/etc/resolv.conf.ammonite-save"
  fi
  cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
}

umount_chroot() {
  local i
  rm -f "$ROOTFS/usr/sbin/policy-rc.d"
  if [ -e "$ROOTFS/etc/resolv.conf.ammonite-save" ] || [ -L "$ROOTFS/etc/resolv.conf.ammonite-save" ]; then
    rm -f "$ROOTFS/etc/resolv.conf"
    mv -f "$ROOTFS/etc/resolv.conf.ammonite-save" "$ROOTFS/etc/resolv.conf"
  fi
  for (( i=${#_MOUNTED[@]}-1; i>=0; i-- )); do
    umount "${_MOUNTED[$i]}" 2>/dev/null || umount -l "${_MOUNTED[$i]}" 2>/dev/null || true
  done
  _MOUNTED=()
  # Belt and braces: anything still mounted below ROOTFS (deepest first).
  awk -v r="$ROOTFS/" 'index($2, r) == 1 {print $2}' /proc/mounts | sort -r | while read -r m; do
    umount -l "$m" 2>/dev/null || true
  done
}

in_chroot() {
  chroot "$ROOTFS" /usr/bin/env -i HOME=/root TERM=xterm PATH=/usr/sbin:/usr/bin:/sbin:/bin \
    LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive "$@"
}

# ---- ISO assembly ---------------------------------------------------------
latest_kernel() { ls -1 "$ROOTFS"/boot/vmlinuz-* 2>/dev/null | sed 's|.*/vmlinuz-||' | sort -V | tail -1; }

# Copy kernel + initrd into casper/ only when they differ.
sync_kernel() {
  local kver changed=0; kver="$(latest_kernel)"; [ -n "$kver" ] || die "no kernel in rootfs/boot"
  mkdir -p "$STAGING/casper"
  if ! cmp -s "$ROOTFS/boot/vmlinuz-$kver" "$STAGING/casper/vmlinuz"; then
    cp "$ROOTFS/boot/vmlinuz-$kver" "$STAGING/casper/vmlinuz"; changed=1
  fi
  if ! cmp -s "$ROOTFS/boot/initrd.img-$kver" "$STAGING/casper/initrd"; then
    cp "$ROOTFS/boot/initrd.img-$kver" "$STAGING/casper/initrd"; changed=1
  fi
  log "kernel $kver (casper/vmlinuz+initrd $([ $changed = 1 ] && echo updated || echo unchanged))"
}

squash_opts() {
  local kver; kver="$(latest_kernel)"
  if grep -q '^CONFIG_SQUASHFS_ZSTD=y' "$ROOTFS/boot/config-$kver" 2>/dev/null; then
    echo "-comp zstd -Xcompression-level ${ZSTD_LEVEL:-15}"
  else
    echo "-comp xz"
  fi
}

write_grub_cfg() {
  mkdir -p "$STAGING/boot/grub"
  cat > "$STAGING/boot/grub/grub.cfg" <<'EOF'
# Ammonite Live - GRUB menu (BIOS and UEFI)
set default=0
set timeout=0
set timeout_style=hidden
serial --unit=0 --speed=115200
terminal_input console serial
terminal_output console serial

menuentry "Ammonite Live (Ubuntu 26.04)" {
    linux /casper/vmlinuz boot=casper quiet splash ---
    initrd /casper/initrd
}
menuentry "Ammonite Live (Persistent)" {
    linux /casper/vmlinuz boot=casper persistent quiet splash ---
    initrd /casper/initrd
}
menuentry "Ammonite Live (Serial console, text boot log)" {
    linux /casper/vmlinuz boot=casper console=tty0 console=ttyS0,115200n8 ---
    initrd /casper/initrd
}
menuentry "Ammonite Live (Safe graphics)" {
    linux /casper/vmlinuz boot=casper nomodeset ---
    initrd /casper/initrd
}
if [ "$grub_platform" = "efi" ]; then
menuentry "UEFI Firmware Settings" { fwsetup }
fi
EOF
}

build_iso() {
  local t0=$SECONDS
  mkdir -p "$STAGING/casper" "$STAGING/.disk" "$IMAGES"
  sync_kernel

  log "manifest + size"
  in_chroot dpkg-query -W --showformat='${Package} ${Version}\n' > "$STAGING/casper/filesystem.manifest"
  du -sx --block-size=1 "$ROOTFS" | cut -f1 > "$STAGING/casper/filesystem.size"

  log "mksquashfs ($(squash_opts))"
  rm -f "$STAGING/casper/filesystem.squashfs"
  # shellcheck disable=SC2046
  mksquashfs "$ROOTFS" "$STAGING/casper/filesystem.squashfs" -noappend -no-progress $(squash_opts) \
    -wildcards -e 'proc/*' 'sys/*' 'dev/*' 'run/*' 'tmp/*' 'var/tmp/*' \
    'etc/resolv.conf.ammonite-save' >/dev/null

  printf 'Ammonite Live 26.04 "Resolute Raccoon" - amd64 (%s)\n' "$(date +%Y%m%d)" > "$STAGING/.disk/info"
  : > "$STAGING/.disk/base_installable"
  echo "full_cd/single" > "$STAGING/.disk/cd_type"
  write_grub_cfg

  # 2026-12-12: no md5sum.txt (casper-md5check masked); integrity is dm-verity
  # (SHA-256) on casper/filesystem.squashfs - see scripts/verity-respin.sh.
  rm -f "$STAGING/md5sum.txt"

  log "hybrid BIOS+UEFI ISO (grub-mkrescue + xorriso)"
  rm -f "$IMAGES/$ISO_NAME.tmp"
  grub-mkrescue -o "$IMAGES/$ISO_NAME.tmp" --product-name="Ammonite Live" --product-version=26.04 \
    "$STAGING" -- -volid "$ISO_VOLID" >"$WORKDIR/logs/grub-mkrescue.log" 2>&1 \
    || { tail -20 "$WORKDIR/logs/grub-mkrescue.log" >&2; die "grub-mkrescue failed"; }
  mv -f "$IMAGES/$ISO_NAME.tmp" "$IMAGES/$ISO_NAME"
  ( cd "$IMAGES" && sha256sum "$ISO_NAME" > "$ISO_NAME.sha256" )
  log "ISO ready: $IMAGES/$ISO_NAME ($(du -h "$IMAGES/$ISO_NAME" | cut -f1), $((SECONDS-t0))s)"
  cat "$IMAGES/$ISO_NAME.sha256"
}
