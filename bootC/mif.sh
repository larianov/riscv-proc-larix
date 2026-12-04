#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

WORDS=${WORDS:-256}

./build.sh hex

{
    echo "WIDTH=32;"
    echo "DEPTH=$WORDS;"
    echo "ADDRESS_RADIX=HEX;"
    echo "DATA_RADIX=HEX;"
    echo "CONTENT BEGIN"
    i=0
    while read -r w; do
        printf "    %X : %s;\n" "$i" "$w"
        i=$((i + 1))
    done < boot.hex
    if [ "$i" -lt "$WORDS" ]; then
        printf "    [%X..%X] : 00000000;\n" "$i" "$((WORDS - 1))"
    fi
    echo "END;"
} > boot_rom.mif

echo "-> boot_rom.mif"
