#!/usr/bin/env bash
# Description: Count whitespace-separated words from a text argument or standard input.
# Requirements: Bash, awk
set -euo pipefail

readonly PROGRAM=${0##*/}

if (($# > 1)); then
  printf 'Usage: %s [TEXT]\n' "$PROGRAM" >&2
  exit 2
fi

if (($# == 1)); then
  exec <<< "$1"
fi

awk '{ count += NF } END { printf "%d\n", count }'
