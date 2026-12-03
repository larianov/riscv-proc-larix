#!/bin/sh
# Assemble prog.s into hex.hex (one 32-bit word per line; cpu_periph_tb writes it into the RAM).
# Needs llvm-mc / llvm-objcopy / llvm-readobj (e.g. nix shell nixpkgs#llvm -c ./build.sh).
# hex.hex is committed, so CI does not need LLVM.
set -e
cd "$(dirname "$0")"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
llvm-mc -triple=riscv32 -mattr=-c,-relax -filetype=obj prog.s -o "$W/prog.o"
if llvm-readobj -r "$W/prog.o" | grep -q R_RISCV; then
    echo "prog.s needs relocations (use only local labels and li with constants)"; exit 1
fi
llvm-objcopy -O binary -j .text "$W/prog.o" "$W/prog.bin"
size=$(wc -c < "$W/prog.bin")
[ "$size" -le 65536 ] || { echo "program is $size bytes, the RAM (cpu.vhd: size 16384 words) is 65536"; exit 1; }
od -An -v -tx4 -w4 "$W/prog.bin" | tr -d ' ' | tr 'a-f' 'A-F' > hex.hex
echo "hex.hex: $((size / 4)) words"
