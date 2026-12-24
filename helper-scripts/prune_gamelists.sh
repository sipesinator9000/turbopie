#!/usr/bin/env bash
# Prune <game> entries from EmulationStation gamelists whose ROM no longer exists.
# Usage: ./prune-gamelists.sh           dry run: lists what would be removed
#        ./prune-gamelists.sh --apply   backs up each changed gamelist to .bak, then prunes

set -euo pipefail

ROMS="$HOME/RetroPie/roms"
GAMELISTS="$HOME/.emulationstation/gamelists"
APPLY=0
[[ "${1:-}" == "--apply" ]] && APPLY=1

command -v xmlstarlet >/dev/null || { echo "Install first: sudo apt install xmlstarlet"; exit 1; }

# ES rewrites gamelists on exit, so edits made while it runs get clobbered
if pgrep -f 'supplementary/emulationstation' >/dev/null; then
  echo "EmulationStation is running. Quit it first."; exit 1
fi

for gl in "$GAMELISTS"/*/gamelist.xml; do
  sys=$(basename "$(dirname "$gl")")
  mapfile -t paths < <(xmlstarlet sel -T -t -m '//game' -v 'path' -n "$gl")

  missing=()
  for p in "${paths[@]}"; do
    [[ -z "$p" ]] && continue
    case "$p" in
      /*)    full="$p" ;;
      "~/"*) full="$HOME/${p#\~/}" ;;
      *)     full="$ROMS/$sys/${p#./}" ;;
    esac
    [[ -e "$full" ]] || missing+=("$p")
  done

  (( ${#missing[@]} == 0 )) && continue
  echo "== $sys: ${#missing[@]} missing"
  printf '   %s\n' "${missing[@]}"

  if (( APPLY )); then
    cp "$gl" "$gl.bak"
    for p in "${missing[@]}"; do
      if [[ "$p" == *'"'* ]]; then
        echo "   skipped (contains a double quote, remove by hand): $p"; continue
      fi
      xmlstarlet ed -L -d "//game[path=\"$p\"]" "$gl"
    done
  fi
done

(( APPLY )) || echo "Dry run only. Re-run with --apply to prune."
