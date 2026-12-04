# SPDX-License-Identifier: Apache-2.0

zephyr_library()

zephyr_library_sources_ifdef(CONFIG_UART_RISCVLARIX drivers/serial/uart_riscvlarix.c)
zephyr_library_sources_ifdef(CONFIG_GPIO_RISCVLARIX drivers/gpio/gpio_riscvlarix.c)
