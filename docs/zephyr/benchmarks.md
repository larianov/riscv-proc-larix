# Zephyr benchmarks on the RV32I pipeline

Results of the Zephyr benchmarks (`zephyr/tests/benchmarks`) that can run on this CPU, measured on the
board. Raw UART logs: [`logs/`](logs/).

| | |
|---|---|
| Board | `de10` (riscv-port), 50 MHz |
| CPU | RV32I + Zicsr + Zifencei, no M/A/C, one core, no PMP, no FPU, 128 KiB RAM for code and data |
| Zephyr | v4.5.0-6191-gc22f7f2ba5f1, tickless kernel |
| Toolchain | Zephyr SDK 1.0.1, GCC 14.3, `-Os` (`CONFIG_SIZE_OPTIMIZATIONS`, the Zephyr default) |
| Variants | as in each benchmark's `tests.yaml` (`extra_configs`), see `zephyrPort/bench/build_all.sh` |

**Cycles are CPU clock cycles**: the CLINT `mtime` counts every clock (`Clint.vhd`) and
`CONFIG_SYS_CLOCK_HW_CYCLES_PER_SEC=50000000`, so 1 cycle = 20 ns. Without the M extension every
multiply / divide in the kernel or the benchmark is a libgcc call, which shows up wherever a value is
scaled (timeouts, statistics).

Reproduce (from `zephyrPort/`):

```
bench/build_all.sh                         # builds every image into bench/out/
python bench/run_board.py /dev/ttyACM0     # loads each image via the boot ROM loader, saves logs/
```

## Summary

| What | Result |
|---|---|
| Context switch (`k_yield`, thread to thread) | 127 cycles (2.5 µs) |
| Raw `z_swap` (`swap`) | 74 cycles |
| Return from ISR to the interrupted thread / to another thread | 51 / 86 cycles |
| Timer interrupt, whole round trip (`swap`: `IRQ`) | 1201 cycles |
| Semaphore give / take, no waiter | 34 / 34 cycles |
| Semaphore give that wakes a thread (with switch) | 197 cycles |
| Thread create / start | 279 / 244 cycles |
| `k_heap` alloc / free | 556 / 531 cycles |
| Kernel image (`footprints`: threads, timers, sems, mutexes, heap, workq, libc) | 35 780 B RAM (code 24 KB) |
| Thread-Metric preemptive scheduling (30 s equivalent) | ≈ 7.17 M |

Does not fit or cannot run on this CPU:

| Benchmark | Why |
|---|---|
| `app_kernel` | RAM overflow by 34 132 B (`min_ram: 128` KiB, but here code and data share the 128 KiB) |
| `kernel_latency` (simple / scalable / multiq) | RAM overflow by 12.8 / 16.0 / 13.7 KB (keeps 1024 samples per metric) |
| `ipi_metric`, `sched_cpu_mask` | need SMP |
| `sched_userspace`, all `*.userspace` variants | need userspace (PMP) |
| `pmu`, `cmsis_dsp` | arm64 / ARM only |
| `psa_crypto` | needs the mbedtls module (not fetched) |
| CoreMark | not part of this Zephyr version (no module, no sample) |

`dlist_perf` and `rbtree_perf` ran and passed, but they only check the data structures and print no
timings.

## Kernel latencies (`latency_measure`)

1000 iterations per operation. `objcore` is the same benchmark with `CONFIG_OBJ_CORE=y` and
`CONFIG_OBJ_CORE_STATS=y` (per-object statistics), which adds ~127 cycles to every context switch.
`k_to_k`: kernel thread to kernel thread. Logs: [`latency_measure.log`](logs/latency_measure.log),
[`latency_measure_objcore.log`](logs/latency_measure_objcore.log).

| Metric | Operation | Cycles | Cycles, objcore |
|---|---|---:|---:|
| `thread.yield.preemptive.ctx.k_to_k` | Context switch via k_yield | 127 | 254 |
| `thread.yield.cooperative.ctx.k_to_k` | Context switch via k_yield | 127 | 255 |
| `isr.resume.interrupted.thread.kernel` | Return from ISR to interrupted thread | 51 | 198 |
| `isr.resume.different.thread.kernel` | Return from ISR to another thread | 86 | 215 |
| `thread.create.kernel.from.kernel` | Create thread | 279 | 2286 |
| `thread.start.kernel.from.kernel` | Start thread | 244 | 370 |
| `thread.suspend.kernel.from.kernel` | Suspend thread | 123 | 249 |
| `thread.resume.kernel.from.kernel` | Resume thread | 160 | 286 |
| `thread.abort.kernel.from.kernel` | Abort thread | 217 | 443 |
| `fifo.put.immediate.kernel` | Add data to FIFO (no ctx switch) | 72 | 72 |
| `fifo.get.immediate.kernel` | Get data from FIFO (no ctx switch) | 54 | 54 |
| `fifo.put.alloc.immediate.kernel` | Allocate to add data to FIFO (no ctx switch) | 491 | 491 |
| `fifo.get.free.immediate.kernel` | Free when getting data from FIFO (no ctx switch) | 402 | 2501 |
| `fifo.get.blocking.k_to_k` | Get data from FIFO (w/ ctx switch) | 291 | 417 |
| `fifo.put.wake+ctx.k_to_k` | Add data to FIFO (w/ ctx switch) | 259 | 385 |
| `fifo.get.free.blocking.k_to_k` | Free when getting data from FIFO (w/ ctx switch) | 292 | 418 |
| `fifo.put.alloc.wake+ctx.k_to_k` | Allocate to add data to FIFO (w/ ctx switch) | 259 | 385 |
| `lifo.put.immediate.kernel` | Add data to LIFO (no ctx switch) | 73 | 73 |
| `lifo.get.immediate.kernel` | Get data from LIFO (no ctx switch) | 54 | 54 |
| `lifo.put.alloc.immediate.kernel` | Allocate to add data to LIFO (no ctx switch) | 492 | 492 |
| `lifo.get.free.immediate.kernel` | Free when getting data from LIFO (no ctx switch) | 402 | 2501 |
| `lifo.get.blocking.k_to_k` | Get data from LIFO (w/ ctx switch) | 291 | 417 |
| `lifo.put.wake+ctx.k_to_k` | Add data to LIFO (w/ ctx switch) | 260 | 386 |
| `lifo.get.free.blocking.k_to_k` | Free when getting data from LIFO (w/ ctx switch) | 292 | 418 |
| `lifo.put.alloc.wake+ctx.k_to_k` | Allocate to add data to LIFO (w/ ctx switch) | 260 | 386 |
| `events.post.immediate.kernel` | Post events (nothing wakes) | 109 | 109 |
| `events.set.immediate.kernel` | Set events (nothing wakes) | 109 | 109 |
| `events.wait.immediate.kernel` | Wait for any events (no ctx switch) | 81 | 81 |
| `events.wait_all.immediate.kernel` | Wait for all events (no ctx switch) | 80 | 80 |
| `events.wait.blocking.k_to_k` | Wait for any events (w/ ctx switch) | 296 | 422 |
| `events.set.wake+ctx.k_to_k` | Set events (w/ ctx switch) | 339 | 465 |
| `events.wait_all.blocking.k_to_k` | Wait for all events (w/ ctx switch) | 328 | 454 |
| `events.post.wake+ctx.k_to_k` | Post events (w/ ctx switch) | 367 | 493 |
| `semaphore.give.immediate.kernel` | Give a semaphore (no waiters) | 34 | 34 |
| `semaphore.take.immediate.kernel` | Take a semaphore (no blocking) | 34 | 34 |
| `semaphore.take.blocking.k_to_k` | Take a semaphore (context switch) | 253 | 379 |
| `semaphore.give.wake+ctx.k_to_k` | Give a semaphore (context switch) | 197 | 323 |
| `condvar.wait.blocking.k_to_k` | Wait for a condvar (context switch) | 357 | 483 |
| `condvar.signal.wake+ctx.k_to_k` | Signal a condvar (context switch) | 298 | 424 |
| `stack.push.immediate.kernel` | Add data to k_stack (no ctx switch) | 38 | 38 |
| `stack.pop.immediate.kernel` | Get data from k_stack (no ctx switch) | 28 | 28 |
| `stack.pop.blocking.k_to_k` | Get data from k_stack (w/ ctx switch) | 289 | 415 |
| `stack.push.wake+ctx.k_to_k` | Add data to k_stack (w/ ctx switch) | 246 | 372 |
| `mutex.lock.immediate.recursive.kernel` | Lock a mutex | 64 | 64 |
| `mutex.unlock.immediate.recursive.kernel` | Unlock a mutex | 42 | 42 |
| `heap.malloc.immediate` | Average time for heap malloc | 380 | 380 |
| `heap.free.immediate` | Average time for heap free | 343 | 2443 |

## Context switch and interrupts (`swap`)

8192 samples each, [`swap.log`](logs/swap.log).

| Test | Average, cycles | Std dev |
|---|---:|---:|
| `SWAP`: raw `z_swap()` from one thread to the other | 74 | 0.0 |
| `IRQ`: unlock IRQs with a pending timer interrupt until back in the thread (whole trap + timer ISR) | 1201 | 6.3 |
| `IRQ_P`: the same, but the ISR wakes a higher-priority thread (preemption) | 1239 | 6.5 |

## Kernel object API (`sys_kernel`)

Each test case is repeated 10 times, average for one iteration (two threads passing data back and
forth, so each iteration has several context switches). [`sys_kernel.log`](logs/sys_kernel.log).

| Test case | ns | cycles |
|---|---:|---:|
| Semaphore #1 (`take(K_FOREVER)` / `give`) | 26 124 | 1306 |
| Semaphore #2 (`take(K_NO_WAIT)` / `yield` / `give`) | 22 276 | 1114 |
| Semaphore #3 (two gives, two takes) | 23 516 | 1176 |
| LIFO #1 / #2 / #3 | 28 018 / 25 112 / 26 086 | 1401 / 1256 / 1304 |
| FIFO #1 / #2 / #3 | 28 030 / 25 124 / 29 004 | 1402 / 1256 / 1450 |
| Stack #1 / #2 / #3 | 27 804 / 24 066 / 24 928 | 1390 / 1203 / 1246 |
| malloc #1 / #2 | 7 352 / 6 604 | 368 / 330 |
| Memslab #1 / #2 | 954 / 866 | 48 / 43 |

## Thread-Metric (`thread_metric`)

Counts how many operations the RTOS completes in a fixed window. Upstream the window is 30 s; here it
is **10 s** (`-DTM_TEST_DURATION=10` in `build_all.sh`) to keep the board run short. The counts are
stable to <0.1 % between windows, so the 30 s column (×3) is comparable with published 30 s results.
Third window shown; logs `logs/tm_*.log`.

| Test | per 10 s | ≈ per 30 s |
|---|---:|---:|
| Basic single thread processing | 40 679 | 122 037 |
| Cooperative scheduling | 3 938 750 | 11 816 250 |
| Preemptive scheduling | 2 388 430 | 7 165 290 |
| Interrupt processing | 2 451 675 | 7 355 025 |
| Interrupt preemption processing | 1 253 368 | 3 760 104 |
| Message processing | 2 141 972 | 6 425 916 |
| Synchronization processing | 6 495 008 | 19 485 024 |
| Memory allocation | 5 001 547 | 15 004 641 |

## Memory allocators (`memory_allocators`)

1000 samples each, mean in cycles (std dev 0 for all). [`memory_allocators.log`](logs/memory_allocators.log).

| Allocator | alloc | free | realloc |
|---|---:|---:|---:|
| `k_mem_slab` | 127 | 114 | – |
| `sys_mem_blocks` | 235 | 126 | – |
| `sys_heap` | 450 | 484 | 669 |
| `k_heap` | 556 | 531 | 815 |
| `k_malloc` / `k_free` (128 B, system heap) | 500 | 501 | 699 |

## Scheduler (`sched`)

One cycle of a thread waking a partner and pending on it again, measured in steps over 1010
iterations (steady state shown). [`sched.log`](logs/sched.log).

| unpend | ready | switch | pend | total |
|---:|---:|---:|---:|---:|
| 61 | 1028 | 243 | 1148 | 2480 cycles |

## Ready queue and wait queue implementations

100 threads, average cycles per operation. Simple = sorted list, scalable = red-black tree,
multiq = array of lists per priority. Logs `sched_queues_*.log`, `wait_queues_*.log`.

Ready queue (`sched_queues`):

| Operation | simple | scalable | multiq |
|---|---:|---:|---:|
| Add threads of decreasing priority | 521 | 633 | 87 |
| Remove threads of decreasing priority | 64 | 458 | 106 |
| Add threads of increasing priority | 114 | 562 | 87 |
| Remove threads of increasing priority | 64 | 461 | 106 |

Wait queue (`wait_queues`):

| Operation | simple | scalable |
|---|---:|---:|
| Add threads of decreasing priority | 761 | 717 |
| Remove threads of decreasing priority | 101 | 457 |
| Add threads of increasing priority | 205 | 720 |
| Remove threads of increasing priority | 101 | 462 |

## Timeouts (`timeout_mgmt`)

100 timeouts, average cycles per operation. [`timeout_mgmt.log`](logs/timeout_mgmt.log).

| Operation | cycles |
|---|---:|
| Add timeouts with increasing waits | 1268 |
| Abort timeouts in order of expiration | 605 |
| Add timeouts with decreasing waits | 662 |
| Abort timeouts in reverse expiration order | 69 |
| Add timeouts converging to middle | 771 |
| Abort timeouts diverging from middle | 79 |

## Thread creation (`posix/threads`)

Threads created, run and joined in 5 s. [`posix_threads.log`](logs/posix_threads.log).

| API | threads in 5 s | threads/s |
|---|---:|---:|
| `k_thread` | 66 066 | 13 213 |
| `pthread` | 39 137 | 7 827 |

## Footprint (`footprints`)

From the linker map of the `footprints` image (threads, timers, semaphores, mutexes, heap, work queue,
libc). `pm` adds power management (`prj_pm.conf`).

| Section | default | pm |
|---|---:|---:|
| code (`text` + `exceptions` + start) | 23 888 | 27 872 |
| `rodata` | 2 332 | 2 560 |
| data + iterable sections | 400 | 604 |
| `bss` | 1 676 | 1 732 |
| `noinit` (thread stacks) | 7 476 | 7 476 |
| **RAM used (linker)** | **35 780 B** | **40 260 B** |
