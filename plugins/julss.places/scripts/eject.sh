#!/bin/bash
# Unmounts every mounted partition under a block device and then powers it
# off (or ejects it, for optical media). Usage: eject.sh /dev/sdb
set -uo pipefail

parent="${1:-}"
if [[ -z "$parent" || ! -b "$parent" ]]; then
  echo "usage: eject.sh <block-device>" >&2
  exit 1
fi

status=0

while IFS= read -r line; do
  NAME=""
  MOUNTPOINT=""
  eval "$line"
  if [[ -n "$MOUNTPOINT" ]]; then
    udisksctl unmount -b "$NAME" || status=1
  fi
done < <(lsblk -p -P -o NAME,MOUNTPOINT "$parent" 2>/dev/null)

# Algo sigue en uso: no se apaga el dispositivo.
(( status )) && exit 1

# El lector de tarjetas interno va por USB pero no es extraíble: apagarlo lo
# dejaría desaparecido hasta reiniciar. Con desmontar la tarjeta basta.
usb=$(readlink -f "/sys/class/block/${parent##*/}/device")
while [[ $usb == /sys/?* && ! -f $usb/removable ]]; do usb=${usb%/*}; done
[[ $(cat "$usb/removable" 2>/dev/null) == fixed ]] && exit 0

if ! udisksctl power-off -b "$parent" 2>/dev/null; then
  eject "$parent" 2>/dev/null || status=1
fi

exit "$status"
