#!/usr/bin/env bash
# Description: Set up and launch Odysseus with hardware-aware model selection on macOS and 64-bit Linux.
# Requirements: Bash 3.2+, git, curl, Python 3.11+, jq, llmfit 1.1.21+, Homebrew and mtplx on Apple Silicon or llama.cpp on Linux/Intel Mac
set -euo pipefail

PROGRAM=${0##*/}
readonly PROGRAM
die() { printf '%s: error: %s\n' "$PROGRAM" "$*" >&2; exit 1; }
usage() {
  cat <<'USAGE'
Usage: odysseus.sh [--setup | --help]

No options: launch Odysseus and select a local model with llmfit guidance.
--setup: offer Odysseus/backend installs and an optional clickable Mac app,
         prepare native Linux/Intel Python dependencies, then exit.

Environment:
  ODYSSEUS_DIR       checkout (default: ~/odysseus)
  ODYSSEUS_HOST      web UI bind address (default: 127.0.0.1)
  ODYSSEUS_PORT      web UI port (default: 7860)
  LLAMA_SERVER_BIN   llama-server executable (default: PATH or
                     ~/llama.cpp/build/bin/llama-server)

Model API: http://127.0.0.1:8000/v1. Linux requires a 64-bit OS (aarch64 or
x86_64), Python 3.11+ with venv support, and a C++ compiler/CMake to build
llama.cpp when absent. llmfit estimates fit with 75% RAM and 4096 context;
MTPLX still validates its own compatible packs. Ctrl+C stops this launch.
USAGE
}
ask() {
  local answer
  printf '%s [y/N] ' "$1"
  IFS= read -r answer || return 1
  [[ $answer == [yY] || $answer == [yY][eE][sS] ]]
}
require() { command -v "$1" >/dev/null 2>&1 || die "Required command missing: $1"; }

setup=0
case ${1-} in
  --help|-h) usage; exit 0 ;;
  --setup) setup=1; shift ;;
esac
if (($#)); then usage >&2; exit 2; fi

repo=${ODYSSEUS_DIR-$HOME/odysseus}
[[ -n $repo && $repo == /* && $repo != / ]] || die 'ODYSSEUS_DIR must be an absolute, non-root path.'
os=$(uname -s)
arch=$(uname -m)
mac_arm=0
case "$os/$arch" in
  Darwin/arm64) mac_arm=1 ;;
  Darwin/x86_64)
    if [[ $(sysctl -in sysctl.proc_translated 2>/dev/null || printf 0) == 1 ]]; then
      die 'Open a native ARM64 terminal instead of Rosetta and retry.'
    fi ;;
  Linux/aarch64|Linux/arm64|Linux/x86_64) ;;
  *) die "Unsupported platform: $os/$arch. Raspberry Pi needs a 64-bit OS." ;;
esac
printf 'Platform: %s/%s\n' "$os" "$arch"
export PATH="$HOME/.local/bin:$PATH"
llama_server=${LLAMA_SERVER_BIN:-$(command -v llama-server || printf '%s' "$HOME/llama.cpp/build/bin/llama-server")}
tmpdir=''
app_pid=''

cleanup() {
  local status=$?
  trap - EXIT
  if [[ -n $app_pid ]] && kill -0 "$app_pid" 2>/dev/null; then
    # Children may already have exited; only signal the process started here.
    pkill -TERM -P "$app_pid" 2>/dev/null || :
    kill -TERM "$app_pid" 2>/dev/null || :
    wait "$app_pid" 2>/dev/null || :
  fi
  if [[ -n $tmpdir && -d $tmpdir ]]; then
    rm -rf -- "$tmpdir" || printf 'Could not remove temporary directory: %s\n' "$tmpdir" >&2
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

prepare_native() {
  require python3
  python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' || die 'Python 3.11+ is required.'
  if [[ ! -d $repo/venv ]]; then python3 -m venv "$repo/venv"; fi
  [[ -x $repo/venv/bin/python ]] || die "Incomplete venv at $repo/venv; repair it before retrying."
  (
    cd -- "$repo"
    if [[ -f requirements-bootstrap.txt ]]; then
      ./venv/bin/python -m pip install --require-hashes --only-binary=:all: --no-deps -r requirements-bootstrap.txt
    fi
    ./venv/bin/python -m pip install -r requirements.txt
    ODYSSEUS_SKIP_RUN_HINT=1 ./venv/bin/python setup.py
    touch venv/.odysseus-scripts-ready
  )
}

if ((setup)); then
  require git
  require curl
  if [[ ! -e $repo ]]; then
    if ask "Install Odysseus in $repo?"; then
      git clone https://github.com/odysseus-dev/odysseus.git "$repo"
    fi
  elif [[ ! -f $repo/setup.py ]]; then
    die "Existing directory is not an Odysseus checkout: $repo"
  fi
  if ((mac_arm)) && ! command -v mtplx >/dev/null 2>&1; then
    if ask 'Install mtplx with Homebrew?'; then
      require brew
      brew install youssofal/mtplx/mtplx
    fi
  fi
  if ! command -v llmfit >/dev/null 2>&1 && ask 'Install llmfit for model recommendations?'; then
    if [[ $os == Darwin ]]; then
      require brew
      brew install AlexsJones/llmfit/llmfit
    else
      tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/odysseus.XXXXXXXX")
      curl --fail --location https://llmfit.axjns.dev/install.sh -o "$tmpdir/install-llmfit.sh"
      sh "$tmpdir/install-llmfit.sh" --local
    fi
  fi
  if ! command -v jq >/dev/null 2>&1; then
    printf '%s\n' 'Install jq before model selection: brew install jq (Mac) or sudo apt install jq (Debian/Pi).'
  fi
  if ((!mac_arm)) && [[ ! -x $llama_server ]] && ask 'Build llama.cpp for local CPU model serving?'; then
    require cmake
    require c++
    if [[ ! -e $HOME/llama.cpp ]]; then
      git clone https://github.com/ggml-org/llama.cpp.git "$HOME/llama.cpp"
    fi
    [[ -f $HOME/llama.cpp/CMakeLists.txt ]] || die 'Existing ~/llama.cpp is not a llama.cpp checkout.'
    cmake -S "$HOME/llama.cpp" -B "$HOME/llama.cpp/build" -DCMAKE_BUILD_TYPE=Release
    cmake --build "$HOME/llama.cpp/build" --config Release --target llama-server -j 2
  fi
  if [[ -f $repo/setup.py ]]; then
    if ((mac_arm)); then
      if ask 'Build the clickable Odysseus.app wrapper?'; then
        (cd -- "$repo"; bash ./build-macos-app.sh)
        printf 'App: %s/dist/Odysseus.app (run the terminal launcher once to prepare its Python environment).\n' "$repo"
      fi
    else
      prepare_native
    fi
  fi
  printf 'Setup finished. Launch with: %s\n' "$0"
  exit 0
fi

[[ -f $repo/setup.py ]] || die "Run $0 --setup first."
require curl
require python3
host=${ODYSSEUS_HOST:-127.0.0.1}
port=${ODYSSEUS_PORT:-7860}
[[ $port =~ ^[1-9][0-9]{0,4}$ ]] || die 'ODYSSEUS_PORT must be a positive port number.'
((port <= 65535 && port != 8000)) || die 'ODYSSEUS_PORT must be 1-65535, excluding model API port 8000.'
export ODYSSEUS_HOST="$host" ODYSSEUS_PORT="$port" APP_PORT="$port"
if ((mac_arm)); then
  [[ -f $repo/start-macos.sh ]] || die "Missing $repo/start-macos.sh"
  app_command=(bash ./start-macos.sh)
else
  if [[ ! -f $repo/venv/.odysseus-scripts-ready ]]; then prepare_native; fi
  app_command=(./venv/bin/python -m uvicorn app:app --host "$host" --port "$port")
fi

if curl --fail --silent --max-time 2 http://127.0.0.1:8000/health >/dev/null; then
  printf '%s\n' 'Reusing the model server on port 8000; stop it first to choose another model.'
  cd -- "$repo"
  exec "${app_command[@]}"
fi
if (exec 3<>/dev/tcp/127.0.0.1/8000) 2>/dev/null; then die 'Port 8000 is occupied by an unhealthy server.'; fi
if ((mac_arm)) && ! command -v mtplx >/dev/null 2>&1; then
  printf '%s\n' 'mtplx is not installed; starting Odysseus for use with a remote provider.'
  cd -- "$repo"
  exec "${app_command[@]}"
fi
if ((!mac_arm)) && [[ ! -x $llama_server ]]; then
  die "llama-server is missing; run $0 --setup or set LLAMA_SERVER_BIN."
fi
require llmfit
require jq
require pkill
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/odysseus.XXXXXXXX")
if ((mac_arm)); then
  ram_bytes=$(sysctl -n hw.memsize)
  [[ $ram_bytes =~ ^[1-9][0-9]*$ ]] || die 'Cannot determine physical RAM.'
  export MTPLX_MEMORY_LIMIT_BYTES=$((ram_bytes * 3 / 4))
  export MTPLX_ALLOW_SWAP=0 MTPLX_SYSTEM_MEMORY_GUARD=1 MTPLX_MEMORY_PRESSURE_GUARD=1
  llmfit --no-cluster --ram-percent 75 --max-context 4096 recommend --runtime mlx --min-fit good --limit 20 --json > "$tmpdir/fit.json"
  jq -r '.models[] | "\(.name): \(.best_quant), \(.memory_required_gb) GB, \(.fit_level)"' "$tmpdir/fit.json"
  printf '%s\n' 'These are fit estimates. Choose a compatible pack (including Mini) in mtplx below; generic MLX models are not necessarily MTPLX-compatible.'
  model_command=(mtplx serve --port 8000 --context-window 4096)
else
  llmfit --no-cluster --ram-percent 75 --max-context 4096 recommend --force-runtime llamacpp --min-fit good --limit 10000 --json > "$tmpdir/fit.json"
  # Sort the fitting downloadable set by size so Mini models remain visible.
  jq '[.models[] | select(.runnable != false and (.gguf_sources | length) > 0 and (.best_quant | type) == "string" and (.fit_level == "Good" or .fit_level == "Perfect"))] | sort_by(.memory_required_gb) | .[:30]' "$tmpdir/fit.json" > "$tmpdir/models.json"
  count=$(jq 'length' "$tmpdir/models.json")
  ((count > 0)) || die 'llmfit found no downloadable models with a good fit. Use a remote model server or free more RAM.'
  jq -r 'to_entries[] | "\(.key + 1). \(.value.name) [\(.value.best_quant), \(.value.memory_required_gb) GB, \(.value.fit_level)]"' "$tmpdir/models.json"
  printf 'Select a model [1-%s]: ' "$count"
  IFS= read -r choice || die 'Model selection cancelled.'
  [[ $choice =~ ^[1-9][0-9]?$ ]] || die 'Invalid model selection.'
  ((choice <= count)) || die 'Invalid model selection.'
  model_repo=$(jq -r --argjson index "$((choice - 1))" '.[$index].gguf_sources[0].repo' "$tmpdir/models.json")
  quant=$(jq -r --argjson index "$((choice - 1))" '.[$index].best_quant' "$tmpdir/models.json")
  [[ $model_repo =~ ^[A-Za-z0-9_][A-Za-z0-9_-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*$ && $quant =~ ^[A-Za-z0-9_]+$ ]] || die 'Invalid model repository or quantization from llmfit.'
  model_dir="$HOME/.cache/odysseus-models/$model_repo/$quant"
  llmfit download "$model_repo" --quant "$quant" --output-dir "$model_dir"
  shopt -s nullglob
  models=("$model_dir"/*.gguf)
  # shortcut: require a single GGUF; add shard selection when a target model needs it.
  ((${#models[@]} == 1)) || die "Expected one GGUF in $model_dir; split models must be launched manually."
  model_command=("$llama_server" --model "${models[0]}" --host 127.0.0.1 --port 8000 --ctx-size 4096 --n-gpu-layers 0)
fi

mkdir -p -- "$repo/logs"
printf 'Model API: http://127.0.0.1:8000/v1\nOdysseus: http://%s:%s\nApp log: %s/logs/launcher.log\n' "$host" "$port" "$repo"
(
  until curl --fail --silent --max-time 2 http://127.0.0.1:8000/health >/dev/null; do sleep 1; done
  cd -- "$repo"
  exec "${app_command[@]}"
) >> "$repo/logs/launcher.log" 2>&1 &
app_pid=$!
"${model_command[@]}"
