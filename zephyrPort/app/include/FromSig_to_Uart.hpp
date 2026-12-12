#include <array>
#include <cstdint>
#include <optional>
#include "Time_to_Sig.hpp"
#include <span>
static constexpr uint8_t Amm_Letters = 64;
class FromSigToUart{
private:
    std::array<uint8_t, Amm_Letters>letters;
    uint8_t letters_count{};
    bool RequiresN{false};
    char buff[7];
    uint8_t char_count{};
public:
    void UpdateAndGiveWord(Time_Signals opt);
};