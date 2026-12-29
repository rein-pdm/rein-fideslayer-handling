#!/bin/sh
# Print UTC times in ISO 8601 for GNU and BSD (macOS) date, which differ.
# iso-time.sh ago <seconds>: the time that many seconds before now.
# iso-time.sh epoch <iso>: the epoch seconds of an ISO 8601 UTC time.
case $1 in
  ago)
    e=$(( $(date +%s) - $2 ))
    date -u -r "$e" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$e" +%Y-%m-%dT%H:%M:%SZ ;;
  epoch)
    date -u -j -f %Y-%m-%dT%H:%M:%SZ "$2" +%s 2>/dev/null || date -u -d "$2" +%s ;;
  *) echo "usage: iso-time.sh ago <seconds> | epoch <iso>" >&2; exit 2 ;;
esac
