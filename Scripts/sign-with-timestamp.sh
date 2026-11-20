#!/bin/sh
set -eu

attempt=1
while :; do
  if output=$(/usr/bin/codesign --timestamp "$@" 2>&1); then
    if [ -n "$output" ]; then printf '%s\n' "$output"; fi
    exit 0
  else
    status=$?
  fi
  printf '%s\n' "$output" >&2
  case "$output" in
    *"A timestamp was expected but was not found"*|*"timestamp service is not available"*) ;;
    *) exit "$status" ;;
  esac
  if [ "$attempt" -ge 4 ]; then exit "$status"; fi
  sleep "$((attempt * 2))"
  attempt=$((attempt + 1))
done
