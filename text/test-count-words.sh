#!/usr/bin/env bash
# Description: Check word counting from both an argument and standard input.
set -euo pipefail

readonly SCRIPT_DIR=$(cd -- "${BASH_SOURCE[0]%/*}" && pwd)
readonly SCRIPT="$SCRIPT_DIR/count-words.sh"

[[ $("$SCRIPT" $'one two\nthree') == 3 ]]
[[ $(printf 'one two\nthree' | "$SCRIPT") == 3 ]]
