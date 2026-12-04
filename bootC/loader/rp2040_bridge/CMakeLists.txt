cmake_minimum_required(VERSION 3.13)
set(PROJECT rp2040_bridge)

# PICO_SDK_PATH comes from the nix shell (see ../shell.nix)
set(PICO_BOARD "pico_w")
set(PICO_SDK_FETCH_FROM_GIT off)
include(pico_sdk_import.cmake)

project(${PROJECT} C CXX ASM)
pico_sdk_init()

add_executable(${PROJECT} main.cpp)
target_link_libraries(${PROJECT} pico_stdlib)
pico_add_extra_outputs(${PROJECT})

pico_enable_stdio_usb(${PROJECT} 1)
pico_enable_stdio_uart(${PROJECT} 0)
