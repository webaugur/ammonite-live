#!/bin/bash
# DEPRECATED (2026-12-18, webaugur/ammonite#46):
# ammonite-install is now packaged in ammonite-installer (/usr/sbin/ammonite-install)
# via ~/Documents/Grok_Automation/Ammonite/packaging/build-ammonite-installer.sh.
# Do not manually overwrite /usr/local/sbin/ammonite-install in work/rootfs;
# rebuild & publish ammonite-installer and run respin-latest.sh instead.
set -euo pipefail
echo "ERROR: repack-installer.sh is deprecated (webaugur/ammonite#46)." >&2
echo "ammonite-install is now packaged in ammonite-installer (/usr/sbin/ammonite-install)." >&2
echo "Rebuild with Ammonite/packaging/build-ammonite-installer.sh, publish to ammonite-gh-pages, and run respin-latest.sh." >&2
exit 1
