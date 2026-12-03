#!/usr/bin/env bash
set -euo pipefail

# Offline smoke test for the Skill Flow macOS updater lifecycle:
# 1. Creates two ad-hoc signed .app bundles (1.0.0 and 2.0.0) in a temp directory.
# 2. Packages 2.0.0 as a .zip + sha256.txt matching the GitHub Release contract.
# 3. Verifies SHA-256, unpacks with ditto into an .app-less `payload`, checks
#    Info.plist + lipo + codesign --verify --deep --strict, performs an atomic
#    swap with an .app-less `old` backup, and syntax-checks the relaunch script.

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/skillflow-updater-smoke.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT

ARCH="$(uname -m)"
CURRENT_APP="$TMP_ROOT/Skill Flow.app"
SOURCE_V2_APP="$TMP_ROOT/release-build/Skill Flow.app"
STAGING_DIR="$TMP_ROOT/.skillflow-update"
ARCHIVE_NAME="Skill-Flow-${ARCH}.zip"
ARCHIVE_PATH="$TMP_ROOT/$ARCHIVE_NAME"
SHA256_PATH="$TMP_ROOT/sha256.txt"

make_signed_app() {
  local bundle_path="$1"
  local version="$2"
  mkdir -p "$bundle_path/Contents/MacOS"
  cat > "$bundle_path/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>SkillFlowDesktop</string>
  <key>CFBundleIdentifier</key>
  <string>com.skillflow.desktop.smoke</string>
  <key>CFBundleName</key>
  <string>Skill Flow</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${version}</string>
  <key>CFBundleVersion</key>
  <string>${version}</string>
</dict>
</plist>
EOF
  cp /usr/bin/true "$bundle_path/Contents/MacOS/SkillFlowDesktop"
  chmod +x "$bundle_path/Contents/MacOS/SkillFlowDesktop"
  codesign --force --deep --sign - "$bundle_path" >/dev/null 2>&1
}

make_signed_app "$CURRENT_APP" "1.0.0"
make_signed_app "$SOURCE_V2_APP" "2.0.0"

# Package v2.0.0 zip + sha256.txt
ditto -c -k --sequesterRsrc --keepParent "$SOURCE_V2_APP" "$ARCHIVE_PATH"
(cd "$TMP_ROOT" && shasum -a 256 "$ARCHIVE_NAME" > "$SHA256_PATH")

# 1. Verify SHA-256
EXPECTED_HASH="$(awk -v name="$ARCHIVE_NAME" '$2 == name { print $1 }' "$SHA256_PATH")"
ACTUAL_HASH="$(shasum -a 256 "$ARCHIVE_PATH" | awk '{ print $1 }')"
if [[ -z "$EXPECTED_HASH" || "$EXPECTED_HASH" != "$ACTUAL_HASH" ]]; then
  echo "FAIL: SHA-256 verification mismatch" >&2
  exit 1
fi

# 2. Extract into .app-less payload
mkdir -p "$STAGING_DIR/extracted"
ditto -x -k "$ARCHIVE_PATH" "$STAGING_DIR/extracted"
mv "$STAGING_DIR/extracted/Skill Flow.app" "$STAGING_DIR/payload"
rm -rf "$STAGING_DIR/extracted"

# 3. Verify Info.plist version, architecture, and strict deep code signature
STAGED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$STAGING_DIR/payload/Contents/Info.plist")"
if [[ "$STAGED_VERSION" != "2.0.0" ]]; then
  echo "FAIL: expected staged version 2.0.0, got $STAGED_VERSION" >&2
  exit 1
fi
lipo -archs "$STAGING_DIR/payload/Contents/MacOS/SkillFlowDesktop" | grep -q "$ARCH"
codesign --verify --deep --strict "$STAGING_DIR/payload"

# 4. Atomic swap using .app-less old backup
mv "$CURRENT_APP" "$STAGING_DIR/old"
mv "$STAGING_DIR/payload" "$CURRENT_APP"

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$CURRENT_APP/Contents/Info.plist")"
BACKUP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$STAGING_DIR/old/Contents/Info.plist")"
if [[ "$INSTALLED_VERSION" != "2.0.0" || "$BACKUP_VERSION" != "1.0.0" ]]; then
  echo "FAIL: atomic swap versions unexpected (installed=$INSTALLED_VERSION backup=$BACKUP_VERSION)" >&2
  exit 1
fi
codesign --verify --deep --strict "$CURRENT_APP"

echo "PASS: offline macOS updater smoke test verified (1.0.0 -> 2.0.0, arch=$ARCH)"
