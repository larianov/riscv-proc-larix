#!/usr/bin/env bash
# Builds every Zephyr benchmark that can run on the de10 board (rv32i, one core,
# no PMP/userspace, no FPU, 128 KiB RAM for code + data) into bench/out/<name>/.
#
#   ./build_all.sh                  all images from the list below
#   ./build_all.sh sys_kernel sched only these
#   JOBS=2 ./build_all.sh           ninja jobs per build (default 4)
#
# Variants are the ones in each benchmark's tests.yaml (extra_configs /
# extra_args), so the numbers are comparable with upstream results.
# Runs inside ../shell.nix (same SDK as the normal app build).
#
# Not in the list (impossible on this CPU): ipi_metric, sched_cpu_mask (need
# SMP), sched_userspace and every *.userspace variant (need userspace + PMP),
# pmu (arm64 only), cmsis_dsp (ARM only), psa_crypto (needs the mbedtls module,
# not fetched: the west filter is +picolibc only).
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PORT=$(dirname "$HERE")                    # zephyrPort
if [ -z "${IN_NIX_SHELL:-}" ]; then
    exec nix-shell "$PORT/shell.nix" --run "$(printf '%q ' "$0" "$@")"
fi

B=$PORT/zephyr/tests/benchmarks
OUT=$HERE/out
JOBS=${JOBS:-4}
# thread_metric measures in windows of TM_TEST_DURATION seconds (30 upstream). 10 s here keeps
# the 8 tests at ~40 s each on the board; to compare with published 30 s results, multiply by 3.
TM="-DEXTRA_CFLAGS=-DTM_TEST_DURATION=10"
mkdir -p "$OUT"

# name | source dir | extra cmake args
LIST="
latency_measure            |$B/latency_measure          |
latency_measure_objcore    |$B/latency_measure          |-DCONFIG_OBJ_CORE=y -DCONFIG_OBJ_CORE_STATS=y
sys_kernel                 |$B/sys_kernel               |
app_kernel                 |$B/app_kernel               |
app_kernel_timeslicing     |$B/app_kernel               |-DCONFIG_TIMESLICING=y
tm_basic                   |$B/thread_metric            |-DCONFIG_TM_BASIC=y $TM
tm_cooperative             |$B/thread_metric            |-DCONFIG_TM_COOPERATIVE=y $TM
tm_interrupt               |$B/thread_metric            |-DCONFIG_TM_INTERRUPT=y $TM
tm_interrupt_preemption    |$B/thread_metric            |-DCONFIG_TM_INTERRUPT_PREEMPTION=y $TM
tm_memory_allocation       |$B/thread_metric            |-DCONFIG_TM_MEMORY_ALLOCATION=y $TM
tm_message                 |$B/thread_metric            |-DCONFIG_TM_MESSAGE=y $TM
tm_preemptive              |$B/thread_metric            |-DCONFIG_TM_PREEMPTIVE=y $TM
tm_synchronization         |$B/thread_metric            |-DCONFIG_TM_SYNCHRONIZATION=y $TM
kernel_latency_simple      |$B/kernel_latency           |-DCONFIG_SCHED_SIMPLE=y
kernel_latency_scalable    |$B/kernel_latency           |-DCONFIG_SCHED_SCALABLE=y
kernel_latency_multiq      |$B/kernel_latency           |-DCONFIG_SCHED_MULTIQ=y
sched                      |$B/sched                    |
sched_queues_simple        |$B/sched_queues             |-DCONFIG_SCHED_SIMPLE=y
sched_queues_scalable      |$B/sched_queues             |-DCONFIG_SCHED_SCALABLE=y
sched_queues_multiq        |$B/sched_queues             |-DCONFIG_SCHED_MULTIQ=y
wait_queues_simple         |$B/wait_queues              |-DCONFIG_WAITQ_SIMPLE=y
wait_queues_scalable       |$B/wait_queues              |-DCONFIG_WAITQ_SCALABLE=y
timeout_mgmt               |$B/timeout_mgmt             |
dlist_perf                 |$B/data_structure_perf/dlist_perf |
rbtree_perf                |$B/data_structure_perf/rbtree_perf |
memory_allocators          |$B/memory_allocators        |
swap                       |$B/swap                     |
posix_threads              |$B/posix/threads            |
footprints                 |$B/footprints               |
footprints_pm              |$B/footprints               |-DCONF_FILE=prj_pm.conf
"

want=" $* "
ok=() bad=()
while IFS='|' read -r name src args; do
    name=$(echo "$name" | xargs); src=$(echo "$src" | xargs)
    args=${args//\$TM/$TM}
    [ -z "$name" ] && continue
    [ $# -gt 0 ] && [[ "$want" != *" $name "* ]] && continue
    log=$OUT/$name.build.log
    printf '%-26s ' "$name"
    # shellcheck disable=SC2086
    if nice -n 19 west build -p always -b de10 -d "$OUT/$name" "$src" -o=-j"$JOBS" -- \
            -DZEPHYR_EXTRA_MODULES="$PORT/riscv-port" $args > "$log" 2>&1; then
        size=$(stat -c %s "$OUT/$name/zephyr/zephyr.bin")
        echo "OK   $size bytes"
        ok+=("$name")
    else
        # the usual reason: does not fit into RAM
        why=$(grep -m1 -E "region .* overflowed|overflowed by|error:" "$log")
        echo "FAIL ${why:-see $log}"
        bad+=("$name")
    fi
done <<< "$LIST"

echo
echo "built: ${#ok[@]}, failed: ${#bad[@]} ${bad[*]}"
