#include "pico/stdlib.h"

int main() {
    stdio_init_all();
    uart_init(uart0, 115200);
    gpio_set_function(0, GPIO_FUNC_UART);
    gpio_set_function(1, GPIO_FUNC_UART);
    while (true) {
        int c = getchar_timeout_us(0);
        if (c >= 0) uart_putc_raw(uart0, c);
        if (uart_is_readable(uart0)) putchar_raw(uart_getc(uart0));
    }
}