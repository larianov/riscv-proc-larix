#!/usr/bin/env bash
# usage: ./uart.sh /dev/ttyACM0 app.bin 
export LC_ALL=C
[ $# -eq 2 ] || { echo "usage: $0 /dev/ttyACM0 app.bin" >&2; exit 1; }
[ -c "$1" ]  || { echo "error: $1 is not a serial device" >&2; exit 1; }
[ -f "$2" ]  || { echo "error: $2 is not a file" >&2; exit 1; }

size=$(stat -c%s "$2")
(( size % 4 == 0 )) || echo "warning: size $size not multiple of 4, CRC will not match (truncate -s %4 $2)" >&2
n=$(( size / 4 ))
tmo=$(( 3 + size / 11520 ))                        
stty -F "$1" raw -echo 115200                       
exec 3<>"$1"                                        

while IFS= read -r -N1 -t 0.2 -d '' _ <&3; do :; done   

echo "sending $size bytes ($n words)..."
{
  printf '\x55\xaa\x5a\xa5'                          # magic 0xA55AAA55, LE
  printf "$(printf '\\x%02x' $((n&255)) $((n>>8&255)) $((n>>16&255)) $((n>>24&255)))"
  cat "$2"
  gzip -c "$2" | tail -c8 | head -c4                 # CRC32, LE
} >&3

retry=0
end=$(( SECONDS + tmo ))
while (( SECONDS < end )); do
  IFS= read -r -N1 -t 1 -d '' c <&3 || continue
  case "$c" in
    $'\x72') echo "OK: loaded, jumped to 0x80000000"
             echo "--- board output (Ctrl+C to exit) ---"
             exec cat <&3 ;;
    $'\x27') retry=1 ;;
  esac
done

if (( retry )); then
  echo "FAIL: bootloader rejected data (bad magic/CRC), it is waiting again" >&2
else
  echo "FAIL: no answer in ${tmo}s (bootloader not running? TX/RX swapped?)" >&2
fi
exit 1
