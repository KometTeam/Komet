#!/usr/bin/env bash
set -euo pipefail

BUNDLE="${1:?bundle directory required}"
VERSION="${2:?package version required}"
OUTPUT="${3:-dist/Komet-linux-amd64.deb}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="$(cd "$BUNDLE" && pwd)"
STAGE="$ROOT/build/linux/deb-root"

rm -rf "$STAGE"
mkdir -p \
  "$STAGE/DEBIAN" \
  "$STAGE/opt/komet/bin" \
  "$STAGE/usr/bin" \
  "$STAGE/usr/share/applications" \
  "$STAGE/usr/share/metainfo" \
  "$STAGE/usr/share/icons/hicolor/1024x1024/apps"

cp -a "$BUNDLE"/. "$STAGE/opt/komet/bin/"
ln -s /opt/komet/bin/Komet "$STAGE/usr/bin/komet"
cp "$ROOT/linux/packaging/ru.komet.app.desktop" \
  "$STAGE/usr/share/applications/ru.komet.app.desktop"
cp "$ROOT/linux/packaging/ru.komet.app.metainfo.xml" \
  "$STAGE/usr/share/metainfo/ru.komet.app.metainfo.xml"
cp "$ROOT/assets/komet_icon.png" \
  "$STAGE/usr/share/icons/hicolor/1024x1024/apps/ru.komet.app.png"

cat > "$STAGE/DEBIAN/control" <<EOF
Package: komet
Version: $VERSION
Section: net
Priority: optional
Architecture: amd64
Maintainer: Komet Team <support@komet.pw>
Depends: libgtk-3-0, libsecret-1-0, libmpv2, libopus0, libogg0, xdg-utils
Homepage: https://github.com/KometTeam/Komet
Description: Desktop client for MAX
 Komet is a cross-platform desktop client for the MAX messenger.
EOF

cat > "$STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q /usr/share/icons/hicolor || true
exit 0
EOF
chmod 0755 "$STAGE/DEBIAN/postinst"

cat > "$STAGE/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q /usr/share/icons/hicolor || true
exit 0
EOF
chmod 0755 "$STAGE/DEBIAN/postrm"

mkdir -p "$(dirname "$OUTPUT")"
dpkg-deb --root-owner-group --build "$STAGE" "$OUTPUT"
dpkg-deb --info "$OUTPUT"
dpkg-deb --contents "$OUTPUT" >/dev/null
printf 'Created %s\n' "$OUTPUT"
