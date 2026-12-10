/*
 * Zephyr smoke test for the GHDL simulation of the whole CPU (tb_zephyr/cpu_zephyr_tb.vhd).
 *
 * Short on purpose: every printed character costs ~4340 clock cycles at 115 200 baud, and the
 * simulation runs ~10^5 cycles per second. It exercises what the port relies on and prints one
 * result line, then "SMOKE PASS" or "SMOKE FAIL"; the testbench checks those lines.
 *
 *   pingpong  thread switches through two semaphores (z_swap, ready queue)
 *   timer     a periodic k_timer: CLINT mtimecmp interrupts, the timer ISR, tickless reprogramming
 *   sleep     k_msleep wakes up after at least the requested time (mtime counts)
 *   offload   irq_offload: ecall trap into the ISR context and back
 *   heap      k_malloc / k_free with a pattern written and read back
 *   math      multiply / divide / modulo, 32 and 64 bit: rv32i has no M, so these are libgcc calls
 *
 * Expected values are written from the C semantics, not taken from a run.
 */
#include <zephyr/kernel.h>
#include <zephyr/irq_offload.h>
#include <zephyr/sys/printk.h>
#include <string.h>

#define ROUNDS      200
#define TIMER_US    200
#define TIMER_N     5
#define SLEEP_MS    1

static K_SEM_DEFINE(sem_a, 0, 1);
static K_SEM_DEFINE(sem_b, 0, 1);
static volatile int partner_rounds;

static void partner(void *p1, void *p2, void *p3)
{
	for (int i = 0; i < ROUNDS; i++) {
		k_sem_take(&sem_b, K_FOREVER);
		partner_rounds++;
		k_sem_give(&sem_a);
	}
}
K_THREAD_DEFINE(partner_tid, 1024, partner, NULL, NULL, NULL, 5, 0, 0);

static int pingpong(void)
{
	int n = 0;

	for (int i = 0; i < ROUNDS; i++) {
		k_sem_give(&sem_b);
		if (k_sem_take(&sem_a, K_MSEC(100)) == 0) {
			n++;
		}
	}
	return (n == ROUNDS && partner_rounds == ROUNDS) ? n : -n;
}

static volatile int timer_hits;
static void timer_fn(struct k_timer *t)
{
	if (k_is_in_isr()) {
		timer_hits++;
	}
}
K_TIMER_DEFINE(tmr, timer_fn, NULL);

static int timer(void)
{
	k_timer_start(&tmr, K_USEC(TIMER_US), K_USEC(TIMER_US));
	for (int i = 0; i < 1000 && timer_hits < TIMER_N; i++) {
		k_usleep(TIMER_US);
	}
	k_timer_stop(&tmr);
	return timer_hits;
}

static int sleep_ok(void)
{
	uint32_t t0 = k_cycle_get_32();

	k_msleep(SLEEP_MS);
	uint32_t dt = k_cycle_get_32() - t0;

	return dt >= (uint32_t)(sys_clock_hw_cycles_per_sec() / 1000 * SLEEP_MS);
}

static volatile int offload_in_isr;
static void offload_fn(const void *arg)
{
	offload_in_isr = k_is_in_isr() && arg == (const void *)0x1234;
}

static int offload(void)
{
	irq_offload(offload_fn, (const void *)0x1234);
	return offload_in_isr;
}

static int heap(void)
{
	uint8_t *p = k_malloc(256);

	if (p == NULL) {
		return 0;
	}
	for (int i = 0; i < 256; i++) {
		p[i] = (uint8_t)(i ^ 0x5A);
	}
	int ok = 1;

	for (int i = 0; i < 256; i++) {
		ok &= p[i] == (uint8_t)(i ^ 0x5A);
	}
	k_free(p);
	return ok;
}

static int math(void)
{
	volatile uint32_t a = 123456789u, b = 1000u, c = 46341u, d = 0xDEADBEEFu, e = 97u;
	volatile int32_t s = -7, t = 2;
	volatile uint64_t x = 0x123456789ull, y = 0x1000ull, z = 0xFFFFFFFFFFFFull, w = 12345ull;

	return a / b == 123456u && c * c == 2147488281u && d % e == 40u &&
	       s / t == -3 && s % t == -1 &&
	       x * y == 0x123456789000ull && z / w == 22800727153ull;
}

int main(void)
{
	int pp = pingpong();
	int tm = timer();
	int sl = sleep_ok();
	int of = offload();
	int hp = heap();
	int mt = math();

	printk("smoke: pingpong=%d timer=%d sleep=%d offload=%d heap=%d math=%d\n",
	       pp, tm, sl, of, hp, mt);
	int pass = pp == ROUNDS && tm >= TIMER_N && sl && of && hp && mt;

	printk(pass ? "SMOKE PASS\n" : "SMOKE FAIL\n");
	return 0;
}
