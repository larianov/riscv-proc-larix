#include "zephyr/kernel.h"
#include "zephyr/drivers/gpio.h"
#include "zephyr/sys/printk.h"


static const struct device *const gpio = DEVICE_DT_GET(DT_NODELABEL(gpio0));
int main(){
    if(!device_is_ready(gpio)) return 0;
    gpio_pin_configure(gpio, 2, GPIO_OUTPUT_INACTIVE);
    while (true) {
        k_msleep(500);
        gpio_port_toggle_bits(gpio, BIT(2));
        printk("Hello world!\n");
    }
    
}


