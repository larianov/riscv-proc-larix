#!/bin/sh
# Synthesis check of the whole cpu with ghdl --synth (VHDL-2008, the RTL list of rtl.list).
# Catches what a simulator accepts but hardware does not: inferred latches, several drivers on
# one signal, unsynthesizable code. All synthesis warnings are printed; the check FAILS on an
# error, a latch or a multiple-driver message. Run from anywhere; needs ghdl built with synthesis.
cd "$(dirname "$0")" || exit 1
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
if ! ghdl --help 2>/dev/null | grep -q -- '--synth'; then
    echo "synth_check: this ghdl has no --synth, SKIPPED"
    exit 0
fi
# "-- synthesis translate_off / translate_on" pairs are for Quartus: bootrom.vhd hides its simulation
# declaration of uni_mem (initialised from boot.hex) there and gives Quartus another one through
# "read_comments_as_HDL", which ghdl --synth does not know. Drop the translate pragma lines so ghdl
# synthesizes the code the simulator runs; the files themselves are not changed.
for f in $(grep -v '^#' rtl.list); do
    src="$W/src/rtl/$f.vhd"
    mkdir -p "$(dirname "$src")"
    grep -viE '^[[:space:]]*--[[:space:]]*(synthesis|pragma)[[:space:]]+translate_(off|on)[[:space:]]*$' "../rtl/$f.vhd" > "$src"
    ghdl -a --std=08 --workdir="$W" "$src" > "$W/log" 2>&1 ||
        { echo "synth_check: cannot analyze rtl/$f.vhd"; cat "$W/log"; exit 1; }
done
# the memories read their init files at elaboration: run where cpu.vhd expects them
(cd ../tb_ci_cd && ghdl --synth --std=08 --workdir="$W" cpu > /dev/null 2> "$W/synth.log")
rc=$?
grep -E 'warning|error' "$W/synth.log" | grep -v 'comparing non-numeric vector' | sed "s|^$W/src/||; s|^\.\./||"
if [ $rc -ne 0 ] || grep -qiE 'error|latch|multiple (driver|source)' "$W/synth.log"; then
    echo "synth_check: FAIL"
    exit 1
fi
echo "synth_check: cpu synthesizes (no latch, no multiple drivers)"
