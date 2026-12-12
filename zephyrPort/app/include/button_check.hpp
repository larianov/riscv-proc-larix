#pragma once
#include <cstdint>
#include "zephyr/kernel.h"
#include "zephyr/drivers/gpio.h"
#include "zephyr/sys/printk.h"
enum class Button_States{
    NOTHING,
    RELEASED,
    PAUSE,
    FIN_PAUSE
};
struct Button_Level{
    Button_States st = Button_States::NOTHING;
    uint32_t Time_Of_Pressure = 0;
};


class ButtonS{
private:
    uint8_t previuos_state = 0;
    const gpio_dt_spec &btn;
    int64_t time_saved_stamp = 0;
public:
    ButtonS(const gpio_dt_spec &butn);
    Button_Level CheckButton();
    int8_t Button_Now();
};