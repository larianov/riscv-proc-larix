#include <stdint.h>
#define Ram_Mem_Addr 0x80000000
#define UART_MEM_ADDR 0x10000000
#define UART_STATUS   0x10000004
#define UART_START_TRANSMISSION 0x00000027
#define UART_TRANSMISSION_DEF   0xA55AAA55
#define UART_END_TRANSMISSION   0x00000072
#define POLINOME_CRC            0xEDB88320

static void uart_putc(uint8_t byte){
    volatile uint32_t *addr = ((volatile uint32_t *) UART_STATUS);
    while ((*addr & 0x2) != 0) { //uart tx full
        __asm volatile("wfi");
    }
    addr = ((volatile uint32_t *)UART_MEM_ADDR);
    *addr = (uint32_t)byte;
}

static uint32_t uart_getc(){
    volatile uint32_t *addr = ((volatile uint32_t *) UART_STATUS);
    while ((*addr & 0x1) != 0) { //uart fifo empty
        __asm volatile("wfi");
    }
    addr = ((volatile  uint32_t *) UART_MEM_ADDR);
    return *addr;
}


static uint32_t crc32_update(uint32_t crc, uint8_t byte) {
    crc ^= byte;
    for (uint8_t k = 0; k < 8; k++) {
        if (crc & 1) {
            crc = (crc >> 1) ^ POLINOME_CRC;
        } else {
            crc = crc >> 1;
        }
    }
    return crc;
}

int main(){
    while (1) {
        uart_putc((uint8_t)UART_START_TRANSMISSION);
        uint32_t MrBRBCRC = 0;
        for (uint8_t i = 0; i < 4; i++) {
            MrBRBCRC |= ((uint8_t) uart_getc()) << i*8;
        }
        if (MrBRBCRC != UART_TRANSMISSION_DEF) {
            continue;
        }
        uint32_t count = 0;
        for (uint8_t i = 0; i < 4; i++) {
            count |= ((uint8_t) uart_getc()) << i*8;
        }
        uint32_t crc = 0xFFFFFFFF;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t num = 0;
            for (uint8_t j = 0; j < 4; j++) {
                uint8_t uartget = uart_getc();
                num |= ((uint8_t) uartget) << j*8;
                crc = crc32_update(crc, uartget);
            }
            *(volatile uint32_t *)(uintptr_t)(Ram_Mem_Addr + (i * 4)) = num;
        }
        uint32_t crcnum = 0;
        crc = ~crc;
        for (uint8_t i = 0; i < 4; i++) {
            crcnum |= ((uint8_t) uart_getc()) << i*8;
        }
        if (crcnum != crc) {
            continue;
        }
        uart_putc(UART_END_TRANSMISSION);
        while ((*((volatile uint32_t*) UART_STATUS) & 0x4) != 0) {
            __asm volatile("wfi");
        }
        __asm volatile("lui x1, 0x80000\n"
            "fence.i\n"
            "jalr x0, 0(x1)\n");
    }
}