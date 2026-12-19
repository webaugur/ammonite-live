#!/bin/bash
# slim-rootfs.sh - apply the "slim" stage (lib-slim.sh) to an existing rootfs/,
# then respin with verity-respin.sh (or inject-debs.sh for the non-verity ISO).
#
# Usage: sudo [WORKDIR=/path] [SLIM_DEBS_DIR=/path] ./slim-rootfs.sh
#   SLIM_DEBS_DIR (default WORKDIR/debs-slim) must hold ammonite-wallpapers_*.deb
#   and the ammonite-stub-*.deb from scripts/slim/build-stubs.sh.
# 2026-12-12 Indiana: first version.
set -euo pipefail
WORKDIR="${WORKDIR:-$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)}"
# shellcheck source=lib-live.sh
. "$(dirname "$(readlink -f "$0")")/lib-live.sh"
# shellcheck source=lib-slim.sh
. "$(dirname "$(readlink -f "$0")")/lib-slim.sh"
export PATH="$PATH:/usr/sbin:/sbin"
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
[ -x "$ROOTFS/usr/bin/dpkg" ] || die "no rootfs at $ROOTFS"
trap umount_chroot EXIT
mount_chroot
before=$(in_chroot dpkg-query -W -f='${Installed-Size}\n' | awk '{s+=$1} END {print s}')
nb=$(in_chroot dpkg-query -W -f='${db:Status-Status}\n' | grep -cx installed)
slim_rootfs
in_chroot apt-get clean
after=$(in_chroot dpkg-query -W -f='${Installed-Size}\n' | awk '{s+=$1} END {print s}')
na=$(in_chroot dpkg-query -W -f='${db:Status-Status}\n' | grep -cx installed)
umount_chroot
log "slim done: $nb -> $na packages, $((before/1024)) -> $((after/1024)) MiB installed (dpkg Installed-Size)"
