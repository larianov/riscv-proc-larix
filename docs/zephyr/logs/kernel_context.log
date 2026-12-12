*** Booting Zephyr OS build v4.5.0-6191-gc22f7f2ba5f1 ***
Running TESTSUITE context
===================================================================
START - test_arch_cpu_irqs_are_enabled
 PASS - test_arch_cpu_irqs_are_enabled in 0.001 seconds
===================================================================
START - test_ctx_thread
Testing k_current_get() from an ISR and thread
Testing k_is_in_isr() from an ISR
Testing k_is_in_isr() from a preemptible thread
 PASS - test_ctx_thread in 0.012 seconds
===================================================================
START - test_interrupts
Skipped: tick advances under irq_lock() in tickless mode
 SKIP - test_interrupts in 0.006 seconds
===================================================================
START - test_irq_lock_nested
 PASS - test_irq_lock_nested in 0.001 seconds
===================================================================
START - test_k_can_yield
 PASS - test_k_can_yield in 0.001 seconds
===================================================================
TESTSUITE context succeeded
Running TESTSUITE context_cpu_idle
===================================================================
START - test_cpu_idle

    Assertion failed at WEST_TOPDIR/zephyr/tests/kernel/context/src/main.c:275: _test_kernel_cpu_idle: (idle_timer_done is false)
The CPU was waken spuriously too many times (1 > 0)
 FAIL - test_cpu_idle in 0.017 seconds
===================================================================
START - test_cpu_idle_atomic

    Assertion failed at WEST_TOPDIR/zephyr/tests/kernel/context/src/main.c:275: _test_kernel_cpu_idle: (idle_timer_done is false)
The CPU was waken spuriously too many times (1 > 0)
 FAIL - test_cpu_idle_atomic in 0.017 seconds
===================================================================
TESTSUITE context_cpu_idle failed.
Running TESTSUITE context_one_cpu
===================================================================
START - test_busy_wait
 PASS - test_busy_wait in 0.041 seconds
===================================================================
START - test_ctx_coop_thread
 PASS - test_ctx_coop_thread in 0.001 seconds
===================================================================
START - test_k_sleep
Testing k_thread_create() without cancellation
 thread (q order: 2, t/o: 500) is running
 got thread (q order: 2, t/o: 500) as expected
 thread (q order: 3, t/o: 750) is running
 got thread (q order: 3, t/o: 750) as expected
 thread (q order: 0, t/o: 1000) is running
 got thread (q order: 0, t/o: 1000) as expected
 thread (q order: 6, t/o: 1250) is running
 got thread (q order: 6, t/o: 1250) as expected
 thread (q order: 1, t/o: 1500) is running
 got thread (q order: 1, t/o: 1500) as expected
 thread (q order: 4, t/o: 1750) is running
 got thread (q order: 4, t/o: 1750) as expected
 thread (q order: 5, t/o: 2000) is running
 got thread (q order: 5, t/o: 2000) as expected
Testing k_thread_create() with cancellations
 cancelling [q order: 0, t/o: 1000, t/o order: 0]
 thread (q order: 3, t/o: 750) is running
 got (q order: 3, t/o: 750, t/o order 1) as expected
 thread (q order: 0, t/o: 1000) is running
 got (q order: 0, t/o: 1000, t/o order 2) as expected
 cancelling [q order: 3, t/o: 750, t/o order: 3]
 cancelling [q order: 4, t/o: 1750, t/o order: 4]
 thread (q order: 4, t/o: 1750) is running
 got (q order: 4, t/o: 1750, t/o order 5) as expected
 cancelling [q order: 6, t/o: 1250, t/o order: 6]
 PASS - test_k_sleep in 5.324 seconds
===================================================================
START - test_k_yield
 PASS - test_k_yield in 0.001 seconds
===================================================================
START - test_timer_interrupts
 PASS - test_timer_interrupts in 0.004 seconds
===================================================================
TESTSUITE context_one_cpu succeeded

------ TESTSUITE SUMMARY START ------

SUITE PASS - 100.00% [context]: pass = 4, fail = 0, skip = 1, total = 5 duration = 0.021 seconds
 - PASS - [context.test_arch_cpu_irqs_are_enabled] duration = 0.001 seconds
 - PASS - [context.test_ctx_thread] duration = 0.012 seconds
 - SKIP - [context.test_interrupts] duration = 0.006 seconds
 - PASS - [context.test_irq_lock_nested] duration = 0.001 seconds
 - PASS - [context.test_k_can_yield] duration = 0.001 seconds

SUITE FAIL -   0.00% [context_cpu_idle]: pass = 0, fail = 2, skip = 0, total = 2 duration = 0.034 seconds
 - FAIL - [context_cpu_idle.test_cpu_idle] duration = 0.017 seconds
 - FAIL - [context_cpu_idle.test_cpu_idle_atomic] duration = 0.017 seconds

SUITE PASS - 100.00% [context_one_cpu]: pass = 5, fail = 0, skip = 0, total = 5 duration = 5.371 seconds
 - PASS - [context_one_cpu.test_busy_wait] duration = 0.041 seconds
 - PASS - [context_one_cpu.test_ctx_coop_thread] duration = 0.001 seconds
 - PASS - [context_one_cpu.test_k_sleep] duration = 5.324 seconds
 - PASS - [context_one_cpu.test_k_yield] duration = 0.001 seconds
 - PASS - [context_one_cpu.test_timer_interrupts] duration = 0.004 seconds

------ TESTSUITE SUMMARY END ------

===================================================================
PROJECT EXECUTION FAILED




exp: wfi is nop
