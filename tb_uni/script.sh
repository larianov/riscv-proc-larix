#!/usr/bin/env bash
# usage: ./build.sh prog.s   or   ./build.sh prog.c
# result: hex.hex in the current folder, nothing else is left behind
set -e
src="$1"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

FLAGS="--target=riscv32 -march=rv32i -mabi=ilp32"

if [[ "$src" == *.c ]]; then
    clang $FLAGS -O1 -S "$src" -o "$tmp/prog.s"
    sed -i 's/^\s*ret$/\tbeq\tzero, zero, ./' "$tmp/prog.s"
else
    cp "$src" "$tmp/prog.s"
fi

clang $FLAGS -c "$tmp/prog.s" -o "$tmp/prog.o"
ld.lld --image-base=0 -Ttext=0 "$tmp/prog.o" -o "$tmp/prog.elf" 2>/dev/null
llvm-objcopy -O binary "$tmp/prog.elf" "$tmp/prog.bin"
python3 -c "import struct,sys;d=open(sys.argv[1],'rb').read();print('\n'.join('%08X'%w for w in struct.unpack('<%dI'%(len(d)//4),d)))" "$tmp/prog.bin" > boot.hex

llvm-objdump -d -M no-aliases,numeric "$tmp/prog.elf" | grep -E '^\s+[0-9a-f]+:'