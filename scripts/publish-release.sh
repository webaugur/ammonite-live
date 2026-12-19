#!/bin/bash
# publish-release.sh - upload the respun Ammonite Live ISO (+ .sha256) to a GitHub Release on
# webaugur/ammonite. The asset name stays ammonite-live-26.04-amd64.iso so this URL always works:
#   https://github.com/webaugur/ammonite/releases/latest/download/ammonite-live-26.04-amd64.iso
# Usage: bash publish-release.sh [ISO] [TAG]   (no sudo; uses the gh login)
#   ISO default ../release/ammonite-live-26.04-amd64.iso, TAG default live-26.04-<ISO mtime YYYYMMDD>
# 2026-12-13 Grok Bot: first version.
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE")
ISO=$(readlink -f "${1:-$LIVE/release/ammonite-live-26.04-amd64.iso}")
TAG="${2:-live-26.04-$(date -r "$ISO" +%Y%m%d)}"
REPO=webaugur/ammonite
[ -f "$ISO" ] && [ -f "$ISO.sha256" ] || { echo "missing $ISO or $ISO.sha256" >&2; exit 1; }
SIZE=$(stat -c %s "$ISO")
[ "$SIZE" -lt 2147483648 ] || { echo "ISO is $SIZE bytes, over GitHub's 2 GiB asset limit" >&2; exit 1; }
( cd "$(dirname "$ISO")" && sha256sum -c "$(basename "$ISO").sha256" )
SHA=$(cut -d' ' -f1 "$ISO.sha256")
MANIFEST=$(xorriso -osirrox on -indev "$ISO" -extract /casper/filesystem.manifest /dev/stdout 2>/dev/null | grep '^ammonite-' || true)
NOTES=$(mktemp); trap 'rm -f "$NOTES"' EXIT
cat > "$NOTES" <<EOF
Ammonite Live 26.04 (Ubuntu 26.04 "Resolute Raccoon", amd64) - hybrid BIOS + UEFI live ISO.

Write it to a USB stick (e.g. GNOME Disks "Restore Disk Image", or
dd if=ammonite-live-26.04-amd64.iso of=/dev/sdX bs=4M status=progress oflag=sync) or add it to Ventoy.

- ammonite-splash boot splash (from the initramfs, with chime) and CRT power-off animation at shutdown
- squashfs verified at boot with dm-verity (SHA-256)
- size: $SIZE bytes; SHA-256: $SHA

Ammonite packages:
$MANIFEST
EOF
gh release create "$TAG" "$ISO" "$ISO.sha256" -R "$REPO" --title "Ammonite Live 26.04 ($TAG)" -F "$NOTES" --latest
echo "https://github.com/$REPO/releases/download/$TAG/$(basename "$ISO")"
echo "https://github.com/$REPO/releases/latest/download/$(basename "$ISO")"
