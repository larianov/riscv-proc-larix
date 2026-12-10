#include <stdint.h>
int main(){
    volatile uint32_t arr[100];
    (*(volatile uint32_t *)0x10001008) = 0xFFFFFFFF;
    for (uint8_t i = 0; i < 100; i++) {
        arr[i] = i*94 - i*4;
    }
    for (uint8_t i = 0; i < 100; i++) {
        if(arr[i] != i*94 - i*4){
            while (1) {
                (*(volatile uint32_t *)0x10001004) = 0xBAD000;
            }
        }
    }
    (*(volatile uint32_t *)0x10001004) = 0X01;
    while (1) {
        __asm volatile("wfi");
    }
}