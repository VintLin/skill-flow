#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUTPUT_DIR="$ROOT_DIR/dist/desktop-mac"
CLI_PACKAGE_JSON="$ROOT_DIR/apps/cli/package.json"
VERSION="$(node -p "require('$CLI_PACKAGE_JSON').version")"
TAG="v$VERSION"
REPO="${GITHUB_REPOSITORY:-VintLin/skill-flow}"
NOTES_FILE="$ROOT_DIR/releases/RELEASE_$TAG.md"
TARGET_REF="$(git -C "$ROOT_DIR" rev-parse HEAD)"
SKIP_BUILD=0
ALLOW_ADHOC=0

usage() {
  cat <<'EOF'
Usage: publish-github-release.sh [options]

Options:
  --skip-build     Reuse existing packaged artifacts under dist/desktop-mac
  --allow-adhoc    Explicitly allow ad-hoc test releases without notarization
  --help           Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --allow-adhoc)
      ALLOW_ADHOC=1
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

require_file() {
  if [[ ! -f "$1" ]]; then
    echo "Missing required file: $1" >&2
    exit 1
  fi
}

if ! command -v gh >/dev/null 2>&1; then
  echo "Missing required command: gh" >&2
  exit 1
fi

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  if [[ "$ALLOW_ADHOC" == 1 ]]; then
    "$ROOT_DIR/scripts/release/release-github.sh" all "$OUTPUT_DIR" --adhoc
  else
    : "${SKILLFLOW_SIGNING_IDENTITY:?Developer ID required for release}"
    : "${SKILLFLOW_NOTARY_PROFILE:?Notary profile required for release}"
    "$ROOT_DIR/scripts/release/release-github.sh" all "$OUTPUT_DIR"
  fi
fi

require_file "$NOTES_FILE"

ASSETS=(
  "$OUTPUT_DIR/arm64/Skill-Flow-arm64.dmg"
  "$OUTPUT_DIR/arm64/Skill-Flow-arm64.zip"
  "$OUTPUT_DIR/x86_64/Skill-Flow-x86_64.dmg"
  "$OUTPUT_DIR/x86_64/Skill-Flow-x86_64.zip"
  "$OUTPUT_DIR/universal/Skill-Flow-universal.dmg"
  "$OUTPUT_DIR/universal/Skill-Flow-universal.zip"
  "$OUTPUT_DIR/sha256.txt"
)

for asset in "${ASSETS[@]}"; do
  require_file "$asset"
done

# Validate the actual upload set, including previously built assets, before any gh mutation.
VALIDATION_ARGS=(--require-signed)
if [[ "$ALLOW_ADHOC" == 1 ]]; then
  VALIDATION_ARGS=(--mode auto)
fi
for arch in arm64 x86_64 universal; do
  app="$OUTPUT_DIR/$arch/Skill Flow.app"
  prefix="$OUTPUT_DIR/$arch/Skill-Flow-$arch"
  plist="$app/Contents/Info.plist"
  if [[ "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" != "com.skillflow.desktop.$arch" ||
        "$(plutil -extract CFBundleShortVersionString raw -o - "$plist")" != "$VERSION" ]]; then
    echo "Unexpected bundle identifier or version for $arch ($TAG)" >&2
    exit 1
  fi
  "$ROOT_DIR/scripts/release/validate-mac-artifacts.sh" "$app" "${arch/universal/arm64,x86_64}" \
    "${VALIDATION_ARGS[@]}" --zip "$prefix.zip" --dmg "$prefix.dmg"
  if [[ "$ALLOW_ADHOC" == 0 && -z "${SKILLFLOW_TEAM_ID:-}" ]]; then
    SKILLFLOW_TEAM_ID="$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
    export SKILLFLOW_TEAM_ID
  fi
done

for arch in arm64 x86_64 universal; do
  (cd "$OUTPUT_DIR/$arch" && shasum -a 256 "Skill-Flow-$arch.dmg" "Skill-Flow-$arch.zip")
done | cmp - "$OUTPUT_DIR/sha256.txt" || { echo "Release checksums do not match" >&2; exit 1; }

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release edit "$TAG" \
    --repo "$REPO" \
    --title "$TAG" \
    --notes-file "$NOTES_FILE"
  gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO" --clobber
else
  gh release create "$TAG" "${ASSETS[@]}" \
    --repo "$REPO" \
    --target "$TARGET_REF" \
    --title "$TAG" \
    --notes-file "$NOTES_FILE"
fi

gh release view "$TAG" --repo "$REPO" --json url
