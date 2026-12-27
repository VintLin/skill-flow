#!/usr/bin/env bash
set -euo pipefail

APP_BUNDLE=""
EXPECTED_ARCHS=""
MODE=auto
REQUIRE_SIGNED=0
SKIP_NOTARY_CHECK=0
ZIP_PATH=""
DMG_PATH=""
EXPECTED_TEAM="${SKILLFLOW_TEAM_ID:-}"

fail() {
  echo "$*" >&2
  exit 1
}

usage() {
  echo "Usage: $0 '/path/to/Skill Flow.app' [arm64|x86_64|arm64,x86_64] [--mode auto|adhoc|signed] [--require-signed] [--skip-notary-check] [--zip path] [--dmg path]"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode|--zip|--dmg)
      [[ -n "${2:-}" && "$2" != -* ]] || fail "Missing value for $1"
      case "$1" in
        --mode) MODE="$2" ;;
        --zip) ZIP_PATH="$2" ;;
        --dmg) DMG_PATH="$2" ;;
      esac
      shift 2 ;;
    --require-signed) REQUIRE_SIGNED=1; shift ;;
    --skip-notary-check) SKIP_NOTARY_CHECK=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) fail "Unknown option: $1" ;;
    *)
      if [[ -z "$APP_BUNDLE" ]]; then APP_BUNDLE="$1"
      elif [[ -z "$EXPECTED_ARCHS" ]]; then EXPECTED_ARCHS="$1"
      else fail "Unexpected argument: $1"
      fi
      shift ;;
  esac
done

case "$MODE" in
  auto|adhoc|signed) ;;
  *) fail "Invalid mode: $MODE" ;;
esac
if [[ "$REQUIRE_SIGNED" == 1 ]]; then MODE=signed; fi
[[ -n "$APP_BUNDLE" ]] || { usage >&2; exit 1; }

verify_developer_id() {
  local path="$1" arch="${2:-}" details team entitlements
  if [[ -n "$arch" ]]; then
    details="$(codesign -dv --verbose=4 --arch "$arch" "$path" 2>&1)"
  else
    details="$(codesign -dv --verbose=4 "$path" 2>&1)"
  fi
  grep -q '^Authority=Developer ID Application: .' <<< "$details" || fail "Missing Developer ID Application signature: $path"
  team="$(sed -n 's/^TeamIdentifier=//p' <<< "$details")"
  [[ -n "$team" && "$team" != "not set" ]] || fail "Missing TeamIdentifier: $path"
  EXPECTED_TEAM="${EXPECTED_TEAM:-$team}"
  [[ "$team" == "$EXPECTED_TEAM" ]] || fail "Unexpected signing team: $path"

  # Disk images have no Hardened Runtime or executable entitlements.
  if [[ -n "$arch" ]]; then
    grep -q '^Runtime Version=.' <<< "$details" || fail "Missing Hardened Runtime: $path ($arch)"
    entitlements="$(codesign -d --arch "$arch" --entitlements - --xml "$path" 2>/dev/null)"
    [[ "$entitlements" != *com.apple.security.get-task-allow* ]] || fail "Debug entitlement in $path ($arch)"
  fi
}

verify_app_ticket() {
  if [[ "$MODE" == signed && "$SKIP_NOTARY_CHECK" == 0 ]]; then
    xcrun stapler validate "$1"
    spctl -a -vv "$1"
  fi
}

# The signed executable seals Info.plist and CodeResources. Compare it after
# signature verification to reject a different build, team, or architecture.
verify_packaged_app() {
  local packaged_app="$1"
  codesign --verify --deep --strict "$packaged_app"
  cmp "$EXECUTABLE" "$packaged_app/Contents/MacOS/SkillFlowDesktop" || fail "Packaged app differs from $APP_BUNDLE"
  verify_app_ticket "$packaged_app"
}

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "App bundle not found: $APP_BUNDLE" >&2
  exit 1
fi

INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
EXECUTABLE="$APP_BUNDLE/Contents/MacOS/SkillFlowDesktop"
HELPER_DIR="$APP_BUNDLE/Contents/Resources/helper"
NODE_RUNTIME_DIR="$APP_BUNDLE/Contents/Resources/node"

[[ -f "$INFO_PLIST" ]] || {
  echo "Missing Info.plist: $INFO_PLIST" >&2
  exit 1
}

[[ -x "$EXECUTABLE" ]] || {
  echo "Missing executable: $EXECUTABLE" >&2
  exit 1
}

[[ -d "$HELPER_DIR" ]] || {
  echo "Missing helper directory: $HELPER_DIR" >&2
  exit 1
}

DESKTOP_BRIDGE="$HELPER_DIR/dist/desktop-bridge.js"
LEGACY_CLI_HELPER="$HELPER_DIR/dist/cli.js"

[[ -f "$DESKTOP_BRIDGE" ]] || {
  echo "Missing desktop bridge helper: $DESKTOP_BRIDGE" >&2
  exit 1
}

if [[ -f "$LEGACY_CLI_HELPER" ]]; then
  echo "Legacy CLI helper should not be packaged: $LEGACY_CLI_HELPER" >&2
  exit 1
fi

for forbidden_dependency in commander ink react; do
  if [[ -e "$HELPER_DIR/node_modules/$forbidden_dependency" ]]; then
    echo "CLI dependency should not be packaged in helper: $forbidden_dependency" >&2
    exit 1
  fi
done

[[ -d "$NODE_RUNTIME_DIR" ]] || {
  echo "Missing Node runtime directory: $NODE_RUNTIME_DIR" >&2
  exit 1
}

BUNDLE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$INFO_PLIST")"
DISPLAY_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$INFO_PLIST")"
BUNDLE_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INFO_PLIST")"

if [[ "$BUNDLE_NAME" != "Skill Flow" ]]; then
  echo "Unexpected CFBundleName: $BUNDLE_NAME" >&2
  exit 1
fi

if [[ "$DISPLAY_NAME" != "Skill Flow" ]]; then
  echo "Unexpected CFBundleDisplayName: $DISPLAY_NAME" >&2
  exit 1
fi

case "$BUNDLE_IDENTIFIER" in
  com.skillflow.desktop.arm64|com.skillflow.desktop.x86_64|com.skillflow.desktop.universal|\
  com.skillflow.desktop.dev.arm64|com.skillflow.desktop.dev.x86_64|com.skillflow.desktop.dev.universal)
    ;;
  *)
    echo "Unexpected CFBundleIdentifier: $BUNDLE_IDENTIFIER" >&2
    exit 1
    ;;
esac

if ! codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"; then
  echo "App bundle does not have a valid complete code signature" >&2
  exit 1
fi

if [[ "$MODE" == auto ]]; then
  details="$(codesign -dv --verbose=4 "$APP_BUNDLE" 2>&1)"
  if grep -q '^Signature=adhoc$' <<< "$details"; then MODE=adhoc; else MODE=signed; fi
fi

if [[ "$MODE" == signed ]]; then
  bundle_arch="${BUNDLE_IDENTIFIER##*.}"
  bundle_archs="${bundle_arch/universal/arm64,x86_64}"
  EXPECTED_ARCHS="${EXPECTED_ARCHS:-$bundle_archs}"
  [[ "$EXPECTED_ARCHS" == "$bundle_archs" ]] || fail "Bundle identifier does not match $EXPECTED_ARCHS"
  for slice in $(lipo -archs "$EXECUTABLE"); do
    verify_developer_id "$APP_BUNDLE" "$slice"
  done
  verify_app_ticket "$APP_BUNDLE"
else
  DESIGNATED_REQUIREMENT="$(codesign -dr - "$APP_BUNDLE" 2>&1 | tail -n 1)"
  EXPECTED_REQUIREMENT="designated => identifier \"$BUNDLE_IDENTIFIER\""
  if [[ "$DESIGNATED_REQUIREMENT" != "$EXPECTED_REQUIREMENT" ]]; then
    echo "Unexpected designated requirement: $DESIGNATED_REQUIREMENT" >&2
    exit 1
  fi
fi

for forbidden_xattr in \
  com.apple.quarantine \
  com.apple.metadata:kMDItemWhereFroms \
  com.apple.macl; do
  if [[ -n "$(find "$APP_BUNDLE" -xattrname "$forbidden_xattr" -print -quit)" ]]; then
    echo "Packaged app contains forbidden extended attribute: $forbidden_xattr" >&2
    exit 1
  fi
done

if [[ -n "$EXPECTED_ARCHS" ]]; then
  ACTUAL_ARCHS="$(lipo -archs "$EXECUTABLE")"

  EXECUTABLE_FILE_TYPE="$(file "$EXECUTABLE")"
  if [[ "$EXECUTABLE_FILE_TYPE" != *"Mach-O"* ]]; then
    echo "Unexpected executable file type: $EXECUTABLE_FILE_TYPE" >&2
    exit 1
  fi
  IFS=',' read -r -a REQUIRED_ARCHS <<< "$EXPECTED_ARCHS"
  HAS_ARM64_ARCH=false
  for arch in "${REQUIRED_ARCHS[@]}"; do
    if [[ "$arch" == "arm64" ]]; then
      HAS_ARM64_ARCH=true
    fi

    if [[ " $ACTUAL_ARCHS " != *" $arch "* ]]; then
      echo "Missing architecture '$arch' in executable: $ACTUAL_ARCHS" >&2
      exit 1
    fi

    NODE_BIN_DIR="$NODE_RUNTIME_DIR/$arch/bin"
    NODE_EXECUTABLE="$NODE_BIN_DIR/node"
    NPM_EXECUTABLE="$NODE_BIN_DIR/npm"
    NPX_EXECUTABLE="$NODE_BIN_DIR/npx"

    for tool_path in "$NODE_EXECUTABLE" "$NPM_EXECUTABLE" "$NPX_EXECUTABLE"; do
      if [[ ! -x "$tool_path" ]]; then
        echo "Missing bundled runtime executable for '$arch': $tool_path" >&2
        exit 1
      fi
    done

    NODE_ARCHS="$(lipo -archs "$NODE_EXECUTABLE")"
    if [[ " $NODE_ARCHS " != *" $arch "* ]]; then
      echo "Missing architecture '$arch' in bundled Node runtime: $NODE_ARCHS" >&2
      exit 1
    fi

    if [[ "$MODE" == signed ]]; then
      codesign --verify --strict "$NODE_EXECUTABLE"
      verify_developer_id "$NODE_EXECUTABLE" "$arch"
    fi

    "$NODE_EXECUTABLE" --version >/dev/null
    PATH="$NODE_BIN_DIR:$PATH" "$NPM_EXECUTABLE" --version >/dev/null
    PATH="$NODE_BIN_DIR:$PATH" "$NPX_EXECUTABLE" --version >/dev/null

    NPM_ROOT="$NODE_RUNTIME_DIR/$arch/lib/node_modules/npm"
    if [[ -d "$NPM_ROOT/docs" || -d "$NPM_ROOT/man" ]]; then
      echo "Bundled npm should not include docs/man directories: $NPM_ROOT" >&2
      exit 1
    fi

    set +e
    BRIDGE_INVALID_OUTPUT="$(printf '{' | "$NODE_EXECUTABLE" "$DESKTOP_BRIDGE" bridge --json 2>/dev/null)"
    BRIDGE_INVALID_STATUS="$?"
    set -e
    if [[ "$BRIDGE_INVALID_STATUS" -ne 1 ]]; then
      echo "Desktop bridge invalid JSON probe returned unexpected status: $BRIDGE_INVALID_STATUS" >&2
      exit 1
    fi
    printf '%s' "$BRIDGE_INVALID_OUTPUT" | "$NODE_EXECUTABLE" -e '
const fs = require("node:fs");
const response = JSON.parse(fs.readFileSync(0, "utf8"));
if (response.ok !== false || !Array.isArray(response.errors)) {
  process.exit(1);
}
'
  done

  if [[ "$HAS_ARM64_ARCH" == "true" ]]; then
    LS_REQUIRES_NATIVE_EXECUTION="$(/usr/libexec/PlistBuddy -c 'Print :LSRequiresNativeExecution' "$INFO_PLIST" 2>/dev/null || true)"
    if [[ "$LS_REQUIRES_NATIVE_EXECUTION" != "true" ]]; then
      echo "Expected LSRequiresNativeExecution=true for Apple Silicon-capable bundle" >&2
      exit 1
    fi
  fi
fi

if [[ -n "$ZIP_PATH" ]]; then
  (
    extracted="$(mktemp -d)"
    trap 'rm -rf "$extracted"' EXIT
    ditto -x -k "$ZIP_PATH" "$extracted"
    verify_packaged_app "$extracted/Skill Flow.app"
  )
fi

if [[ -n "$DMG_PATH" ]]; then
  if [[ "$MODE" == signed ]]; then
    codesign --verify --strict "$DMG_PATH"
    verify_developer_id "$DMG_PATH"
    if [[ "$SKIP_NOTARY_CHECK" == 0 ]]; then
      xcrun stapler validate "$DMG_PATH"
      spctl -a -t open --context context:primary-signature -v "$DMG_PATH"
    fi
  fi
  (
    mount_dir="$(mktemp -d)"
    trap 'rmdir "$mount_dir"' EXIT
    hdiutil attach -readonly -nobrowse -mountpoint "$mount_dir" "$DMG_PATH" >/dev/null
    trap 'hdiutil detach "$mount_dir" >/dev/null && { [[ ! -d "$mount_dir" ]] || rmdir "$mount_dir"; }' EXIT
    verify_packaged_app "$mount_dir/Skill Flow.app"
  )
fi

echo "Artifact validation passed ($MODE): $APP_BUNDLE"
