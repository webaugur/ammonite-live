#!/bin/bash
# build-stubs.sh - build the Ammonite Live "slim" replacement packages.
#
# Usage: ./build-stubs.sh [OUTDIR]      (default OUTDIR: WORKDIR/debs-slim)
# Needs: gcc, dpkg-deb (no root needed). Output .debs can be rebuilt any time.
#
# Each package Provides the exact version of the package it replaces (so
# versioned Depends such as "libsmbclient0 (>= 2:4.0.3)" stay satisfied) and
# Conflicts/Replaces it, so "apt-get install ./pkg.deb" removes the real one.
#
#   ammonite-stub-insights  -> libinsights0   no-op libinsights.so.0 (consent=false)
#   ammonite-stub-smbclient -> libsmbclient0  failing libsmbclient.so.0 (no SMB)
#   ammonite-stub-sane      -> libsane1       diverts away /usr/libexec/colord-sane
#   ammonite-stub-gst-good  -> gstreamer1.0-plugins-good   (empty)
#   ammonite-stub-cpp       -> cpp            (empty; xrdb then needs -nocpp)
set -euo pipefail
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
WORKDIR="${WORKDIR:-$(cd "$HERE/../.." && pwd)}"
OUT="${1:-$WORKDIR/debs-slim}"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
VER=1.0-1
MAINT="David Norris <david@webaugur.com>"
LIBDIR=usr/lib/x86_64-linux-gnu
CFLAGS="-O2 -fPIC -shared -Wall -Wextra -Werror -fvisibility=hidden -Wl,-z,relro,-z,now -Wl,--as-needed"

# Versions of the replaced Ubuntu 26.04 packages (live rootfs dpkg status, 2026-12-12).
V_INSIGHTS="${V_INSIGHTS:-0.9.3ubuntu0.1}"
V_SMBCLIENT="${V_SMBCLIENT:-2:4.23.6+dfsg-1ubuntu2.4}"
V_SANE="${V_SANE:-1.4.0-1ubuntu1}"
V_GSTGOOD="${V_GSTGOOD:-1.28.2-2ubuntu0.7}"
V_CPP="${V_CPP:-4:15.2.0-5ubuntu1}"

# mkpkg NAME REPLACES REPLACED-VERSION "short description" "long description" [Depends]
mkpkg() {
  local name=$1 repl=$2 pver=$3 short=$4 long=$5 dep=${6:-} d="$TMP/$1"
  mkdir -p "$d/DEBIAN" "$d/usr/share/doc/$name"
  printf 'Ammonite Live slim stub for %s.\nSource: scripts/slim/ in the ammonite-live tree.\n' "$repl" \
    > "$d/usr/share/doc/$name/README.Ammonite"
  {
    echo "Package: $name"
    echo "Version: $VER"
    echo "Architecture: amd64"
    echo "Maintainer: $MAINT"
    echo "Section: misc"
    echo "Priority: optional"
    echo "Installed-Size: $(du -sk --apparent-size "$d" | cut -f1)"
    if [ -n "$dep" ]; then echo "Depends: $dep"; fi
    echo "Provides: $repl (= $pver)"
    echo "Conflicts: $repl"
    echo "Replaces: $repl"
    echo "Description: $short"
    printf '%s\n' "$long" | sed 's/^/ /'
  } > "$d/DEBIAN/control"
  find "$d" -type d -exec chmod 755 {} +
  dpkg-deb --root-owner-group -Zxz --build "$d" "$OUT/${name}_${VER}_amd64.deb" >/dev/null
  echo "built $OUT/${name}_${VER}_amd64.deb"
}

# 1. libinsights.so.0 (gnome-control-center links it directly)
mkdir -p "$TMP/ammonite-stub-insights/$LIBDIR"
gcc $CFLAGS -Wl,-soname,libinsights.so.0 \
  -o "$TMP/ammonite-stub-insights/$LIBDIR/libinsights.so.0" "$HERE/src/libinsights-stub.c"
mkpkg ammonite-stub-insights libinsights0 "$V_INSIGHTS" \
  "no-op Ubuntu Insights library (telemetry disabled)" \
  "Replaces libinsights0 for gnome-control-center: consent is always off,
nothing is collected, written or uploaded." "libc6"

# 2. libsmbclient.so.0 (gnome-control-center, gvfsd-smb, gvfsd-smb-browse link it)
mkdir -p "$TMP/ammonite-stub-smbclient/$LIBDIR"
gcc $CFLAGS -Wl,-soname,libsmbclient.so.0 -Wl,--version-script="$HERE/src/libsmbclient.map" \
  -o "$TMP/ammonite-stub-smbclient/$LIBDIR/libsmbclient.so.0" "$HERE/src/libsmbclient-stub.c"
mkpkg ammonite-stub-smbclient libsmbclient0 "$V_SMBCLIENT" \
  "failing libsmbclient (drops samba-libs and libldb2)" \
  "Every SMB call fails with ENOSYS: Settings > Printers cannot browse SMB
printers and Files cannot open smb:// shares." "libc6"

# 3. libsane1: colord Depends on it, but only /usr/libexec/colord-sane links it.
d="$TMP/ammonite-stub-sane"; mkdir -p "$d/DEBIAN"
cat > "$d/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  dpkg-divert --package ammonite-stub-sane --rename \
    --divert /usr/libexec/colord-sane.ammonite-disabled --add /usr/libexec/colord-sane >/dev/null
  rm -f /usr/libexec/colord-sane.ammonite-disabled
fi
EOF
cat > "$d/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ] || [ "$1" = purge ]; then
  dpkg-divert --package ammonite-stub-sane --rename --remove /usr/libexec/colord-sane >/dev/null || true
fi
EOF
chmod 755 "$d/DEBIAN/postinst" "$d/DEBIAN/postrm"
mkpkg ammonite-stub-sane libsane1 "$V_SANE" \
  "empty libsane1 stand-in (no scanner support)" \
  "Satisfies colord's Depends on libsane1 and diverts away colord-sane (the
only file that links libsane.so.1), dropping SANE, Net-SNMP, Perl and Poppler."

# 4. gstreamer1.0-plugins-good (Depends of gnome-control-center, xdg-desktop-portal)
mkpkg ammonite-stub-gst-good gstreamer1.0-plugins-good "$V_GSTGOOD" \
  "empty gstreamer1.0-plugins-good stand-in" \
  "Satisfies the Depends of gnome-control-center and xdg-desktop-portal
(neither links any plugin). GStreamer pipelines that need -good elements
(vp8enc/webmmux, matroska, mp4, flac, jpeg, png, v4l2src, pulsesink, rtp)
are unavailable."

# 5. cpp (x11-xserver-utils Depends on it for xrdb)
mkpkg ammonite-stub-cpp cpp "$V_CPP" \
  "empty cpp stand-in (drops cpp-15, libisl23, libmpc3)" \
  "x11-xserver-utils (needed by gnome-settings-daemon) Depends on cpp only so
xrdb can preprocess ~/.Xresources; use xrdb -nocpp."
