#!/bin/bash
# Compile et lance l'autotest. `./test.sh [dossier]` : y enregistre aussi des images. BRAISE_COURT=1 : version courte.
set -euo pipefail
cd "$(dirname "$0")"
if pgrep -xq Braise; then echo "Quitter Braise d'abord : la place manquerait dans la barre."; exit 2; fi
./build.sh --test
exec build/test/Braise.app/Contents/MacOS/Braise "$@"
