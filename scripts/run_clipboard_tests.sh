#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BIN_PATH="/tmp/test_clipboard_codec"

clang -fobjc-arc -Wall -Wextra -Werror \
    -I"${ROOT_DIR}/cotvnc/Source" \
    -I"${ROOT_DIR}/cotvnc/freerdp/include" \
    -I"${ROOT_DIR}/cotvnc/freerdp/include/freerdp3" \
    -I"${ROOT_DIR}/cotvnc/freerdp/include/winpr3" \
    "${ROOT_DIR}/cotvnc/Source/ClipboardCodec.m" \
    "${SCRIPT_DIR}/tests/test_clipboard_codec.m" \
    -framework Cocoa \
    -framework ImageIO \
    -framework CoreGraphics \
    -o "${BIN_PATH}"

"${BIN_PATH}"
rm -f "${BIN_PATH}"
