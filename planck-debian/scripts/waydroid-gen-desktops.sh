#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Regenerate Waydroid app desktop files with GNOME folder categories.
#
# Waydroid's own generator is disabled (see install-waydroid.sh patch) because
# it hides system apps (NoDisplay) and corrupts files when reloading them.
# Run this after installing/removing Android apps, or automatically via a
# systemd user timer.

set -euo pipefail

user=${1:-$(id -un)}
home=$(getent passwd "$user" | cut -d: -f6)
APPS_DIR="$home/.local/share/applications"
ICON_DIR="$home/.local/share/waydroid/data/icons"

# system/preinstalled packages go to the "Android 系统" folder
SYSTEM_APPS="com.android.deskclock com.android.documentsui com.android.email
com.android.gallery3d com.android.inputmethod.latin com.android.settings
com.android.calculator2
com.google.android.gms org.lineageos.aperture org.lineageos.eleven
org.lineageos.etar org.lineageos.jelly org.lineageos.recorder
com.android.vending com.google.android.googlequicksearchbox
com.google.android.dialer com.google.android.contacts
com.google.android.apps.messaging"

[[ -d $APPS_DIR ]] || { echo "applications dir missing: $APPS_DIR"; exit 1; }

cd "$APPS_DIR"
rm -f waydroid.*.desktop

waydroid app list 2>/dev/null | awk '
/^Name: / { name=substr($0,7); getline; sub(/^packageName: /,"",$0); pkg=$0; print pkg "|" name }
' | while IFS='|' read -r pkg name; do
  if echo "$SYSTEM_APPS" | grep -qw "$pkg"; then
    cats="X-WayDroid-System;"
  else
    cats="X-WayDroid-App;"
  fi
  cat > "waydroid.${pkg}.desktop" <<EOF2
[Desktop Entry]
Type=Application
Name=${name}
Exec=waydroid app launch ${pkg}
Icon=${ICON_DIR}/${pkg}.png
Categories=${cats}
X-Purism-FormFactor=Workstation;Mobile;
EOF2
done

echo "waydroid desktop files regenerated for $user"
