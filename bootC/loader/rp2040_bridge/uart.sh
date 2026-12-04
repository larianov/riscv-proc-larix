#!/bin/bash
# usage: ./load.sh /dev/ttyACM0 app.bin   (размер файла кратен 4)
stty -F "$1" raw 115200
n=$(( $(stat -c%s "$2") / 4 ))
{
  printf '\x55\xaa\x5a\xa5'                          # magic 0xA55AAA55, LE
  printf "$(printf '\\x%02x' $((n&255)) $((n>>8&255)) $((n>>16&255)) $((n>>24&255)))"
  cat "$2"
  gzip -c "$2" | tail -c8 | head -c4                 # CRC32, LE
} > "$1"
