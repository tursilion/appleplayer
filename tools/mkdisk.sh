#!/bin/sh
# mkdisk.sh out.dsk dos.bin hello.bas player.bin [NAME=file.sbf ...]
# Builds a bootable DOS 3.3 image: blank AppleCommander image, DOS boot
# tracks 0-2 copied in from dos.bin and marked used in the VTOC.
set -e
AC="$(dirname "$0")/ac"
OUT=$1; DOS=$2; HELLO=$3; PLAYER=$4
shift 4
rm -f "$OUT"
"$AC" -dos140 "$OUT"
# boot tracks 0-2
dd if="$DOS" of="$OUT" bs=4096 count=3 conv=notrunc status=none
# VTOC is track 17 sector 0; free-sector bitmaps start at $38, 4 bytes/track
printf '\000\000\000\000\000\000\000\000\000\000\000\000' | \
    dd of="$OUT" bs=1 seek=$((0x11000 + 0x38)) conv=notrunc status=none
"$AC" -bas "$OUT" HELLO < "$HELLO"
"$AC" -p "$OUT" VGMPLAY B 0x0800 < "$PLAYER"
for f in "$@"; do
    "$AC" -p "$OUT" "${f%%=*}" B 0x3800 < "${f#*=}"
done
"$AC" -l "$OUT"
