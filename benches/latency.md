*** Booting Zephyr OS build v4.5.0-6191-gc22f7f2ba5f1 ***
thread.yield.preemptive.ctx.k_to_k       - Context switch via k_yield                         :     127 cycles ,     2540 ns : 
thread.yield.cooperative.ctx.k_to_k      - Context switch via k_yield                         :     127 cycles ,     2540 ns : 
isr.resume.interrupted.thread.kernel     - Return from ISR to interrupted thread              :      51 cycles ,     1039 ns : 
isr.resume.different.thread.kernel       - Return from ISR to another thread                  :      86 cycles ,     1739 ns : 
thread.create.kernel.from.kernel         - Create thread                                      :     279 cycles ,     5599 ns : 
thread.start.kernel.from.kernel          - Start thread                                       :     244 cycles ,     4899 ns : 
thread.suspend.kernel.from.kernel        - Suspend thread                                     :     123 cycles ,     2479 ns : 
thread.resume.kernel.from.kernel         - Resume thread                                      :     160 cycles ,     3219 ns : 
thread.abort.kernel.from.kernel          - Abort thread                                       :     217 cycles ,     4359 ns : 
fifo.put.immediate.kernel                - Add data to FIFO (no ctx switch)                   :      72 cycles ,     1459 ns : 
fifo.get.immediate.kernel                - Get data from FIFO (no ctx switch)                 :      54 cycles ,     1099 ns : 
fifo.put.alloc.immediate.kernel          - Allocate to add data to FIFO (no ctx switch)       :     491 cycles ,     9820 ns : 
fifo.get.free.immediate.kernel           - Free when getting data from FIFO (no ctx switch)   :     402 cycles ,     8040 ns : 
fifo.get.blocking.k_to_k                 - Get data from FIFO (w/ ctx switch)                 :     291 cycles ,     5839 ns : 
fifo.put.wake+ctx.k_to_k                 - Add data to FIFO (w/ ctx switch)                   :     259 cycles ,     5180 ns : 
fifo.get.free.blocking.k_to_k            - Free when getting data from FIFO (w/ ctx switch)   :     292 cycles ,     5840 ns : 
fifo.put.alloc.wake+ctx.k_to_k           - Allocate to add data to FIFO (w/ ctx switch)       :     259 cycles ,     5180 ns : 
lifo.put.immediate.kernel                - Add data to LIFO (no ctx switch)                   :      73 cycles ,     1479 ns : 
lifo.get.immediate.kernel                - Get data from LIFO (no ctx switch)                 :      54 cycles ,     1099 ns : 
lifo.put.alloc.immediate.kernel          - Allocate to add data to LIFO (no ctx switch)       :     492 cycles ,     9840 ns : 
lifo.get.free.immediate.kernel           - Free when getting data from LIFO (no ctx switch)   :     402 cycles ,     8040 ns : 
lifo.get.blocking.k_to_k                 - Get data from LIFO (w/ ctx switch)                 :     291 cycles ,     5839 ns : 
lifo.put.wake+ctx.k_to_k                 - Add data to LIFO (w/ ctx switch)                   :     260 cycles ,     5200 ns : 
lifo.get.free.blocking.k_to_k            - Free when getting data from LIFO (w/ ctx switch)   :     292 cycles ,     5840 ns : 
lifo.put.alloc.wake+ctx.k_to_k           - Allocate to add data to LIFO (w/ ctx switch)       :     260 cycles ,     5200 ns : 
events.post.immediate.kernel             - Post events (nothing wakes)                        :     109 cycles ,     2180 ns : 
events.set.immediate.kernel              - Set events (nothing wakes)                         :     109 cycles ,     2180 ns : 
events.wait.immediate.kernel             - Wait for any events (no ctx switch)                :      81 cycles ,     1620 ns : 
events.wait_all.immediate.kernel         - Wait for all events (no ctx switch)                :      80 cycles ,     1600 ns : 
events.wait.blocking.k_to_k              - Wait for any events (w/ ctx switch)                :     296 cycles ,     5939 ns : 
events.set.wake+ctx.k_to_k               - Set events (w/ ctx switch)                         :     339 cycles ,     6799 ns : 
events.wait_all.blocking.k_to_k          - Wait for all events (w/ ctx switch)                :     328 cycles ,     6560 ns : 
events.post.wake+ctx.k_to_k              - Post events (w/ ctx switch)                        :     367 cycles ,     7340 ns : 
semaphore.give.immediate.kernel          - Give a semaphore (no waiters)                      :      34 cycles ,      680 ns : 
semaphore.take.immediate.kernel          - Take a semaphore (no blocking)                     :      34 cycles ,      680 ns : 
semaphore.take.blocking.k_to_k           - Take a semaphore (context switch)                  :     253 cycles ,     5060 ns : 
semaphore.give.wake+ctx.k_to_k           - Give a semaphore (context switch)                  :     197 cycles ,     3959 ns : 
condvar.wait.blocking.k_to_k             - Wait for a condvar (context switch)                :     357 cycles ,     7140 ns : 
condvar.signal.wake+ctx.k_to_k           - Signal a condvar (context switch)                  :     298 cycles ,     5960 ns : 
stack.push.immediate.kernel              - Add data to k_stack (no ctx switch)                :      38 cycles ,      779 ns : 
stack.pop.immediate.kernel               - Get data from k_stack (no ctx switch)              :      28 cycles ,      579 ns : 
stack.pop.blocking.k_to_k                - Get data from k_stack (w/ ctx switch)              :     289 cycles ,     5799 ns : 
stack.push.wake+ctx.k_to_k               - Add data to k_stack (w/ ctx switch)                :     246 cycles ,     4920 ns : 
mutex.lock.immediate.recursive.kernel    - Lock a mutex                                       :      64 cycles ,     1280 ns : 
mutex.unlock.immediate.recursive.kernel  - Unlock a mutex                                     :      42 cycles ,      841 ns : 
heap.malloc.immediate                    - Average time for heap malloc                       :     380 cycles ,     7600 ns : 
heap.free.immediate                      - Average time for heap free                         :     343 cycles ,     6860 ns : 
===================================================================
PROJECT EXECUTION SUCCESSFUL
