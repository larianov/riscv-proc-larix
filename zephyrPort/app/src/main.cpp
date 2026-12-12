#include "FromSig_to_Uart.hpp"
#include "button_check.hpp"
#include "Time_to_Sig.hpp"
#include "zephyr/kernel.h"
#include "zephyr/drivers/gpio.h"
#include "zephyr/sys/printk.h"
static const gpio_dt_spec led = GPIO_DT_SPEC_GET(DT_ALIAS(led0), gpios);
static const gpio_dt_spec btn = GPIO_DT_SPEC_GET(DT_ALIAS(button0), gpios);

int main(){
    if(gpio_pin_configure_dt(&led, GPIO_OUTPUT_INACTIVE) != 0) return 0;
    if(gpio_pin_configure_dt(&btn, GPIO_INPUT) != 0) return 0;
    ButtonS button_Catcher{btn};
    Time_Signals_Converter tsc{};
    FromSigToUart fsu{};
    while (true) {
        auto butChecked = button_Catcher.CheckButton();
        auto signalmorse = tsc.Update_Signal(butChecked);
        fsu.UpdateAndGiveWord(signalmorse);
        gpio_pin_set_dt(&led, button_Catcher.Button_Now());
    }   
}


