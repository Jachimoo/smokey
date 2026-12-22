#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/toolchain.sh
swift test ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} "$@"
