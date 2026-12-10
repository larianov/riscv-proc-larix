#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v riscv32-none-elf-gcc >/dev/null; then
    exec nix shell \
        nixpkgs#pkgsCross.riscv32-embedded.buildPackages.gcc \
        nixpkgs#pkgsCross.riscv32-embedded.buildPackages.binutils \
        -c "$0" "$@"
fi

MODE=${1:-both}
BASE=${BASE:-0x1000}
WORDS=${WORDS:-256}
P=riscv32-none-elf

SRC=()
[ -f start.S ] && SRC+=(start.S)
SRC+=($(ls *.c))

$P-gcc -march=rv32i_zicsr_zifencei -mabi=ilp32 -Os -nostdlib -ffreestanding -nostartfiles -fno-reorder-functions -fno-optimize-crc \
    -Wl,-Ttext="$BASE" -Wl,--gc-sections \
    "${SRC[@]}" -o boot.elf

$P-objcopy -O binary boot.elf boot.bin

n=$(( $(stat -c %s boot.bin) / 4 ))
echo "size: $n words from $WORDS"
[ "$n" -le "$WORDS" ] || { echo "ERROR SIZE ROM"; exit 1; }

case "$MODE" in
    hex|both) od -An -v -tx4 -w4 boot.bin | tr -d ' ' > boot.hex; echo "-> boot.hex" ;;
esac
case "$MODE" in
    bin|both) echo "-> boot.bin" ;;
esac
[ "$MODE" = hex ] && rm -f boot.bin || true
