#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARCH=all
OUTPUT_DIR="$ROOT_DIR/dist/desktop-mac"
if [[ $# -gt 0 && "$1" != -* ]]; then ARCH="$1"; shift; fi
if [[ $# -gt 0 && "$1" != -* ]]; then OUTPUT_DIR="$1"; shift; fi

# Keep release validation in sync with the requested build. Publishing separately
# enforces notarization even when these local build options were used.
HAS_PROFILE="${SKILLFLOW_NOTARY_PROFILE:-}"
SKIP_NOTARIZE=0
for option in "$@"; do
  case "$option" in
    --notary-profile) HAS_PROFILE=1 ;;
    --skip-notarize|--adhoc) SKIP_NOTARIZE=1 ;;
  esac
done
VALIDATION_ARGS=(--mode auto)
if [[ -z "$HAS_PROFILE" || "$SKIP_NOTARIZE" == 1 ]]; then
  VALIDATION_ARGS+=(--skip-notary-check)
fi

validate_arch() {
  local target_arch="$1"
  local expected_archs="$2"
  local prefix="$OUTPUT_DIR/$target_arch/Skill-Flow-$target_arch"
  "$ROOT_DIR/scripts/release/validate-mac-artifacts.sh" \
    "$OUTPUT_DIR/$target_arch/Skill Flow.app" "$expected_archs" \
    "${VALIDATION_ARGS[@]}" --zip "$prefix.zip" --dmg "$prefix.dmg"
}

"$ROOT_DIR/scripts/release/build-desktop-mac.sh" "$ARCH" "$OUTPUT_DIR" "$@"
"$ROOT_DIR/scripts/release/package-desktop-mac-zip.sh" "$ARCH" "$OUTPUT_DIR"

case "$ARCH" in
  arm64)
    validate_arch arm64 arm64
    ;;
  x86_64)
    validate_arch x86_64 x86_64
    ;;
  universal)
    validate_arch universal "arm64,x86_64"
    ;;
  all)
    validate_arch arm64 arm64
    validate_arch x86_64 x86_64
    validate_arch universal "arm64,x86_64"
    ;;
  *)
    echo "Unsupported arch: $ARCH" >&2
    echo "Usage: $0 [arm64|x86_64|universal|all] [output_dir]" >&2
    exit 1
    ;;
esac

"$ROOT_DIR/scripts/release/generate-sha256.sh" "$ARCH" "$OUTPUT_DIR"
if [[ "$ARCH" == "all" ]]; then
  echo "GitHub release artifacts ready in: $OUTPUT_DIR"
  echo "Upload:"
  for target_arch in arm64 x86_64 universal; do
    echo "  $OUTPUT_DIR/$target_arch/Skill-Flow-$target_arch.dmg"
    echo "  $OUTPUT_DIR/$target_arch/Skill-Flow-$target_arch.zip"
  done
  echo "  $OUTPUT_DIR/sha256.txt"
else
  echo "GitHub release artifacts ready in: $OUTPUT_DIR/$ARCH"
  echo "Upload:"
  echo "  $OUTPUT_DIR/$ARCH/Skill-Flow-$ARCH.dmg"
  echo "  $OUTPUT_DIR/$ARCH/Skill-Flow-$ARCH.zip"
  echo "  $OUTPUT_DIR/$ARCH/sha256.txt"
fi
