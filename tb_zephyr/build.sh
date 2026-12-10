#!/usr/bin/env bash
# Builds the Zephyr image the simulation runs and writes it as hex (one 32-bit word per line,
# the format cpu_zephyr_tb loads into the RAM):
#   tb_zephyr/smoke.hex   from tb_zephyr/smoke (board de10, zephyrPort/riscv-port)
#
# Needs the west workspace in zephyrPort/ (zephyr/ + modules/) and runs inside zephyrPort/shell.nix
# (the same SDK as the board build); CI sets it up the same way (.github/workflows/ci.yml).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PORT=$(dirname "$HERE")/zephyrPort
if [ -z "${IN_NIX_SHELL:-}" ]; then
    exec nix-shell "$PORT/shell.nix" --run "$(printf '%q ' "$0" "$@")"
fi

cd "$PORT"
west build -p always -b de10 -d "$HERE/build/smoke" "$HERE/smoke" -- \
    -DZEPHYR_EXTRA_MODULES="$PORT/riscv-port"

bin=$HERE/build/smoke/zephyr/zephyr.bin
truncate -s %4 "$bin"
od -An -v -tx4 -w4 "$bin" | tr -d ' ' > "$HERE/smoke.hex"
echo "-> tb_zephyr/smoke.hex ($(wc -l < "$HERE/smoke.hex") words)"
