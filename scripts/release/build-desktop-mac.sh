#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARCH=universal
OUTPUT_DIR="$ROOT_DIR/dist/desktop-mac"
if [[ $# -gt 0 && "$1" != -* ]]; then ARCH="$1"; shift; fi
if [[ $# -gt 0 && "$1" != -* ]]; then OUTPUT_DIR="$1"; shift; fi

case "$ARCH" in
  arm64|x86_64|universal)
    "$ROOT_DIR/scripts/release/package-desktop-mac.sh" \
      --arch "$ARCH" \
      --output "$OUTPUT_DIR" "$@"
    ;;
  all)
    npm --prefix "$ROOT_DIR" run build
    for target_arch in arm64 x86_64; do
      "$ROOT_DIR/scripts/release/package-desktop-mac.sh" \
        --arch "$target_arch" \
        --output "$OUTPUT_DIR" \
        --skip-js-build "$@"
    done
    "$ROOT_DIR/scripts/release/package-desktop-mac.sh" \
      --arch universal \
      --output "$OUTPUT_DIR" \
      --skip-js-build \
      --no-clean "$@"
    ;;
  *)
    echo "Unsupported arch: $ARCH" >&2
    echo "Usage: $0 [arm64|x86_64|universal|all] [output_dir] [packaging options]" >&2
    exit 1
    ;;
esac
