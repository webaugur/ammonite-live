#!/bin/bash
# respin-latest.sh - respin the Ammonite Live image from the current (slim, dm-verity) image with the
# latest local Ammonite .debs, ammonite-splash on boot (initramfs) AND shutdown (CRT power-off),
# Plymouth masked. The rootfs/ + iso-staging/ build tree no longer exists, so this extracts the ISO
# into WORKDIR first, installs the .debs in a chroot, then hands over to verity-respin.sh
# (initrd rebuild, mksquashfs, dm-verity, UEFI-only systemd-boot repack).
#
# Usage: sudo bash respin-latest.sh [--in IN.iso|IN.img] [--out OUT.img] [file.deb ...]
#   default IN:  ../ammonite-live-26.04-amd64.img if it exists, else ../ammonite-live-26.04-amd64.iso (left untouched)
#   default OUT: ../release/ammonite-live-26.04-amd64.img (+ .img.sha256, chowned to the sudo user)
#   default .debs: ammonite-splash 0.1.9-1, ammonite-shell 0.4.11-1, ammonite-desktop 0.4.11-1,
#                  ammonite-help 0.1.2-1 (from ~/Documents/Grok_Automation/*/packaging/out)
# Env: WORKDIR (default ../work), ZSTD_LEVEL (default 15). Needs network (apt deps in the chroot).
# 2026-12-13 Grok Bot: first version.
# 2026-12-29 (ammonite-live#3): output is a raw GPT disk image (.img); ISO/CD boot dropped.
# 2026-12-13 Grok Bot: also ammonite-chrome 0.1.2-1 + Chrome policies (chrome-polish, no-AI), Project Indiana
#   features (Time Slider + ammonite-snapshot, beadm boot environments, dtrace-kit + bpftrace/bpfcc-tools), Wild Potato
#   dark wallpaper as the default background, and the tools for a manual ZFS install (no installer exists).
# 2026-12-13 Grok Bot: ammonite-install ZFS installer (+ launcher, live desktop icon, offline dracut/zfs-dracut
#   .debs), dynamic zram checked/enabled for live + installed, all of Imogene's Cherokee Seven Clans themes.
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")"); LIVE=$(dirname "$HERE"); GA=$(dirname "$LIVE")
IN=""
OUT="$LIVE/release/ammonite-live-26.04-amd64.img"
export WORKDIR="${WORKDIR:-$LIVE/work}"
DEBS=()
while [ $# -gt 0 ]; do
  case $1 in
    --in) IN=$(readlink -f "$2"); shift 2 ;;
    --out) OUT=$(readlink -f -m "$2"); shift 2 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *.deb) DEBS+=("$(readlink -f "$1")"); shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
if [ ${#DEBS[@]} = 0 ]; then
  # 2026-12-18: newest .deb per package from the signed Ammonite APT repo checkout
  # (ammonite-gh-pages/pool), instead of the hard-coded Dec 13 list. Skipped on purpose:
  #   gnome-shell-extension-top-menubar  old name, Conflicts with ammonite-top-menubar
  #   ammonite-replace-nautilus         Conflicts with the ISO's ammonite-purge-nautilus
  #   ammonite-gdm-theme                Depends on gdm3 (the Live ISO has no display manager)
  #   ammonite-shell-greeter            Depends on greetd/tuigreet
  #   ammonite-apt-cache                Optional LAN cache server; Live ISO is a client (ammonite-apt-proxy)
  #   ammonite-midi                     Optional MIDI/DMX bundle; install on demand (2026-12-29)
  #   ammonite-llm                      Optional LLM server; install on demand (2026-12-29)
  #   (2026-12-25 #41: ammonite-initramfs and ammonite-verity are now INCLUDED; Live ISO uses dracut)
  POOL="$GA/ammonite-gh-pages/pool"
  [ -d "$POOL" ] || { echo "not found: $POOL" >&2; exit 1; }
  declare -A NEWEST=()
  while IFS= read -r -d '' d; do
    p=$(dpkg-deb -f "$d" Package); v=$(dpkg-deb -f "$d" Version)
    case $p in
      gnome-shell-extension-top-menubar|ammonite-replace-nautilus|ammonite-gdm-theme|ammonite-shell-greeter|ammonite-apt-cache|ammonite-midi|ammonite-llm) continue ;;
    esac
    if [ -z "${NEWEST[$p]:-}" ] || dpkg --compare-versions "$v" gt "$(dpkg-deb -f "${NEWEST[$p]:-}" Version)"; then
      NEWEST[$p]=$d
    fi
  done < <(find "$POOL" -name '*.deb' -print0)
  [ -n "${NEWEST[ammonite-desktop]:-}" ] || { echo "no ammonite-desktop .deb in $POOL" >&2; exit 1; }
  for p in $(printf '%s\n' "${!NEWEST[@]}" | sort); do DEBS+=("${NEWEST[$p]:-}"); done
  echo "Ammonite .debs from $POOL:"
  for d in "${DEBS[@]}"; do echo "  $(basename "$d")"; done
fi
# apt packages: Time Slider snapshots, dtrace-kit tracing, manual ZFS-root install tools
APT_PKGS=(dracut zfs-dracut cryptsetup cryptsetup-bin dmsetup lvm2 mdadm btrfs-progs xfsprogs kexec-tools bpftrace bpfcc-tools bpftool strace dosfstools gdisk efibootmgr
          systemd-ukify systemd-boot-efi rsync debootstrap
          # 2026-12-18: ZFS + SSH file-access toolkit (zfs-dracut comes from the installer's offline .debs)
          zfsutils-linux zfs-zed mbuffer pv lz4 zstd openssh-server sshfs smartmontools
          # 2026-12-18 (IND-81): Wi-Fi + Bluetooth (bluez was never on the Live ISO;
          # wpasupplicant, wireless-regdb, libspa-0.2-bluetooth and Wi-Fi firmware are already there)
          bluez libspa-0.2-bluetooth wireless-regdb rfkill
          # 2026-12-27: M-Audio MidiSport firmware (also a hard dependency of ammonite-desktop)
          midisport-firmware)
# shellcheck source=lib-live.sh
. "$HERE/lib-live.sh"
export PATH="$PATH:/usr/sbin:/sbin"
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
[ -n "$IN" ] || IN=$(live_default_input "$LIVE" ammonite-live-26.04-amd64)
[ -f "$IN" ] || die "no input image: $IN"
[ "$IN" != "$OUT" ] || die "--out must differ from --in"
for d in "${DEBS[@]}"; do [ -f "$d" ] || die "not found: $d"; done
require_uefi_tools || exit 1
for t in xorriso unsquashfs mksquashfs cpio chroot; do command -v "$t" >/dev/null || die "missing $t"; done
mkdir -p "$WORKDIR" "$(dirname "$OUT")"
avail=$(df -Pk "$WORKDIR" | awk 'NR==2 {print $4}')
[ "$avail" -gt 12582912 ] || die "need 12 GiB free under $WORKDIR (have $((avail/1048576)) GiB)"
T0=$SECONDS
trap umount_chroot EXIT
umount_chroot   # stale mounts from an interrupted run
if [ -e "$ROOTFS" ] || [ -e "$STAGING" ]; then
  log "removing previous work tree"; rm -rf --one-file-system "$ROOTFS" "$STAGING"
fi

log "extract $IN"
xorriso -osirrox on -indev "$IN" -extract / "$STAGING" >/dev/null 2>&1
chmod -R u+w "$STAGING"
restore_uefi_boot_files "$IN" "$STAGING"
clean_legacy_boot "$STAGING"
unsquashfs -q -d "$ROOTFS" "$STAGING/casper/filesystem.squashfs" >/dev/null
rm -f "$STAGING/casper/filesystem.squashfs" "$STAGING/casper/filesystem.verity"
[ -x "$ROOTFS/usr/bin/dpkg" ] || die "unsquashfs produced no rootfs"

mount_chroot
# 2026-12-25 (#47): drop legacy unpackaged glue from older input ISOs if unowned so
# ammonite-zram, ammonite-tracker-schemas, and ammonite-live-config install clean packaged files.
for rel in usr/local/sbin/ammonite-zram-setup etc/systemd/system/zram-swap.service            usr/local/lib/ammonite-dm-presence etc/systemd/system/ammonite-dm-presence.service            usr/local/lib/ammonite-trust-desktop-icons etc/systemd/system/ammonite-autologin.service            etc/apt/preferences.d/no-bloat.pref etc/apt/apt.conf.d/99ammonite-norecommends            etc/NetworkManager/conf.d/10-ammonite-manage-all.conf etc/dconf/db/local.d/01-ammonite-nogdm            etc/pam.d/ammonite-autologin            etc/sudoers.d/90-ammonite-live; do
  if [ -e "$ROOTFS/$rel" ] && ! in_chroot dpkg-query -S "/$rel" >/dev/null 2>&1; then
    rm -f "$ROOTFS/$rel"
  fi
done
in_chroot apt-get update </dev/null
# Enable multiverse before installing ammonite-desktop, which depends on midisport-firmware.
PROXY_DEB=""
for d in "${DEBS[@]}"; do
  case "$(basename "$d")" in
    ammonite-apt-proxy_*) PROXY_DEB="$d" ;;
  esac
done
enable_multiverse "$PROXY_DEB"
# 2026-12-25: upgrade kernel ABI BEFORE installing ammonite .debs so dracut only builds the new ABI.
K_IMG="$(in_chroot apt-cache depends linux-image-generic | awk '/Depends: linux-image-[0-9]/{print $2; exit}')"
[ -n "$K_IMG" ] || die "could not determine latest kernel from apt-cache depends linux-image-generic"
K_NEW="${K_IMG#linux-image-}"
log "kernel: ensuring latest ABI $K_NEW (+ matching ZFS modules) and purging older kernels"
K_PKGS=("linux-image-$K_NEW" "linux-modules-$K_NEW")
in_chroot apt-cache show "linux-main-modules-zfs-$K_NEW" >/dev/null 2>&1 && K_PKGS+=("linux-main-modules-zfs-$K_NEW")
if in_chroot dpkg-query -W -f='${Package}\n' 'linux-main-modules-v4l2loopback-*' 2>/dev/null | grep -q .; then
  in_chroot apt-cache show "linux-main-modules-v4l2loopback-$K_NEW" >/dev/null 2>&1 && K_PKGS+=("linux-main-modules-v4l2loopback-$K_NEW")
fi
if in_chroot dpkg-query -W -f='${Package}\n' 'linux-modules-extra-*' 2>/dev/null | grep -q .; then
  in_chroot apt-cache show "linux-modules-extra-$K_NEW" >/dev/null 2>&1 && K_PKGS+=("linux-modules-extra-$K_NEW")
fi
in_chroot sh -c "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold ${K_PKGS[*]}" </dev/null
in_chroot apt-mark manual "${K_PKGS[@]}" >/dev/null
OLD_K_PKGS=()
while IFS= read -r kp; do
  [ -n "$kp" ] && OLD_K_PKGS+=("$kp")
done < <(in_chroot dpkg-query -W -f='${Package}\t${db:Status-Status}\n' \
  'linux-image-[0-9]*' 'linux-modules-[0-9]*' 'linux-main-modules-zfs-[0-9]*' \
  'linux-main-modules-v4l2loopback-[0-9]*' 'linux-modules-extra-[0-9]*' \
  'linux-headers-[0-9]*' 2>/dev/null \
  | awk -v keep="$K_NEW" '($2=="installed" || $2=="config-files") && index($1, keep)==0 {print $1}')
if [ ${#OLD_K_PKGS[@]} -gt 0 ]; then
  log "kernel: purging older packages: ${OLD_K_PKGS[*]}"
  in_chroot sh -c "DEBIAN_FRONTEND=noninteractive apt-get purge -y ${OLD_K_PKGS[*]}" </dev/null
  in_chroot apt-get autoremove --purge -y </dev/null
fi
[ -f "$ROOTFS/boot/vmlinuz-$K_NEW" ] || die "missing /boot/vmlinuz-$K_NEW after kernel upgrade"
log "kernel: active ABI is $(ls "$ROOTFS/lib/modules" | sort -V | tr '\n' ' ')"

log "installing ${#DEBS[@]} .deb(s)"
rm -rf "$ROOTFS/tmp/inject"; mkdir -p "$ROOTFS/tmp/inject"
cp "${DEBS[@]}" "$ROOTFS/tmp/inject/"
# 2026-12-18: --force-overwrite lets ammonite-desktop 0.4.12 take over the base ISO's unowned
# /etc/apt/sources.list.d/ammonite.list and keyring (same content) instead of failing.
in_chroot sh -c 'DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-overwrite /tmp/inject/*.deb' </dev/null
rm -rf "$ROOTFS/tmp/inject"

# 2026-12-25 (#47): APT pins (ammonite-desktop-ssh-only-files.pref, no-bloat.pref) and
# zfs-share / unused boot service masks are shipped by ammonite-desktop + ammonite-live-config.
# Still purge any excluded packages left over in an older input ISO.
FS_PURGE=()
# 2026-12-25 (#41): also purge legacy casper / initramfs-tools from older input ISOs; ensure live user exists first.
ensure_live_user "${LIVE_USER:-user}"
# 2026-12-25: sanoid is replaced by ammonite-snapshot (Rust); purge it so its Perl chain can go.
for p in samba samba-common-bin wsdd nfs-common nfs-kernel-server rpcbind networkd-dispatcher rsyslog casper initramfs-tools initramfs-tools-core zfs-initramfs sanoid; do
  in_chroot dpkg-query -W -f='${db:Status-Status}
' "$p" 2>/dev/null | grep -Eqx 'installed|config-files' && FS_PURGE+=("$p")
done
if [ ${#FS_PURGE[@]} -gt 0 ]; then
  in_chroot apt-get purge -y "${FS_PURGE[@]}" </dev/null
  in_chroot apt-get autoremove --purge -y </dev/null
fi
# 2026-12-18 (IND-81): Wi-Fi + Bluetooth. Earlier respins masked wpa_supplicant.service
# (-> /dev/null), which disabled Wi-Fi; drop that mask (and a bluetooth.service mask, if any)
# left in the input ISO. NetworkManager needs wpa_supplicant for Wi-Fi.
for u in wpa_supplicant.service bluetooth.service; do
  if [ -L "$ROOTFS/etc/systemd/system/$u" ] && [ "$(readlink "$ROOTFS/etc/systemd/system/$u")" = /dev/null ]; then
    rm -f "$ROOTFS/etc/systemd/system/$u"; log "unmasked $u"
  fi
done

# webaugur/ammonite#44: no in-place edits of ammonite-splash files any more. ammonite-splash >= 0.1.14-1
# ships the behavior itself: postinst masks the 9 Plymouth units, ammonite-splash.service uses the
# 1 s already-running ExecCondition, --shutdown finds shutdown-desktop.png on its own, and the
# initramfs-tools init-top script skips the splash on casper live media (boot=casper) so it plays once
# from the root systemd. The old conffile edits (INITRAMFS=yes, DRM_MODULES=virtio_gpu) and the
# virtio_gpu block in /etc/initramfs-tools/modules only served the initrd splash that was dropped.
log "ammonite-splash: enable units (splash behavior comes from the ammonite-splash package, #44)"
SV=$(in_chroot dpkg-query -W -f='${Version}' ammonite-splash 2>/dev/null || true)
if [ -z "$SV" ] || dpkg --compare-versions "$SV" lt 0.1.14-1; then
  die "ammonite-splash >= 0.1.14-1 is required (found: ${SV:-none}); it carries the splash/Plymouth setup (#44)"
fi
# Drop the virtio_gpu block earlier respins appended to /etc/initramfs-tools/modules, if the input ISO has it.
MODS="$ROOTFS/etc/initramfs-tools/modules"
[ ! -f "$MODS" ] || sed -i '/^# BEGIN ammonite-splash early DRM driver/,/^# END ammonite-splash early DRM driver/d' "$MODS"
in_chroot systemctl enable ammonite-splash.service ammonite-splash-deactivate.service \
  ammonite-splash-quit.service ammonite-splash-shutdown.service


# ---- Project Indiana features, Chrome policies, wallpaper, ZFS install tools -------------------
log "apt: ${APT_PKGS[*]}"
in_chroot apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "${APT_PKGS[@]}" </dev/null

# 2026-12-25: upgrade all installed packages (Ubuntu + signed Ammonite repo) to latest versions
# and move the slimmed base ISO off its pinned older kernel onto the current resolute-updates ABI
# (e.g. 7.0.0-48-generic -> 7.0.0-56-generic) without pulling in the full linux-firmware metapackage.
log "apt: upgrade all installed packages to latest versions"
in_chroot sh -c 'DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold' </dev/null

# 2026-12-18 (IND-81): make sure bluetooth.service and wpa_supplicant.service are enabled and
# org.gnome.SettingsDaemon.Rfkill.service (GNOME Settings Bluetooth panel) is not masked.
in_chroot systemctl enable bluetooth.service wpa_supplicant.service
in_chroot systemctl --global unmask org.gnome.SettingsDaemon.Rfkill.service 2>/dev/null || true
for u in bluetooth.service org.gnome.SettingsDaemon.Rfkill.service; do
  [ -L "$ROOTFS/etc/systemd/user/$u" ] && [ "$(readlink "$ROOTFS/etc/systemd/user/$u")" = /dev/null ] && die "$u is masked"
done
[ -L "$ROOTFS/etc/systemd/system/bluetooth.service" ] && [ "$(readlink "$ROOTFS/etc/systemd/system/bluetooth.service")" = /dev/null ] && die "bluetooth.service is masked"
[ -e "$ROOTFS/usr/sbin/bluetoothd" ] || die "bluez (bluetoothd) not installed"
[ -L "$ROOTFS/etc/systemd/system/wpa_supplicant.service" ] && [ "$(readlink "$ROOTFS/etc/systemd/system/wpa_supplicant.service")" = /dev/null ] && die "wpa_supplicant.service is still masked"
log "Wi-Fi/Bluetooth: wpa_supplicant $(in_chroot systemctl is-enabled wpa_supplicant.service 2>&1), bluetooth $(in_chroot systemctl is-enabled bluetooth.service 2>&1)"

# 2026-12-18 (webaugur/ammonite#42, #43, #45, #46): Chrome policies (chrome-polish >= 1.1.0),
# Time Slider (ammonite-time-slider), beadm (ammonite-beadm), dtrace-kit (ammonite-dtrace-kit),
# installer (ammonite-installer), dconf + light/dark wallpapers (ammonite-desktop >= 0.4.13-1),
# and Cherokee theme assets (ammonite-chrome) are all installed from .deb packages above.
# Only the offline dracut/zfs-dracut .deb cache for ammonite-install remains here until #41
# moves the Live ISO itself onto dracut.
log "ammonite-install: offline dracut + zfs-dracut .deb cache (until #41)"
DEBDIR="$ROOTFS/usr/share/ammonite-install/debs"
rm -rf "$DEBDIR"; mkdir -p "$DEBDIR/partial"
in_chroot apt-get install -y --download-only --reinstall --no-install-recommends -o Dir::Cache::archives=/usr/share/ammonite-install/debs dracut zfs-dracut
rm -rf "$DEBDIR/partial" "$DEBDIR/lock"
ls "$DEBDIR"/dracut_*.deb "$DEBDIR"/zfs-dracut_*.deb >/dev/null || die "dracut / zfs-dracut .debs were not downloaded into $DEBDIR"
ls -1 "$DEBDIR"
in_chroot /usr/sbin/ammonite-install --version

log "dynamic zram (from ammonite-zram >= 0.1.0-1, #47; the installer copies it to disk)"
ZV=$(in_chroot dpkg-query -W -f='${Version}' ammonite-zram 2>/dev/null || true)
if [ -z "$ZV" ] || dpkg --compare-versions "$ZV" lt 0.1.0-1; then
  die "ammonite-zram >= 0.1.0-1 is required (found: ${ZV:-none})"
fi
[ -x "$ROOTFS/usr/sbin/ammonite-zram-setup" ] || die "ammonite-zram-setup missing from the rootfs"
# Drop any dangling legacy symlink pointing at deleted /etc/systemd/system/zram-swap.service (#47).
if [ -L "$ROOTFS/etc/systemd/system/swap.target.wants/zram-swap.service" ] && [ ! -e "$ROOTFS/etc/systemd/system/swap.target.wants/zram-swap.service" ]; then
  rm -f "$ROOTFS/etc/systemd/system/swap.target.wants/zram-swap.service"
fi
in_chroot systemctl enable zram-swap.service
[ -e "$ROOTFS/etc/systemd/system/swap.target.wants/zram-swap.service" ] || die "zram-swap.service not enabled (missing or dangling symlink)"
[ ! -e "$ROOTFS/usr/lib/systemd/system-generators/zram-generator" ] || echo "WARNING: systemd-zram-generator is also installed (two zram swaps)"
# ---- end Project Indiana features ----------------------------------------------------------------

# 2026-12-29 (ammonite-live#4): the persistence dracut module ships in ammonite-live-config.
PV=$(in_chroot dpkg-query -W -f='${Version}' ammonite-live-config 2>/dev/null || true)
if [ -z "$PV" ] || dpkg --compare-versions "$PV" lt 0.2.0-1; then
  die "ammonite-live-config >= 0.2.0-1 is required for USB persistence (found: ${PV:-none})"
fi

check_midisport
in_chroot dconf update 2>/dev/null || true
in_chroot apt-get clean
# shellcheck disable=SC2016
in_chroot dpkg-query -W -f='${Package} ${Version}\n' 'ammonite-*'
in_chroot dpkg-query -W -f='${Package} ${Version}\n' "linux-image-$K_NEW" "linux-main-modules-zfs-$K_NEW" dracut gnome-shell mutter systemd zfsutils-linux chrome-polish 2>/dev/null || true
# 2026-12-18: keep the apt package lists (only download caches are cleaned), so the signed
# Ammonite repo works right after boot without "apt update" (otherwise apt shows [installed,local]).
rm -rf "$ROOTFS"/var/cache/apt/*.bin
: > "$ROOTFS/etc/machine-id"
umount_chroot

# #64: verity-respin.sh builds the systemd-boot ESP after appending the final
# dm-verity roothash to the initrd.

log "boot/desktop/shutdown polish (apply-polish-and-repack.sh --overlay-only)"
bash "$HERE/apply-polish-and-repack.sh" --overlay-only

log "verity-respin.sh (initrd, squashfs, dm-verity, disk image)"
bash "$HERE/verity-respin.sh" "$IN" "$OUT"

log "initrd check"
mount_chroot
# shellcheck disable=SC2012
K=$(ls "$ROOTFS/lib/modules" | sort -V | tail -1)
LIST=$(in_chroot lsinitrd "/boot/initrd.img-$K" 2>/dev/null || true)
umount_chroot
for want in usr/bin/ammonite-splash usr/lib/ammonite-splash/ammonite-splash-already-running themes/default/theme.json ammonite-verity-live-root dmsquash-live-root ammonite-initramfs-preload zfs.ko indiana-be-pivot ammonite-live-zfs-generator ammonite-persist systemd-repart resize2fs; do
  if grep -qF "$want" <<<"$LIST"; then echo "initrd has $want"; else die "initrd lacks $want"; fi
done
if grep -qF 'bin/plymouthd' <<<"$LIST"; then echo "WARNING: plymouthd is in the initrd"; else echo "plymouthd not in the initrd"; fi
log "feature check"
miss=0
for f in usr/bin/ammonite-time-slider usr/share/applications/com.webaugur.Ammonite.TimeSlider.desktop \
         "etc/skel/.local/share/nautilus/scripts/Time Slider" etc/ammonite/snapshot.conf \
         usr/sbin/beadm usr/sbin/indiana-be-apt-snapshot usr/lib/dracut/modules.d/90indiana-be/indiana-be-pivot.sh etc/apt/apt.conf.d/80indiana-be-snapshot \
         usr/sbin/dtrace-kit usr/bin/dtrace-kit usr/sbin/zfs usr/sbin/zpool usr/sbin/ammonite-snapshot usr/lib/systemd/system/ammonite-snapshot.timer usr/bin/bpftrace usr/sbin/mkfs.fat usr/sbin/sgdisk \
         usr/bin/efibootmgr usr/bin/ukify usr/bin/rsync usr/sbin/debootstrap usr/lib/dracut/modules.d/95ammonite-verity/module-setup.sh usr/lib/dracut/modules.d/80ammonite-initramfs/module-setup.sh \
         etc/opt/chrome/policies/managed/chrome-polish.json etc/opt/chrome/policies/managed/indianadell-no-ai.json \
         etc/opt/chrome/policies/managed/hardware-acceleration.json etc/chromium/policies/managed/chrome-polish.json \
         etc/dconf/profile/user etc/dconf/db/local.d/00-ammonite etc/dconf/db/local.d/02-ammonite-polish \
         usr/bin/ammonite-chrome usr/share/ammonite-chrome/clans/wallpapers/wildpotato-light.jpg \
         usr/share/ammonite-chrome/clans/wallpapers/wildpotato-dark.jpg usr/share/icons/Ammonite-Cherokee-WildPotato/index.theme \
         usr/sbin/ammonite-install usr/share/ammonite-install/setup-efi-uki.sh usr/share/pixmaps/ammonite-installer.png \
         usr/share/applications/ammonite-install.desktop "etc/skel/Desktop/Install Ammonite OS.desktop" \
         usr/bin/ammonite-recovery usr/libexec/ammonite-recovery-helper usr/share/pixmaps/ammonite-recovery.png usr/share/applications/ammonite-recovery.desktop "etc/skel/Desktop/Ammonite Recovery.desktop" etc/modules-load.d/zfs.conf usr/sbin/gparted usr/bin/gnome-disks usr/bin/testdisk \
         usr/sbin/ammonite-zram-setup usr/lib/systemd/system/zram-swap.service etc/systemd/system/swap.target.wants/zram-swap.service etc/sysctl.d/60-zram.conf usr/libexec/ammonite-dm-presence usr/libexec/ammonite-recovery-autostart usr/lib/systemd/system-generators/ammonite-live-zfs-generator usr/libexec/ammonite-trust-desktop-icons etc/systemd/system/ammonite-autologin.service usr/share/glib-2.0/schemas/org.freedesktop.Tracker3.Miner.Files.gschema.xml; do
  if [ -e "$ROOTFS/$f" ]; then echo "have /$f"; else echo "MISSING /$f"; miss=1; fi
done
nbt=$(find "$ROOTFS/usr/share/indiana-dtrace" -name '*.bt' | wc -l)
echo "dtrace-kit .bt scripts: $nbt"; [ "$nbt" -eq 7 ] || miss=1
ndeb=$(find "$ROOTFS/usr/share/ammonite-install/debs" -name "*.deb" | wc -l); echo "installer offline .debs: $ndeb"; [ "$ndeb" -ge 2 ] || miss=1
[ "$miss" = 0 ] || echo "WARNING: some features are missing (see above)"

[ -n "${SUDO_UID:-}" ] && chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$OUT" "$OUT.sha256" "$(dirname "$OUT")"
log "done in $((SECONDS-T0))s: $OUT ($(stat -c %s "$OUT") bytes)"
