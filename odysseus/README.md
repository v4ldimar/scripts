# Odysseus

```bash
~/scripts/odysseus/odysseus.sh --setup
~/scripts/odysseus/odysseus.sh
```

The dotfiles `odysseus` command forwards here. On other machines, add this to `~/.bashrc` or `~/.zshrc`:

```bash
odysseus() { "$HOME/scripts/odysseus/odysseus.sh" "$@"; }
```

Setup asks before cloning Odysseus into `~/odysseus` or installing missing backends and llmfit. Existing checkouts are reused without pulling or resetting them.

- Apple Silicon: setup offers mtplx through Homebrew and asks y/n before running `./build-macos-app.sh`. The launcher runs upstream `./start-macos.sh`, which prepares its Python environment. The app is built at `~/odysseus/dist/Odysseus.app`; run the terminal launcher once before using it. The upstream app wrapper starts the web app only, so its model server must already be running.
- 64-bit Linux, including Raspberry Pi OS, and Intel Macs: setup prepares Python dependencies and optionally builds llama.cpp in `~/llama.cpp`. Use Python 3.11+ and a 64-bit OS. Run `--setup` again after updating Odysseus to refresh its Python dependencies.

Prerequisites:

```bash
# Mac (Homebrew must already be installed):
brew install git jq python@3.11

# Debian / 64-bit Raspberry Pi OS Bookworm or newer:
sudo apt update
sudo apt install git curl jq python3 python3-venv python3-dev build-essential cmake libssl-dev
```

On Linux, the optional llmfit installation downloads its official installer to a temporary file and runs it with `--local`, installing into `~/.local/bin`. macOS uses Homebrew. Declining an install leaves the dependency for manual installation; missing commands are reported at launch. See `--help` for checkout, server-path and web-UI settings.

## Model selection

llmfit scores models using 75% of RAM and a 4096-token context budget. On Apple Silicon it displays MLX recommendations before mtplx's own interactive model picker, including Mini packs. Generic MLX recommendations are advisory: they are not necessarily compatible with mtplx. The mtplx engine is capped at 75% of physical RAM with memory guards enabled and the swap override disabled.

On Linux/Intel Mac, select a numbered fitting GGUF model. Downloadable recommendations are sorted smallest first (up to 30); the selected quantization is downloaded and served by llama.cpp on the CPU at 4096 context. Split GGUF files currently require manual launching. Model fit is an estimate, not a guarantee under every workload; CPU inference on a Pi can be slow.

The model backend stays in the current terminal. Once healthy, Odysseus starts in the background at `http://127.0.0.1:7860`. Its logs and initial setup credentials are in `~/odysseus/logs/launcher.log`. Ctrl+C stops this launch. An existing healthy server on port 8000 is reused with its existing settings; stop it first to select another model. Without mtplx on a Mac, Odysseus can launch alone for use with a remote provider.

Configure Odysseus's OpenAI-compatible provider with `http://127.0.0.1:8000/v1` and the model/API key reported by your backend. Both services bind to loopback by default. For a headless Pi, access the UI through `ssh -L 7860:127.0.0.1:7860 user@pi`.

## Checks

```bash
bash -n odysseus/odysseus.sh
shellcheck odysseus/odysseus.sh
bats odysseus/tests/odysseus.bats
```

Tests mock hardware, installers and servers. Actual Pi inference and memory usage require verification on the target hardware.

References: [Odysseus setup](https://github.com/odysseus-dev/odysseus/blob/dev/website/setup.md), [llmfit CLI](https://github.com/AlexsJones/llmfit/blob/main/docs/cli.md), [llama.cpp build](https://github.com/ggml-org/llama.cpp/blob/master/docs/build.md).
