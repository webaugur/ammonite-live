#!/bin/bash
# apply-polish-and-repack.sh - apply the 2026-12-13 boot/desktop/shutdown polish fixes onto the
# existing work/rootfs + work/iso-staging (no apt, no full respin), rebuild the initrd and
# filesystem.squashfs, then run finish-repack.sh (dm-verity, initrd roothash, xorriso ISO).
#   sudo bash scripts/apply-polish-and-repack.sh              # apply + repack
#   sudo bash scripts/apply-polish-and-repack.sh --overlay-only  # apply only (used by respin-latest.sh)
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE")
W="${WORKDIR:-$LIVE/work}"
R="$W/rootfs"
S="$W/iso-staging"
ZL="${ZSTD_LEVEL:-15}"
MODE=${1:-}
log() { printf '\n==> [%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0" >&2; exit 1; }
[ -d "$R/etc/dconf/db/local.d" ] || { echo "missing $R/etc/dconf/db/local.d" >&2; exit 1; }

log "1a kernel cmdline: quiet loglevel=3 vt.global_cursor_default=0 plymouth.enable=0"
for arg in loglevel=3 vt.global_cursor_default=0 plymouth.enable=0; do
  sed -i -E "/^ *linux \/casper\/vmlinuz/{/ ${arg}( |$)/!s/ ---$/ ${arg} ---/}" "$S/boot/grub/grub.cfg"
done
grep -n 'linux /casper' "$S/boot/grub/grub.cfg"

log "1b drop plymouth's initramfs scripts (plymouthd is not installed in the initrd)"
rm -f "$R/usr/share/initramfs-tools/scripts/init-top/plymouth" \
      "$R/usr/share/initramfs-tools/scripts/init-premount/plymouth" \
      "$R/usr/share/initramfs-tools/scripts/init-bottom/plymouth" \
      "$R/usr/share/initramfs-tools/scripts/panic/plymouth"

log "1c autologin: keep tty1 contents (splash frame) instead of resetting/disallocating it"
sed -i -E 's/^TTYReset=.*/TTYReset=no/; s/^TTYVHangup=.*/TTYVHangup=no/; s/^TTYVTDisallocate=.*/TTYVTDisallocate=no/' \
  "$R/etc/systemd/system/ammonite-autologin.service"
grep -E '^TTY' "$R/etc/systemd/system/ammonite-autologin.service"

log "1d splash unit: wait up to 1 s for the initrd splash to answer ctl ping before starting another"
cat > "$R/usr/lib/systemd/system/ammonite-splash-already-running" <<'EOF'
#!/bin/sh
# ExecCondition for ammonite-splash.service: exit 1 (= skip) if a splash already answers.
i=0
while [ "$i" -lt 5 ]; do
  /usr/bin/ammonite-splash ctl ping >/dev/null 2>&1 && exit 1
  i=$((i + 1)); sleep 0.2
done
exit 0
EOF
chmod 755 "$R/usr/lib/systemd/system/ammonite-splash-already-running"
sed -i -E 's#^ExecCondition=.*#ExecCondition=/usr/lib/systemd/system/ammonite-splash-already-running#' \
  "$R/usr/lib/systemd/system/ammonite-splash.service"
grep '^ExecCondition' "$R/usr/lib/systemd/system/ammonite-splash.service"

log "4 shutdown: collapse the Wild Potato desktop frame when the scanout is already black"
sed -i -E 's#^ExecStart=-/usr/bin/ammonite-splash --shutdown.*#ExecStart=-/usr/bin/ammonite-splash --shutdown --frame /usr/share/ammonite-splash/shutdown/shutdown-desktop.png#' \
  "$R/usr/lib/systemd/system/ammonite-splash-shutdown.service"
grep '^ExecStart' "$R/usr/lib/systemd/system/ammonite-splash-shutdown.service"

# 2a dconf (02-ammonite-polish) now shipped by ammonite-desktop >= 0.4.13-1 (webaugur/ammonite#43).

log "2b dummy org.gnome.DisplayManager on the system bus (silences 'Screen Lock disabled')"
cat > "$R/usr/local/lib/ammonite-dm-presence" <<'EOF'
#!/usr/bin/python3
# Owns org.gnome.DisplayManager and answers Properties.Get(Version) so GNOME Shell's
# LoginManager.canLock() is true and it creates its ScreenShield (lock screen stays disabled
# via org.gnome.desktop.lockdown disable-lock-screen=true). No display manager is started.
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

XML = """<node><interface name='org.freedesktop.DBus.Properties'>
<method name='Get'><arg type='s' direction='in'/><arg type='s' direction='in'/><arg type='v' direction='out'/></method>
<method name='GetAll'><arg type='s' direction='in'/><arg type='a{sv}' direction='out'/></method>
</interface></node>"""
INFO = Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0]

def on_call(conn, sender, path, iface, method, params, invocation):
    if method == "Get":
        invocation.return_value(GLib.Variant("(v)", (GLib.Variant("s", "46.0"),)))
    elif method == "GetAll":
        invocation.return_value(GLib.Variant("(a{sv})", ({"Version": GLib.Variant("s", "46.0")},)))
    else:
        invocation.return_dbus_error("org.freedesktop.DBus.Error.NotSupported", method)

def on_acquired(conn, name):
    conn.register_object("/org/gnome/DisplayManager/Manager", INFO, on_call, None, None)

# Keep the owner id referenced: dropping it releases the name again.
OWNER_ID = Gio.bus_own_name(Gio.BusType.SYSTEM, "org.gnome.DisplayManager", Gio.BusNameOwnerFlags.NONE,
                            on_acquired, None, None)
GLib.MainLoop().run()
EOF
chmod 755 "$R/usr/local/lib/ammonite-dm-presence"
# dbus-daemon's default system policy is <deny own="*"/> (checked: even uid 0 is refused with
# "not allowed to own the service ... due to security policies"), so without this the name is never
# acquired, the Type=dbus unit sits in "activating" for the 90 s start timeout, and
# ammonite-autologin.service (After=ammonite-dm-presence.service) cannot start: frozen splash, no login.
mkdir -p "$R/etc/dbus-1/system.d"
cat > "$R/etc/dbus-1/system.d/ammonite-dm-presence.conf" <<'EOF'
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <policy user="root">
    <allow own="org.gnome.DisplayManager"/>
  </policy>
</busconfig>
EOF
cat > "$R/etc/systemd/system/ammonite-dm-presence.service" <<'EOF'
[Unit]
Description=Ammonite: org.gnome.DisplayManager presence on D-Bus (no GDM; silences GNOME Shell's "Screen Lock disabled" banner)
DefaultDependencies=no
After=dbus.socket dbus.service
Before=ammonite-autologin.service shutdown.target
Requires=dbus.socket

[Service]
Type=dbus
BusName=org.gnome.DisplayManager
ExecStart=/usr/local/lib/ammonite-dm-presence
Restart=on-failure
# Never hold up autologin or shutdown for the default 90 s if the name cannot be acquired/stopped.
TimeoutStartSec=5s
TimeoutStopSec=2s

[Install]
WantedBy=graphical.target
EOF
mkdir -p "$R/etc/systemd/system/graphical.target.wants"
ln -sf ../ammonite-dm-presence.service "$R/etc/systemd/system/graphical.target.wants/ammonite-dm-presence.service"
sed -i -E '/^After=.*ammonite-dm-presence/!s/^After=(.*)$/After=\1 ammonite-dm-presence.service/' "$R/etc/systemd/system/ammonite-autologin.service"
grep '^After' "$R/etc/systemd/system/ammonite-autologin.service"

log "1e splash plays once: drop the initramfs copy (initramfs-tools has no systemd to carry it across switch_root); ammonite-splash.service is the only player"
rm -f "$R/usr/share/initramfs-tools/scripts/init-top/ammonite-splash"

log "3 installer launcher: press-kit icon, custom-icon metadata, .desktop activation"
# Ammonite's desktop is Nautilus 50: it never parses .desktop Name=/Icon= and has no metadata::trusted
# logic (no such string in ammonite-shell or libgio), so the gear icon came from the mime type.
# It does honour metadata::custom-icon, and it opens executable text files (incl. .desktop) with the
# default application for the mime type, so give application/x-desktop a launcher (gio launch).
# Installer icon + .desktop launchers now shipped by ammonite-installer (webaugur/ammonite#46).
cat > "$R/usr/share/applications/ammonite-launch-desktop.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Launch desktop entry
Exec=gio launch %f
MimeType=application/x-desktop;
NoDisplay=true
Terminal=false
EOF
mkdir -p "$R/etc/xdg"
touch "$R/etc/xdg/mimeapps.list"
grep -q '^\[Default Applications\]' "$R/etc/xdg/mimeapps.list" || printf '[Default Applications]\n' >> "$R/etc/xdg/mimeapps.list"
sed -i '/^application\/x-desktop=/d' "$R/etc/xdg/mimeapps.list"
sed -i '/^\[Default Applications\]/a application/x-desktop=ammonite-launch-desktop.desktop' "$R/etc/xdg/mimeapps.list"
cat > "$R/usr/local/lib/ammonite-trust-desktop-icons" <<'EOF'
#!/bin/sh
# Give each ~/Desktop launcher whose Icon= is an absolute path a metadata::custom-icon (what Ammonite's
# desktop shows). gvfsd-metadata may not be up yet at login, so retry until gio info confirms it.
i=0
while [ "$i" -lt 30 ]; do
  pending=0
  for f in "$HOME"/Desktop/*.desktop; do
    [ -f "$f" ] || continue
    chmod +x "$f" 2>/dev/null || true
    icon=$(sed -n 's/^Icon=//p' "$f" | head -n 1)
    case "$icon" in /*) uri="file://$icon" ;; *) continue ;; esac
    cur=$(gio info -a metadata::custom-icon "$f" 2>/dev/null | sed -n 's/^ *metadata::custom-icon: //p')
    [ "$cur" = "$uri" ] && continue
    if gio set -t string "$f" metadata::custom-icon "$uri" 2>/dev/null; then touch "$f"; fi
    pending=1
  done
  [ "$pending" = 0 ] && exit 0
  i=$((i + 1)); sleep 1
done
exit 0
EOF
chmod 755 "$R/usr/local/lib/ammonite-trust-desktop-icons"
cat > "$R/etc/xdg/autostart/ammonite-trust-desktop-icons.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Set Ammonite desktop launcher icons
Exec=/usr/local/lib/ammonite-trust-desktop-icons
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF

log "2c no 'Screen Lock disabled' banner: pre-seed GNOME Shell's once-only lock-warning-shown marker"
# main.js _handleLockScreenWarning(): when screenShield is null it touch_async()s
# ~/.local/share/gnome-shell/lock-warning-shown and only notifies if the touch creates the file.
install -d -m 755 "$R/etc/skel/.local/share/gnome-shell"
: > "$R/etc/skel/.local/share/gnome-shell/lock-warning-shown"

log "4 shutdown/boot console text: /var/crash is missing from the slimmed rootfs (casper touches /root/var/crash/crash.init)"
install -d -m 1777 "$R/var/crash"
if ! grep -q 'mkdir -p /root/var/crash' "$R/usr/share/initramfs-tools/scripts/casper"; then
  sed -i '/^ *touch \/root\/var\/crash\/crash\.init/i\    mkdir -p /root/var/crash 2>/dev/null || true' "$R/usr/share/initramfs-tools/scripts/casper"
fi
grep -n -B1 'crash.init' "$R/usr/share/initramfs-tools/scripts/casper"

log "compile dconf + rebuild initrd (chroot)"
mounted=""
for m in dev proc sys; do
  if ! mountpoint -q "$R/$m"; then mount --bind "/$m" "$R/$m"; mounted="$mounted $m"; fi
done
cleanup() {
  for m in $mounted; do umount "$R/$m" 2>/dev/null || true; done
}
trap cleanup EXIT
chroot "$R" dconf update
chroot "$R" update-desktop-database /usr/share/applications 2>/dev/null || true
# shellcheck disable=SC2012
K=$(ls "$R/lib/modules" | sort -V | tail -1)
chroot "$R" update-initramfs -u -k "$K"
strings "$R/etc/dconf/db/local" | grep -q start-in-overview && echo "dconf: start-in-overview compiled" || echo "WARNING: dconf db lacks start-in-overview"
LIST=$(chroot "$R" lsinitramfs "/boot/initrd.img-$K" 2>/dev/null || true)
if printf '%s\n' "$LIST" | grep -q 'plymouth$'; then echo "WARNING: plymouth scripts still in initrd"; else echo "initrd: no plymouth scripts"; fi
if printf '%s\n' "$LIST" | grep -q 'init-top/ammonite-splash'; then echo "WARNING: initrd still starts ammonite-splash"; else echo "initrd: no splash (plays once from systemd)"; fi
cleanup; trap - EXIT; mounted=""

if [ "$MODE" = "--overlay-only" ]; then log "overlay applied (no repack)"; exit 0; fi

log "rebuild filesystem.squashfs (zstd-$ZL)"
rm -f "$S/casper/filesystem.squashfs" "$S/casper/filesystem.verity"
mksquashfs "$R" "$S/casper/filesystem.squashfs" -noappend -no-progress -comp zstd -Xcompression-level "$ZL" \
  -wildcards -e 'proc/*' 'sys/*' 'dev/*' 'run/*' 'tmp/*' 'var/tmp/*' 'etc/resolv.conf.ammsave' \
  'usr/share/initramfs-tools/scripts/casper.ammonite-orig' >/dev/null

exec bash "$HERE/finish-repack.sh"
