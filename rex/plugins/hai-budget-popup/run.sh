#!/usr/bin/env bash
# Builds hai-budget-popup into the cache when its sources change, then runs it.
set -euo pipefail

src=$(cd "$(dirname "$0")" && pwd)
bin=${XDG_CACHE_HOME:-$HOME/.cache}/rex/hai-budget-popup
if [[ ! -x $bin || -n $(find "$src" -newer "$bin" \( -name '*.go' -o -name 'go.*' \) -print -quit) ]]; then
    printf 'Building hai-budget-popup…\n'
    mkdir -p "${bin%/*}"
    (cd "$src" && go build -o "$bin" .) || { read -r -s -n 1 -p 'Build failed. Press any key.' || :; exit 1; }
fi
exec "$bin"
