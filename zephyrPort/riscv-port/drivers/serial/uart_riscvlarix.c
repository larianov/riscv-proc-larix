#define DT_DRV_COMPAT riscvlarix_uart

#include "zephyr/device.h"
#include "zephyr/drivers/uart.h"
#include "zephyr/sys/sys_io.h"
#include "zephyr/arch/cpu.h"

#define UART_ADDR_RW 0x0
#define UART_ADDR_STATUS 0x4
#define UART_IS_EMPTY (BIT(0))
#define UART_TX_FULL (BIT(1))

struct uart_config_riscv{
    mm_reg_t base;
};

static void poll_out(const struct device *dev, unsigned char c){
    while ((sys_read32(((struct uart_config_riscv *)dev->config)->base + 4) & UART_TX_FULL) != 0) {
        __asm volatile("wfi");
    }
    sys_write32(c, ((struct uart_config_riscv *)dev->config)->base);
}

static int poll_in(const struct device *dev, unsigned char *c){
    if((sys_read32(((struct uart_config_riscv *)dev->config)->base + 4) & UART_IS_EMPTY) != 0) return -1;
    *c = sys_read32(((struct uart_config_riscv *)dev->config)->base);
    return 0;
}

static int initing(const struct device *dev){
    return 0;
}

static DEVICE_API(uart, uart_riscv_api) = {
    .poll_in = poll_in,
    .poll_out = poll_out,
};

#define UART_RISCV_INIT(n)                                              \
    static const struct uart_config_riscv uart_riscv_config_##n = {     \
        .base = DT_INST_REG_ADDR(n),                                    \
    };                                                                  \
    DEVICE_DT_INST_DEFINE(n, initing, NULL, NULL,                       \
                          &uart_riscv_config_##n, PRE_KERNEL_1,         \
                          CONFIG_SERIAL_INIT_PRIORITY, &uart_riscv_api);

DT_INST_FOREACH_STATUS_OKAY(UART_RISCV_INIT)
