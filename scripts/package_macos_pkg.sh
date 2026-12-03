#!/usr/bin/env bash
set -euo pipefail

APP="${1:?Komet.app path required}"
VERSION="${2:?version required}"
OUTPUT="${3:-dist/Komet-macos.pkg}"
IDENTITY="${MACOS_INSTALLER_IDENTITY:-}"

mkdir -p "$(dirname "$OUTPUT")"
args=(--component "$APP" --identifier ru.komet.app.pkg --version "$VERSION" --install-location /Applications)
if [ -n "$IDENTITY" ]; then
  args+=(--sign "$IDENTITY")
fi
pkgbuild "${args[@]}" "$OUTPUT"
pkgutil --check-signature "$OUTPUT" || true
printf 'Created %s\n' "$OUTPUT"
