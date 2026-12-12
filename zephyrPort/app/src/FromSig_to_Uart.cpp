#include "FromSig_to_Uart.hpp"
#include "span"
#include <stddef.h>


static constexpr char TABLE[] = "??ETIANMSURWDKGOHVF?L?PJBXCYZQ??54?3???2???????16???????7???8?90";

static char morse_decode(char arr_chars[], size_t len)
{
    unsigned idx = 1;
    for (size_t i = 0; i < len; i++) {
        if (arr_chars[i] == '.') idx = idx << 1;
        else if (arr_chars[i] == '-') idx = (idx << 1) | 1;
        if (idx >= 64) return '?';      
    }
    char c = TABLE[idx];
    return c ? c : '?';
}

void static print_array(std::span<uint8_t> arr_letters, bool NewLine){
    for (const auto &v : arr_letters) {
        printk("%c", v);
    }
    if (NewLine) {
        printk("\n");
    }
}

void FromSigToUart::UpdateAndGiveWord(Time_Signals opt){
    if (letters.size() == letters_count && opt != Time_Signals::END_WORD) {
        RequiresN = true;
        print_array(letters, false);
        letters_count = 0;
    }
    
    if (char_count == 6 && (opt == Time_Signals::DOT || opt == Time_Signals::DASH)) {
        letters[letters_count++] = '?';
        char_count = 0;
        return;
    }

    if (opt == Time_Signals::DASH) {
        buff[char_count++] = '-';
    }
    else if (opt == Time_Signals::DOT) {
        buff[char_count++] = '.';
    }
    else if (opt == Time_Signals::END_LETTER) {
        if(char_count == 0) letters[letters_count++] = '?';   
        else
            letters[letters_count++] = morse_decode(buff, char_count);
        char_count = 0;
    }
    else if (opt == Time_Signals::END_WORD) {
        if (char_count != 0) {
            letters[letters_count++] = morse_decode(buff, char_count);
            char_count = 0;
        }
        if (letters_count != 0) {
            print_array(std::span<uint8_t>{letters}.subspan(0, letters_count), true);
            letters_count = 0;
        }
    }
    else if (opt == Time_Signals::BACKSPACE && letters_count > 0) {
        if (char_count != 0) {
            char_count = 0;
        }
        else {
            letters_count--;
        }
    }
}
