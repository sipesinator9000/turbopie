#!/bin/bash

ROMS_DIR="/home/alex/RetroPie/roms"

# Folder name -> display name (anything not listed falls back to the folder name)
declare -A NAMES=(
    [gb]="Game Boy"
    [gbc]="Game Boy Color"
    [gba]="Game Boy Advance"
    [nes]="Nintendo Entertainment System"
    [snes]="Super Nintendo"
    [megadrive]="Sega Genesis"
)

# Colours only when printing to a terminal (so piping to a file stays clean)
if [[ -t 1 ]]; then
    BOLD=$'\e[1m'; DIM=$'\e[2m'; CYAN=$'\e[36m'; RESET=$'\e[0m'
else
    BOLD=""; DIM=""; CYAN=""; RESET=""
fi

total=0
systems=0

for dir in "$ROMS_DIR"/*/; do
    console=$(basename "$dir")
    name="${NAMES[$console]:-$console}"

    # Collect ROM filenames, skipping saves, states, metadata and hidden files.
    # Null-separated so names with spaces/brackets are handled safely.
    mapfile -d '' games < <(
        find "$dir" -maxdepth 1 -type f \
            ! -name '.*' ! -name '*.srm' ! -name '*.state*' \
            ! -name '*.xml' ! -name '*.txt' ! -name '*.cfg' \
            -printf '%f\0' | sort -z
    )

    count=${#games[@]}
    (( count == 0 )) && continue   # RetroPie creates lots of empty system folders
    (( total += count, systems++ ))

    # Header: name + count, underlined to match the name's length
    printf '\n%s%s%s %s(%d)%s\n' "$BOLD$CYAN" "$name" "$RESET" "$DIM" "$count" "$RESET"
    printf '%*s\n' "${#name}" '' | tr ' ' '-'

    # Tree-style game list, file extension stripped
    for i in "${!games[@]}"; do
        if (( i == count - 1 )); then branch="└──"; else branch="├──"; fi
        printf '  %s %s\n' "$branch" "${games[$i]%.*}"
    done
done

printf '\n%sTotal: %d games across %d systems%s\n\n' "$BOLD" "$total" "$systems" "$RESET"
