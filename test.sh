#!/bin/bash
# Compile et lance l'autotest. `./test.sh [dossier]` : y enregistre aussi des images. BRAISE_COURT=1 : version courte.
# BRAISE_INTEL=1 : teste la partie Intel, avec Rosetta sur un Mac Apple Silicon.
set -euo pipefail
cd "$(dirname "$0")"
if pgrep -xq Braise; then echo "Quitter Braise d'abord : la place manquerait dans la barre."; exit 2; fi
./build.sh --test
RUN=(); [ -z "${BRAISE_INTEL:-}" ] || RUN=(arch -x86_64)
exec ${RUN[@]+"${RUN[@]}"} build/test/Braise.app/Contents/MacOS/Braise "$@"
