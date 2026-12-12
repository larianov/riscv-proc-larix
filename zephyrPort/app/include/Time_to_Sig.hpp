#pragma once
#include "button_check.hpp"
enum class Time_Signals{
    NOTHING,
    DOT,
    DASH,
    END_LETTER,
    END_WORD,
    BACKSPACE
};

class Time_Signals_Converter{
private:
    Button_Level Prev_Level{};
public:
    Time_Signals Update_Signal(Button_Level &bl);
};