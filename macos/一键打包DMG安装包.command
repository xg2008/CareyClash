#!/bin/bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
bash "${ROOT_DIR}/Scripts/build_app.sh"
bash "${ROOT_DIR}/Scripts/build_dmg.sh"
open "${ROOT_DIR}/Release"
