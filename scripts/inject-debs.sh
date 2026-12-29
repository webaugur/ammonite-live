#!/bin/bash
# inject-debs.sh - fast respin of the Ammonite live disk image
#
# Usage: sudo ./inject-debs.sh [--apt-upgrade] [file1.deb file2.deb ...]
#   file.deb ...    installed into rootfs/ with dpkg -i (missing deps then
#                   resolved by apt-get -f install --no-install-recommends)
#   --apt-upgrade   apt-get update && apt-get upgrade (Ubuntu + Ammonite repo)
#   (no args)       just rebuild squashfs + disk image from the current rootfs/
# Env: WORKDIR (default: parent of this script), ZSTD_LEVEL (default 15)
#
# Reuses rootfs/ and iso-staging/ from build-base.sh; never re-debootstraps.
set -euo pipefail

WORKDIR="${WORKDIR:-$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)}"
# shellcheck source=lib-live.sh
. "$(dirname "$(readlink -f "$0")")/lib-live.sh"
export PATH="$PATH:/usr/sbin:/sbin"

[ "$(id -u)" = 0 ] || die "run as root (sudo)"
[ -x "$ROOTFS/usr/bin/dpkg" ] || die "no rootfs at $ROOTFS - run build-base.sh first"

UPGRADE=0; DEBS=()
for a in "$@"; do
  case "$a" in
    --apt-upgrade) UPGRADE=1 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *.deb) [ -f "$a" ] || die "not found: $a"; DEBS+=("$(readlink -f "$a")") ;;
    *) die "unknown argument: $a" ;;
  esac
done

T0=$SECONDS
trap umount_chroot EXIT
mount_chroot

if [ ${#DEBS[@]} -gt 0 ] || [ "$UPGRADE" = 1 ]; then
  in_chroot apt-get update </dev/null
  enable_multiverse
fi

if [ ${#DEBS[@]} -gt 0 ]; then
  log "injecting ${#DEBS[@]} .deb(s)"
  rm -rf "$ROOTFS/tmp/inject"; mkdir -p "$ROOTFS/tmp/inject"
  cp "${DEBS[@]}" "$ROOTFS/tmp/inject/"
  if ! in_chroot sh -c 'dpkg -i /tmp/inject/*.deb'; then
    log "resolving dependencies"
    in_chroot apt-get update
    in_chroot apt-get -f install -y --no-install-recommends
  fi
  rm -rf "$ROOTFS/tmp/inject"
fi

if [ "$UPGRADE" = 1 ]; then
  log "apt-get update && upgrade"
  in_chroot apt-get update
  in_chroot apt-get upgrade -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
fi

# Refresh dconf db (an Ammonite package may ship new defaults) and clean up.
in_chroot dconf update 2>/dev/null || true
in_chroot apt-get clean
rm -rf "$ROOTFS"/var/lib/apt/lists/*_Packages "$ROOTFS"/var/lib/apt/lists/*_Translation-* "$ROOTFS"/var/cache/apt/*.bin
: > "$ROOTFS/etc/machine-id"

build_iso            # updates casper/vmlinuz+initrd only if they changed
umount_chroot
log "respin finished in $((SECONDS-T0))s"
