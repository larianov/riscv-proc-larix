#include "Time_to_Sig.hpp"

Time_Signals Time_Signals_Converter::Update_Signal(Button_Level &bl){
    if (bl.st == Button_States::RELEASED) {
        printk("press: %d\n", (int)bl.Time_Of_Pressure);
    }
    else if (bl.st == Button_States::FIN_PAUSE) {
        printk("pause: %d\n", (int)bl.Time_Of_Pressure);
    }
    Time_Signals ToRet = Time_Signals::NOTHING;
    if (bl.st == Button_States::RELEASED) {
        if (bl.Time_Of_Pressure < 300) {
            ToRet = Time_Signals::DOT;
        }
        else if (bl.Time_Of_Pressure < 1200) {
            ToRet = Time_Signals::DASH;
        }
        else {
            ToRet = Time_Signals::BACKSPACE;
        }
    }
    else if (bl.st == Button_States::FIN_PAUSE) {
        if (Prev_Level.st == Button_States::PAUSE && Prev_Level.Time_Of_Pressure >= 1200) ToRet = Time_Signals::NOTHING;
        else if (bl.Time_Of_Pressure > 500) {
            if (bl.Time_Of_Pressure < 1200) {
                ToRet = Time_Signals::END_LETTER;
            }
            else {
                ToRet = Time_Signals::END_WORD;
            }
        }
    }
    else if (bl.st == Button_States::PAUSE) {
        if (bl.Time_Of_Pressure >= 1200 && Prev_Level.Time_Of_Pressure < 1200) {
            ToRet = Time_Signals::END_WORD;
        }
    }
    Prev_Level = bl;
    return ToRet;
    
}