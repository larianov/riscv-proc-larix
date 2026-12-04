#define DT_DRV_COMPAT riscvlarix_gpio

#include "zephyr/device.h"
#include "zephyr/drivers/gpio.h"
#include "zephyr/drivers/gpio/gpio_utils.h"
#include "zephyr/sys/sys_io.h"
#include "zephyr/arch/cpu.h"

#define GPIO_IN     0x00
#define GPIO_OE     0x08
#define GPIO_SET    0x0C
#define GPIO_CLR    0x10
#define GPIO_TOGGLE 0x14

struct gpio_config_riscv {
    struct gpio_driver_config common; 
    mm_reg_t base;
};

struct gpio_data_riscv {
    struct gpio_driver_data common; 
};

#define BASE(dev) (((const struct gpio_config_riscv *)(dev)->config)->base)

static int gpio_riscv_pin_configure(const struct device *dev, gpio_pin_t pin, gpio_flags_t flags){
    if (flags & GPIO_OUTPUT) {
        if (flags & GPIO_OUTPUT_INIT_HIGH) {
            sys_write32(BIT(pin), BASE(dev) + GPIO_SET);
        }
        if (flags & GPIO_OUTPUT_INIT_LOW) {
            sys_write32(BIT(pin), BASE(dev) + GPIO_CLR);
        }
        sys_write32(sys_read32(BASE(dev) + GPIO_OE) | BIT(pin), BASE(dev) + GPIO_OE);
    } else {
        sys_write32(sys_read32(BASE(dev) + GPIO_OE) & ~BIT(pin), BASE(dev) + GPIO_OE);
    }
    return 0;
}

static int gpio_riscv_port_get_raw(const struct device *dev, gpio_port_value_t *value){
    *value = sys_read32(BASE(dev) + GPIO_IN);
    return 0;
}

static int gpio_riscv_port_set_bits_raw(const struct device *dev, gpio_port_pins_t pins){
    sys_write32(pins, BASE(dev) + GPIO_SET);
    return 0;
}

static int gpio_riscv_port_clear_bits_raw(const struct device *dev, gpio_port_pins_t pins){
    sys_write32(pins, BASE(dev) + GPIO_CLR);
    return 0;
}

static int gpio_riscv_port_toggle_bits(const struct device *dev, gpio_port_pins_t pins){
    sys_write32(pins, BASE(dev) + GPIO_TOGGLE);
    return 0;
}

static DEVICE_API(gpio, gpio_riscv_api) = {
    .pin_configure = gpio_riscv_pin_configure,
    .port_get_raw = gpio_riscv_port_get_raw,
    .port_set_bits_raw = gpio_riscv_port_set_bits_raw,
    .port_clear_bits_raw = gpio_riscv_port_clear_bits_raw,
    .port_toggle_bits = gpio_riscv_port_toggle_bits,
};

#define GPIO_RISCV_INIT(n)                                                  \
    static struct gpio_data_riscv gpio_riscv_data_##n;                      \
    static const struct gpio_config_riscv gpio_riscv_config_##n = {         \
        .common = GPIO_COMMON_CONFIG_FROM_DT_INST(n),                       \
        .base = DT_INST_REG_ADDR(n),                                        \
    };                                                                      \
    DEVICE_DT_INST_DEFINE(n, NULL, NULL,                                    \
                          &gpio_riscv_data_##n, &gpio_riscv_config_##n,     \
                          PRE_KERNEL_1, CONFIG_GPIO_INIT_PRIORITY,          \
                          &gpio_riscv_api);

DT_INST_FOREACH_STATUS_OKAY(GPIO_RISCV_INIT)
