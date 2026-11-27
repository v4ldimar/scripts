#!/usr/bin/env bats
# Description: Exercise platform setup, model selection and cleanup with isolated fake tools.
# Requirements: bats-core, jq, Bash 3.2+
# shellcheck disable=SC2030,SC2031 # Each Bats test intentionally gets its own environment.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../odysseus.sh"
  TEST_HOME="$BATS_TEST_TMPDIR/home with spaces"
  MOCK_BIN="$BATS_TEST_TMPDIR/bin"
  CALLS="$BATS_TEST_TMPDIR/calls"
  export TEST_HOME MOCK_BIN CALLS
  export TEST_OS=Darwin TEST_ARCH=arm64 CURL_MODE=waiting SERVER_MODE=success
  mkdir -p "$TEST_HOME" "$MOCK_BIN" "$TEST_HOME/tmp"
  ln -s "$(command -v jq)" "$MOCK_BIN/jq"
  mock uname <<'MOCK'
case $1 in -s) printf '%s\n' "$TEST_OS";; -m) printf '%s\n' "$TEST_ARCH";; esac
MOCK
  mock sysctl <<'MOCK'
printf '%s\n' 51539607552
MOCK
  mock curl <<'MOCK'
[[ $CURL_MODE == ready ]] && exit 0
if [[ -f "$TEST_HOME/model-started" ]]; then
  printf '%s\n' "$PPID" > "$TEST_HOME/waiter-pid"
  [[ $CURL_MODE == waiting ]] && exit 0
fi
exit 1
MOCK
  mock git <<'MOCK'
printf 'git:%s\n' "$*" >> "$CALLS"
exit 99
MOCK
  mock brew <<'MOCK'
printf 'brew:%s\n' "$*" >> "$CALLS"
exit 99
MOCK
  mock python3 <<'MOCK'
exit 0
MOCK
  mock llmfit <<'MOCK'
printf 'llmfit:%s\n' "$*" >> "$CALLS"
if [[ $1 == download ]]; then
  while (($#)); do
    if [[ $1 == --output-dir ]]; then
      mkdir -p "$2"
      touch "$2/mini.gguf"
      exit 0
    fi
    shift
  done
  exit 1
fi
cat "$TEST_HOME/fit.json"
MOCK
  cat > "$TEST_HOME/fit.json" <<'JSON'
{"models":[{"name":"Mini 1B","best_quant":"Q4_K_M","memory_required_gb":1.5,"fit_level":"Good","runnable":true,"gguf_sources":[{"repo":"example/mini-GGUF"}]}]}
JSON
  mock mtplx <<'MOCK'
printf 'model:%s\n' "$*" >> "$CALLS"
printf 'memory:%s:%s:%s:%s\n' "${MTPLX_MEMORY_LIMIT_BYTES:-}" "${MTPLX_ALLOW_SWAP:-}" "${MTPLX_SYSTEM_MEMORY_GUARD:-}" "${MTPLX_MEMORY_PRESSURE_GUARD:-}" >> "$CALLS"
[[ $SERVER_MODE == fail ]] && exit 7
touch "$TEST_HOME/model-started"
for ((i=0; i<100; i++)); do
  if [[ $SERVER_MODE == term && -f "$TEST_HOME/waiter-pid" ]]; then
    kill -TERM "$PPID"
    exit 0
  fi
  [[ -f "$TEST_HOME/app-started" ]] && exit 0
  /bin/sleep 0.02
done
exit 8
MOCK
  cp "$MOCK_BIN/mtplx" "$MOCK_BIN/llama-server"
}

mock() {
  printf '#!/bin/bash\nset -eu\n' > "$MOCK_BIN/$1"
  cat >> "$MOCK_BIN/$1"
  chmod +x "$MOCK_BIN/$1"
}

checkout() {
  mkdir -p "$TEST_HOME/odysseus/venv/bin"
  touch "$TEST_HOME/odysseus/setup.py" "$TEST_HOME/odysseus/venv/.odysseus-scripts-ready"
  cat > "$TEST_HOME/odysseus/start-macos.sh" <<'MOCK'
printf 'mac-app:%s\n' "$PWD" >> "$CALLS"
touch "$TEST_HOME/app-started"
MOCK
  cat > "$TEST_HOME/odysseus/build-macos-app.sh" <<'MOCK'
printf 'wrapper:%s\n' "$PWD" >> "$CALLS"
MOCK
  cat > "$TEST_HOME/odysseus/venv/bin/python" <<'MOCK'
#!/bin/bash
printf 'native:%s\n' "$*" >> "$CALLS"
if [[ ${2-} == uvicorn ]]; then touch "$TEST_HOME/app-started"; fi
MOCK
  chmod +x "$TEST_HOME/odysseus/venv/bin/python"
}

launch() {
  env HOME="$TEST_HOME" PATH="$MOCK_BIN:/usr/bin:/bin" TMPDIR="$TEST_HOME/tmp" \
    /bin/bash "$SCRIPT" "$@"
}

@test "help succeeds and unknown arguments fail without side effects" {
  run launch --help
  [ "$status" -eq 0 ]
  [[ $output == *Usage:* ]]
  run launch --unknown
  [ "$status" -eq 2 ]
  [ ! -e "$CALLS" ]
}

@test "empty and root checkout paths are rejected" {
  export ODYSSEUS_DIR=''
  run launch
  [ "$status" -eq 1 ]
  [[ $output == *'absolute, non-root path'* ]]
  export ODYSSEUS_DIR=/
  run launch
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "32-bit Raspberry Pi fails before installation" {
  export TEST_OS=Linux TEST_ARCH=armv7l
  run launch --setup
  [ "$status" -eq 1 ]
  [[ $output == *'64-bit OS'* ]]
  [ ! -e "$CALLS" ]
}

@test "declining setup does not clone or install anything" {
  rm "$MOCK_BIN/mtplx" "$MOCK_BIN/llmfit"
  run launch --setup <<'ANSWERS'
n
n
n
ANSWERS
  [ "$status" -eq 0 ]
  [ ! -e "$TEST_HOME/odysseus" ]
  [ ! -e "$CALLS" ]
}

@test "Mac wrapper builds only after yes and handles spaces" {
  checkout
  run launch --setup <<'ANSWERS'
n
ANSWERS
  [ "$status" -eq 0 ]
  [ ! -e "$CALLS" ]
  run launch --setup <<'ANSWERS'
y
ANSWERS
  [ "$status" -eq 0 ]
  grep -F "wrapper:$TEST_HOME/odysseus" "$CALLS"
}

@test "Linux setup prepares Python without offering a Mac wrapper" {
  checkout
  export TEST_OS=Linux TEST_ARCH=aarch64
  run launch --setup
  [ "$status" -eq 0 ]
  [[ $output != *'clickable'* ]]
  grep -F 'native:setup.py' "$CALLS"
  run grep -F 'wrapper:' "$CALLS"
  [ "$status" -eq 1 ]
}

@test "Mac launch retains interactive model choice and applies memory limits" {
  checkout
  run launch
  [ "$status" -eq 0 ]
  grep -F 'llmfit:--no-cluster --ram-percent 75 --max-context 4096 recommend --runtime mlx' "$CALLS"
  grep -F 'model:serve --port 8000 --context-window 4096' "$CALLS"
  grep -F 'memory:38654705664:0:1:1' "$CALLS"
  grep -F "mac-app:$TEST_HOME/odysseus" "$CALLS"
}

@test "Linux selection downloads the chosen quant and serves CPU-only at matching context" {
  checkout
  export TEST_OS=Linux TEST_ARCH=aarch64
  run launch <<'ANSWERS'
1
ANSWERS
  [ "$status" -eq 0 ]
  grep -F -- '--force-runtime llamacpp' "$CALLS"
  grep -F 'download example/mini-GGUF --quant Q4_K_M' "$CALLS"
  grep -F -- '--host 127.0.0.1 --port 8000 --ctx-size 4096 --n-gpu-layers 0' "$CALLS"
  grep -F 'native:-m uvicorn' "$CALLS"
  run grep -F 'mac-app:' "$CALLS"
  [ "$status" -eq 1 ]
}

@test "Linux picker filters unusable models and puts smaller models first" {
  checkout
  export TEST_OS=Linux TEST_ARCH=aarch64
  jq '.models[0] as $mini | .models = [
    ($mini | .name = "Large 8B" | .memory_required_gb = 6 | .gguf_sources[0].repo = "example/large-GGUF"),
    ($mini | .name = "Unavailable" | .memory_required_gb = 0.5 | .runnable = false),
    ($mini | .name = "Unmapped" | .memory_required_gb = 0.8 | .gguf_sources = []),
    $mini
  ]' "$TEST_HOME/fit.json" > "$TEST_HOME/ordered.json"
  mv "$TEST_HOME/ordered.json" "$TEST_HOME/fit.json"
  run launch <<'ANSWERS'
1
ANSWERS
  [ "$status" -eq 0 ]
  [[ $output == *'1. Mini 1B'* && $output == *'2. Large 8B'* ]]
  [[ $output != *Unavailable* && $output != *Unmapped* ]]
  grep -F 'download example/mini-GGUF --quant Q4_K_M' "$CALLS"
}

@test "no suitable models stops before download or serving" {
  checkout
  export TEST_OS=Linux TEST_ARCH=aarch64
  printf '{"models":[]}' > "$TEST_HOME/fit.json"
  run launch
  [ "$status" -eq 1 ]
  [[ $output == *'no downloadable models'* ]]
  run grep -E 'download|^model:' "$CALLS"
  [ "$status" -eq 1 ]
}

@test "invalid model choice stops before download" {
  checkout
  export TEST_OS=Linux TEST_ARCH=aarch64
  run launch <<'ANSWERS'
2
ANSWERS
  [ "$status" -eq 1 ]
  [[ $output == *'Invalid model selection'* ]]
  run grep -F 'download' "$CALLS"
  [ "$status" -eq 1 ]
}

@test "model repository traversal is rejected before download" {
  checkout
  export TEST_OS=Linux TEST_ARCH=aarch64
  jq '.models[0].gguf_sources[0].repo = "example/.."' "$TEST_HOME/fit.json" > "$TEST_HOME/invalid.json"
  mv "$TEST_HOME/invalid.json" "$TEST_HOME/fit.json"
  run launch <<'ANSWERS'
1
ANSWERS
  [ "$status" -eq 1 ]
  [[ $output == *'Invalid model repository'* ]]
  run grep -F 'download' "$CALLS"
  [ "$status" -eq 1 ]
}

@test "model startup failure preserves its status and removes temporary files" {
  checkout
  export SERVER_MODE=fail CURL_MODE=never
  run launch
  [ "$status" -eq 7 ]
  [ ! -e "$TEST_HOME/app-started" ]
  [ -z "$(find "$TEST_HOME/tmp" -mindepth 1 -print)" ]
}

@test "TERM interrupts the launcher and stops its readiness waiter" {
  checkout
  export SERVER_MODE=term CURL_MODE=never
  run launch
  [ "$status" -eq 143 ]
  [ -f "$TEST_HOME/waiter-pid" ]
  run kill -0 "$(cat "$TEST_HOME/waiter-pid")"
  [ "$status" -ne 0 ]
  [ -z "$(find "$TEST_HOME/tmp" -mindepth 1 -print)" ]
}
