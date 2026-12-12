#include "button_check.hpp"
#include <utility>
ButtonS::ButtonS(const gpio_dt_spec &butn) : btn(butn){
}

Button_Level ButtonS::CheckButton(){
    Button_Level bl{};
    int8_t now_state = gpio_pin_get_dt(&btn);
    if (now_state < 0) {
        while (true) {
            printk("BADGPIO");
        }
    }
    if (previuos_state == 0 && now_state == 1) {
        bl.Time_Of_Pressure = k_uptime_delta(&time_saved_stamp);
        bl.st = Button_States::FIN_PAUSE;
    }
    else if (previuos_state == 1 && now_state == 0) {
        bl.Time_Of_Pressure = k_uptime_delta(&time_saved_stamp);
        bl.st = Button_States::RELEASED;
    }
    else if (previuos_state == 0 && now_state == 0) {
        bl.Time_Of_Pressure = k_uptime_get() - time_saved_stamp;
        bl.st = Button_States::PAUSE;
    }
    previuos_state = now_state;
    return bl;
}

int8_t ButtonS::Button_Now(){
    return gpio_pin_get_dt(&btn);
}