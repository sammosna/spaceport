#!/bin/bash
# Compila Spaceport e lo installa.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build.sh "$@"
./scripts/install-app.sh build/Spaceport.app
