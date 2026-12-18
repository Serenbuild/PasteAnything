#!/bin/bash
set -euo pipefail
export PA_SCENARIO="$1"
export PA_TEST_TOKEN="$(uuidgen)"
build/fixtures "$PA_TEST_TOKEN"
echo "## $PA_SCENARIO" | tee -a build/footprint.txt
build/PasteAnything.app/Contents/MacOS/PasteAnything --self-test | tee -a build/footprint.txt
