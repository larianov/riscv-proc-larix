#!/bin/sh
# Zephyr on the whole cpu in GHDL: boots tb_zephyr/smoke.hex (from build.sh) and checks the smoke
# test's UART output (cpu_zephyr_tb.vhd).
#
#   ./run.sh                   G_MAX_CYCLES default (3 M; the smoke test needs ~1.5 M, ~1 min)
#   ./run.sh -gG_MAX_CYCLES=N  other limit
#   WALL=600 ./run.sh          wall-clock limit in seconds (default 900)
#
# PASS only if the exit code is 0, tb_finish printed "TEST PASSED" and there is no "[ERROR]" line.
cd "$(dirname "$0")" || exit 1
[ -f smoke.hex ] || { echo "smoke.hex missing: run tb_zephyr/build.sh first"; exit 1; }
W=work
rm -rf "$W"; mkdir -p "$W"
cp ../tb_ci_cd/boot.hex "$W/"            # boot ROM: jump to 0x8000_0000 (cpu.vhd opens boot.hex)
WALL=${WALL:-900}

cd "$W" || exit 1                        # elaboration already opens boot.hex
for f in $(grep -v '^#' ../../tb_ci_cd/rtl.list); do
    ghdl -a --std=08 --workdir=. "../../rtl/$f.vhd" || exit 1
done
for f in ../../tb_ci_cd/tb_pkg.vhd ../../ip/uart_vhdl/sim/tb/uart_bfm_pkg.vhd ../cpu_zephyr_tb.vhd; do
    ghdl -a --std=08 --workdir=. "$f" || exit 1
done
ghdl -e --std=08 --workdir=. cpu_zephyr_tb > elab.log 2>&1 || { grep -v warning elab.log; exit 1; }

start=$(date +%s)
timeout "$WALL" ghdl -r --std=08 --workdir=. cpu_zephyr_tb --ieee-asserts=disable-at-0 "$@" > run.log 2>&1
rc=$?
grep -E '^\[(INFO|ERROR|XERR|EXPCT|DONE)' run.log | cut -c1-200
end=$(date +%s)
if [ $rc -eq 0 ] && grep -q 'TEST PASSED' run.log && ! grep -q '^\[ERROR\]' run.log; then
    echo "cpu_zephyr_tb PASS ($((end - start)) s)"
else
    echo "cpu_zephyr_tb FAIL (exit $rc, $((end - start)) s), log: tb_zephyr/work/run.log"
    tail -5 run.log
    exit 1
fi
