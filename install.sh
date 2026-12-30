#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
USER_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/agnt"
USER_CONFIG="$USER_CONFIG_DIR/config.env"
REPO_CONFIG="$AGNT_DIR/config.env"

if [[ -f "$USER_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$USER_CONFIG"
fi
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
REPO_CONFIG="$AGNT_DIR/config.env"

usage() {
    cat <<EOF
Usage: install.sh [options]

Prepare AGNT in a reusable local container.

Options:
  --interactive
  --check
  --dry-run
  --runtime llama|ollama|openai
  --mode container|auto
  --agnt-dir PATH
  --workspace PATH
  --model PATH
  --ollama-model NAME
  --ollama-models NAME[,NAME...]   comma-separated list of all models to register in VS Code
  --split-inference
  --split-ctx COUNT
  --split-gpu-layers COUNT
  --api-url URL
  --clone-llama
  --update-llama
  --build-llama
  --rebuild-llama
  --install-ollama
  --pull-model
  --replace-runtime
  --container-runtime podman|docker
  --container-image IMAGE
  --container-profile dev-tools|ubuntu26.04|cuda|lightweight
  --standalone-image IMAGE
  --containerfile PATH
  --cuda-base-image IMAGE
  --gpu none|auto|nvidia|amd
  --network NAME
  --pull-image
  --recreate-container
  --start-inference
  --container-smoke
  --no-save
  -h, --help

Examples:
  ./install.sh --runtime llama --mode container --container-runtime podman
  ./install.sh --runtime ollama --mode container --container-runtime podman
  ./install.sh --runtime openai --mode container --api-url http://127.0.0.1:1234/v1/chat/completions

Model downloads require --pull-model for Ollama. llama.cpp GGUF files remain manual.
EOF
}

RUNTIME="${AGNT_RUNTIME:-}"
MODE="${AGNT_MODE:-}"
WORKSPACE="${AGNT_WORKSPACE:-}"
MODEL="${AGNT_MODEL:-}"
OLLAMA_MODEL="${AGNT_OLLAMA_MODEL:-}"
OLLAMA_MODEL_EXPLICIT=0
OLLAMA_MODELS_LIST="${AGNT_OLLAMA_MODELS:-}"
API_URL="${AGNT_API_URL:-}"
API_URL_EXPLICIT=0
JOBS="${AGNT_JOBS:-$(nproc 2>/dev/null || printf '4')}"
CLONE_LLAMA=0
UPDATE_LLAMA=0
BUILD_LLAMA=0
REBUILD_LLAMA=0
INSTALL_OLLAMA=0
PULL_MODEL="${AGNT_PULL_MODEL:-0}"
REPLACE_RUNTIME=0
CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
CONTAINER_IMAGE="${AGNT_CONTAINER_IMAGE:-devcontrol/dev-tools:latest}"
CONTAINER_PROFILE="${AGNT_CONTAINER_PROFILE:-dev-tools}"
CONTAINER_PROFILE_EXPLICIT=0
STANDALONE_IMAGE="${AGNT_STANDALONE_IMAGE:-}"
CONTAINERFILE="${AGNT_CONTAINERFILE:-}"
CUDA_BASE_IMAGE="${AGNT_CUDA_BASE_IMAGE:-}"
GPU="${AGNT_GPU:-auto}"
CONTAINER_NETWORK="${AGNT_NETWORK:-agnt}"
CONTEXT_MESSAGES="${AGNT_CONTEXT_MESSAGES:-80}"
COMPACT_CONTEXT_MESSAGES="${AGNT_COMPACT_CONTEXT_MESSAGES:-40}"
COMPACT_KEEP_MESSAGES="${AGNT_COMPACT_KEEP_MESSAGES:-12}"
APPROVAL_MODE="${AGNT_APPROVAL_MODE:-ask}"
MCP_ALLOW_EXEC="${AGNT_MCP_ALLOW_EXEC:-0}"
AGENT_MODE="${AGNT_AGENT_MODE:-act}"
ALLOW_UNSUPPORTED_TOOLS="${AGNT_ALLOW_UNSUPPORTED_TOOLS:-0}"
SPLIT_INFERENCE="${AGNT_SPLIT_INFERENCE:-0}"
SPLIT_CTX_SIZE="${AGNT_SPLIT_CTX_SIZE:-8192}"
SPLIT_GPU_LAYERS="${AGNT_SPLIT_GPU_LAYERS:-}"
SPLIT_MODEL="${AGNT_OLLAMA_SPLIT_MODEL:-}"
PULL_IMAGE=0
RECREATE_CONTAINER=0
CONTAINER_SMOKE=0
START_INFERENCE="${AGNT_START_INFERENCE:-0}"
CHECK_ONLY=0
DRY_RUN=0
SAVE_CONFIG=1
INTERACTIVE=0

if [[ -f "$REPO_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$REPO_CONFIG"
fi

AGNT_DIR="$SCRIPT_DIR"
REPO_CONFIG="$AGNT_DIR/config.env"
START_INFERENCE="${AGNT_START_INFERENCE:-$START_INFERENCE}"
PULL_MODEL="${AGNT_PULL_MODEL:-$PULL_MODEL}"
CONTAINER_PROFILE="${AGNT_CONTAINER_PROFILE:-$CONTAINER_PROFILE}"
STANDALONE_IMAGE="${AGNT_STANDALONE_IMAGE:-$STANDALONE_IMAGE}"
CONTAINERFILE="${AGNT_CONTAINERFILE:-$CONTAINERFILE}"
CUDA_BASE_IMAGE="${AGNT_CUDA_BASE_IMAGE:-$CUDA_BASE_IMAGE}"

PREVIOUS_RUNTIME="${AGNT_RUNTIME:-}"
PREVIOUS_MODE="${AGNT_MODE:-}"
RUNTIME="${RUNTIME:-${AGNT_RUNTIME:-}}"
MODE="${MODE:-${AGNT_MODE:-}}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --interactive | -i)
            INTERACTIVE=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --runtime)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --runtime requires llama, ollama or openai" >&2
                exit 2
            }
            RUNTIME="$2"
            shift 2
            ;;
        --mode)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --mode requires container or auto" >&2
                exit 2
            }
            MODE="$2"
            shift 2
            ;;
        --agnt-dir)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --agnt-dir requires a path" >&2
                exit 2
            }
            AGNT_DIR="$2"
            shift 2
            ;;
        --workspace)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --workspace requires a path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --model requires a GGUF path or name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        --ollama-model)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --ollama-model requires a model name" >&2
                exit 2
            }
            OLLAMA_MODEL="$2"
            OLLAMA_MODEL_EXPLICIT=1
            shift 2
            ;;
        --ollama-models)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --ollama-models requires a comma-separated list" >&2
                exit 2
            }
            OLLAMA_MODELS_LIST="${2//,/ }"
            shift 2
            ;;
        --api-url)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --api-url requires a URL" >&2
                exit 2
            }
            API_URL="$2"
            API_URL_EXPLICIT=1
            shift 2
            ;;
        --clone-llama)
            CLONE_LLAMA=1
            shift
            ;;
        --update-llama)
            UPDATE_LLAMA=1
            shift
            ;;
        --build-llama)
            BUILD_LLAMA=1
            shift
            ;;
        --rebuild-llama)
            BUILD_LLAMA=1
            REBUILD_LLAMA=1
            shift
            ;;
        --install-ollama)
            INSTALL_OLLAMA=1
            shift
            ;;
        --split-inference)
            SPLIT_INFERENCE=1
            shift
            ;;
        --split-ctx)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --split-ctx requires a token count" >&2
                exit 2
            }
            if [[ ! "$2" =~ ^[0-9]+$ ]] || [[ "$2" -lt 1024 ]]; then
                echo "install.sh: --split-ctx requires an integer of at least 1024" >&2
                exit 2
            fi
            SPLIT_CTX_SIZE="$2"
            shift 2
            ;;
        --split-gpu-layers)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --split-gpu-layers requires a non-negative layer count" >&2
                exit 2
            }
            if [[ ! "$2" =~ ^[0-9]+$ ]]; then
                echo "install.sh: --split-gpu-layers requires a non-negative integer" >&2
                exit 2
            fi
            SPLIT_GPU_LAYERS="$2"
            shift 2
            ;;
        --pull-model)
            PULL_MODEL=1
            shift
            ;;
        --replace-runtime)
            REPLACE_RUNTIME=1
            shift
            ;;
        --container-runtime)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --container-runtime requires podman or docker" >&2
                exit 2
            }
            CONTAINER_RUNTIME="$2"
            shift 2
            ;;
        --container-profile)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --container-profile requires dev-tools, ubuntu26.04, cuda or lightweight" >&2
                exit 2
            }
            CONTAINER_PROFILE="$2"
            CONTAINER_PROFILE_EXPLICIT=1
            shift 2
            ;;
        --standalone-image)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --standalone-image requires an image name" >&2
                exit 2
            }
            STANDALONE_IMAGE="$2"
            shift 2
            ;;
        --containerfile)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --containerfile requires a path" >&2
                exit 2
            }
            CONTAINERFILE="$2"
            shift 2
            ;;
        --cuda-base-image)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --cuda-base-image requires an image name" >&2
                exit 2
            }
            CUDA_BASE_IMAGE="$2"
            shift 2
            ;;
        --gpu)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --gpu requires none, auto, nvidia or amd" >&2
                exit 2
            }
            GPU="$2"
            shift 2
            ;;
        --network)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --network requires a network name" >&2
                exit 2
            }
            CONTAINER_NETWORK="$2"
            shift 2
            ;;
        --container-image)
            [[ $# -ge 2 ]] || {
                echo "install.sh: --container-image requires an image name" >&2
                exit 2
            }
            CONTAINER_IMAGE="$2"
            shift 2
            ;;
        --pull-image)
            PULL_IMAGE=1
            shift
            ;;
        --recreate-container)
            RECREATE_CONTAINER=1
            shift
            ;;
        --start-inference)
            START_INFERENCE=1
            shift
            ;;
        --container-smoke)
            CONTAINER_SMOKE=1
            shift
            ;;
        --no-save)
            SAVE_CONFIG=0
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "install.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

AGNT_DIR="$(cd -- "$AGNT_DIR" 2>/dev/null && pwd -P || printf '%s' "$AGNT_DIR")"
REPO_CONFIG="$AGNT_DIR/config.env"

if [[ -z "$WORKSPACE" ]]; then
    WORKSPACE="$SCRIPT_DIR"
fi

in_container() {
    [[ -f /.dockerenv || -f /run/.containerenv ]]
}

detect_container_runtime() {
    if [[ -n "$CONTAINER_RUNTIME" ]]; then
        command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1 || {
            echo "Container runtime was not found: $CONTAINER_RUNTIME" >&2
            return 1
        }
        printf '%s' "$CONTAINER_RUNTIME"
    elif command -v podman >/dev/null 2>&1; then
        printf 'podman'
    elif command -v docker >/dev/null 2>&1; then
        printf 'docker'
    fi
}

local_image_exists() {
    local engine="$1"
    local image="$2"
    if [[ "$engine" == "podman" ]]; then
        podman image exists "$image" >/dev/null 2>&1
    else
        docker image inspect "$image" >/dev/null 2>&1
    fi
}

if [[ -z "$RUNTIME" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    echo "Select an inference runtime:"
    echo "  1) llama.cpp"
    echo "  2) Ollama"
    echo "  3) Other OpenAI-compatible local endpoint"
    read -r -p "Runtime [1]: " runtime_choice
    case "${runtime_choice:-1}" in
        1)
            RUNTIME="llama"
            ;;
        2)
            RUNTIME="ollama"
            ;;
        3)
            RUNTIME="openai"
            ;;
        *)
            RUNTIME="llama"
            ;;
    esac
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$CONTAINER_PROFILE" == "cuda"
        && -z "$CUDA_BASE_IMAGE"
        && "$INTERACTIVE" == "1"
        && -t 0 ]]; then
    read -r -p "CUDA base image (example: nvidia/cuda:TAG-ubuntu26.04): " cuda_base_choice
    CUDA_BASE_IMAGE="${cuda_base_choice:-}"
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
    case "$CONTAINER_PROFILE" in
        ubuntu26.04)
            STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/ubuntu26.04:latest}"
            ;;
        cuda)
            STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/cuda:latest}"
            ;;
        lightweight)
            STANDALONE_IMAGE="${STANDALONE_IMAGE:-agnt/lightweight:latest}"
            ;;
    esac
fi

RUNTIME="${RUNTIME:-llama}"
case "$RUNTIME" in
    llama | llama.cpp)
        RUNTIME="llama"
        ;;
    ollama)
        ;;
    openai | openai-compatible)
        RUNTIME="openai"
        ;;
    *)
        echo "Unknown runtime: $RUNTIME" >&2
        exit 2
        ;;
esac

# ── GPU and system-RAM resource detection ────────────────────────────────────

_agnt_gpu_name() {
    if command -v nvidia-smi >/dev/null 2>&1 \
        && nvidia-smi --query-gpu=name --format=csv,noheader >/dev/null 2>&1; then
        nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null \
            | head -1 | sed 's/^[[:space:]]*//'
        return 0
    fi
    if command -v lspci >/dev/null 2>&1; then
        lspci 2>/dev/null \
            | grep -Ei 'VGA compatible|3D controller' \
            | sed 's/.*: //' | head -1 || true
        return 0
    fi
    printf 'unknown'
}

_agnt_vram_mib() {
    if command -v nvidia-smi >/dev/null 2>&1 \
        && nvidia-smi --query-gpu=memory.total \
            --format=csv,noheader,nounits >/dev/null 2>&1; then
        nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null \
            | head -1 | tr -d ' '
        return 0
    fi
    printf '0'
}

_agnt_ram_mib() {
    [[ -f /proc/meminfo ]] \
        && awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null \
        || printf '0'
}

# approximate transformer layer count by parameter class
_agnt_model_layers() {
    local param_b="${1:-0}"
    if [[ "$param_b" -le 8 ]]; then
        printf '32'
    elif [[ "$param_b" -le 14 ]]; then
        printf '40'
    elif [[ "$param_b" -le 30 ]]; then
        printf '48'
    elif [[ "$param_b" -le 72 ]]; then
        printf '80'
    else
        printf '96'
    fi
}

# wall-time multiplier for split (GPU+CPU) vs all-in-VRAM inference on this host
# assumes RTX 8GB (~400 GB/s) vs DDR4 dual-channel 16GB (~40 GB/s) → ratio 10
# prints e.g. "3.4" or "1" (fits) or "?" (unknown)
_agnt_split_model_tag() {
    local base="$1"
    if [[ "$base" == *:* ]]; then
        printf '%s:%s-agnt-split' "${base%:*}" "${base##*:}"
    else
        printf '%s:latest-agnt-split' "$base"
    fi
}

_agnt_split_multiplier() {
    local model_name="${1:-}" vram_mib="${2:-0}" param_b=0
    local tag="${model_name##*:}"
    [[ "$tag" =~ ^([0-9]+)[bB] ]] && param_b="${BASH_REMATCH[1]}"
    case "$model_name" in
        devstral | devstral:latest) param_b=24 ;;
        mistral | mistral:latest) param_b=7 ;;
        codestral | codestral:latest) param_b=22 ;;
    esac
    [[ "$param_b" -eq 0 || "$vram_mib" -eq 0 ]] && {
        printf '?'; return 0
    }

    local weight_mib=$((param_b * 650))
    local layers
    layers="$(_agnt_model_layers "$param_b")"
    local layer_mib=$((weight_mib / layers))
    local for_weights=$((vram_mib - 1500)) # 1500 MiB reserved for KV cache
    [[ "$for_weights" -le 0 ]] && {
        printf '?'; return 0
    }

    local gpu_l=$((for_weights / layer_mib))
    [[ "$gpu_l" -ge "$layers" ]] && {
        printf '1'; return 0
    } # already fits
    [[ "$gpu_l" -le 0 ]] && {
        printf '50'; return 0
    } # pure CPU
    local cpu_l=$((layers - gpu_l))
    # multiplier = (gpu_l + cpu_l * bandwidth_ratio) / layers  (*10 for one decimal)
    local num=$(((gpu_l + cpu_l * 10) * 10))
    local mult_x10=$((num / layers))
    printf '%d.%d' "$((mult_x10 / 10))" "$((mult_x10 % 10))"
    return 0
}

# prints one of [fits] [tight] [large] or nothing when size is unknown
_agnt_vram_label() {
    local model_name="${1:-}" vram_mib="${2:-0}" param_b=0
    local tag="${model_name##*:}"
    [[ "$tag" =~ ^([0-9]+)[bB] ]] && param_b="${BASH_REMATCH[1]}"
    case "$model_name" in
        devstral | devstral:latest) param_b=24 ;;
        mistral | mistral:latest) param_b=7 ;;
        codestral | codestral:latest) param_b=22 ;;
    esac
    if [[ "$param_b" -eq 0 || "$vram_mib" -eq 0 ]]; then
        printf ''; return 0
    fi
    local needed=$((param_b * 650))
    local delta=$((vram_mib - needed))
    if [[ "$delta" -ge 1500 ]]; then
        printf ' [fits]'
    elif [[ "$delta" -ge -2000 ]]; then
        printf ' [tight]'
    else
        printf ' [large]'
    fi
    return 0
}

# browse HuggingFace public GGUF catalogue (no credentials required)
hf_search_gguf() {
    local query="${1:-coding}" vram_mib="${2:-0}" limit=12
    command -v jq >/dev/null 2>&1 || {
        echo "jq required." >&2; return 1
    }
    command -v curl >/dev/null 2>&1 || {
        echo "curl required." >&2; return 1
    }
    local enc
    enc="$(jq -rn --arg q "$query" '$q | @uri' 2>/dev/null \
        || printf '%s' "$query" | sed 's/ /%20/g')"
    local url="https://huggingface.co/api/models?search=${enc}&filter=gguf&sort=likes&limit=${limit}"
    printf '\nSearching HuggingFace public API (no credentials needed):\n%s\n\n' "$url"
    local response
    response="$(curl -fsS --max-time 20 "$url" 2>/dev/null)" || {
        echo "HuggingFace API unavailable – check network." >&2; return 1
    }
    if ! jq -e 'type == "array" and length > 0' >/dev/null 2>&1 <<<"$response"; then
        echo "No GGUF models found for that query." >&2; return 1
    fi
    printf '%-52s  %6s  %9s  %s\n' "MODEL" "LIKES" "DOWNLOADS" "VRAM"
    printf '%-52s  %6s  %9s  %s\n' "-----" "-----" "---------" "----"
    local model_lines
    model_lines="$(jq -r \
        '.[] | [.id, (.likes // 0 | tostring), (.downloads // 0 | tostring)] | @tsv' \
        <<<"$response" 2>/dev/null)" || true
    while IFS=$'\t' read -r hf_id hf_likes hf_dl; do
        local lbl
        lbl="$(_agnt_vram_label "$hf_id" "$vram_mib")"
        printf '%-52s  %6s  %9s  %s\n' "$hf_id" "$hf_likes" "$hf_dl" "${lbl# }"
    done <<<"$model_lines"
    printf '\nTo use a HuggingFace GGUF in Ollama:\n'
    printf '  ollama run hf.co/OWNER/REPO:filename-without-ext\n'
    return 0
}

# ── Ollama interactive model selection ───────────────────────────────────────

if [[ "$RUNTIME" == "ollama" && "$OLLAMA_MODEL_EXPLICIT" == "0" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    saved_ollama_model="$OLLAMA_MODEL"

    detected_gpu_name="$(_agnt_gpu_name 2>/dev/null || printf 'unknown')"
    detected_vram_mib="$(_agnt_vram_mib 2>/dev/null || printf '0')"
    detected_ram_mib="$(_agnt_ram_mib 2>/dev/null || printf '0')"

    mkdir -p -- "$AGNT_DIR/runtime"
    printf 'detected: %s\ngpu: %s\nvram_mib: %s\nram_mib: %s\n' \
        "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
        "$detected_gpu_name" "$detected_vram_mib" "$detected_ram_mib" \
        >"$AGNT_DIR/runtime/resources.log"

    ollama_models_dir="${AGNT_OLLAMA_MODELS_DIR:-$AGNT_DIR/models/ollama}"
    manifests_root="$ollama_models_dir/models/manifests"
    declare -a downloaded_models=()
    if [[ -d "$manifests_root" ]]; then
        while IFS= read -r -d '' manifest_file; do
            manifest_rel="${manifest_file#*/manifests/}"
            manifest_rel="${manifest_rel#*/}"
            manifest_tag="${manifest_rel##*/}"
            manifest_name="${manifest_rel%/*}"
            manifest_name="${manifest_name#library/}"
            downloaded_models+=("$manifest_name:$manifest_tag")
        done < <(find "$manifests_root" -type f -print0 2>/dev/null | sort -z)
    fi

    declare -a curated_models=(
        "qwen3-coder:30b|strong coding 30B MoE, 3.3B active per token"
        "devstral|Mistral agentic coding 24B, SWE-bench #1 open"
        "qwen3-coder:14b|strong coding 14B – needs CPU offloading on 8 GB VRAM"
        "qwen3-coder:8b|strong coding 8B"
        "qwen2.5-coder:7b|reliable coding 7B, tool-capable"
        "qwen3:8b|general reasoning + tools 8B"
        "llama3.1:8b|general tool-capable 8B"
        "qwen3:4b|lightweight 4B"
    )

    declare -a menu_values=()
    declare -a menu_pull=()
    menu_index=1

    echo
    echo "Select an Ollama model for the VS Code agent."
    if [[ -n "$detected_gpu_name" && "$detected_gpu_name" != "unknown" ]]; then
        printf '  GPU : %s\n' "$detected_gpu_name"
        printf '  VRAM: %s MiB   RAM: %s MiB\n' "$detected_vram_mib" "$detected_ram_mib"
        printf '  (logged to runtime/resources.log)\n'
    else
        printf '  GPU : not detected (nvidia-smi not available on this host)\n'
        printf '  RAM : %s MiB\n' "$detected_ram_mib"
    fi
    echo
    if [[ "$SPLIT_INFERENCE" == "1" ]]; then
        printf '  Split inference: ON  (GPU+CPU layer split, OLLAMA_GPU_OVERHEAD=0)\n'
        printf '  Context window : %s tokens (saves VRAM for model layers)\n' "$SPLIT_CTX_SIZE"
        printf 'Tool-capable coding models  ([fits]=in VRAM  [split ~Nx]=GPU+CPU split, Nx slower):\n'
    else
        printf 'Tool-capable coding models  ([fits]=in VRAM  [tight]=borderline  [large]=needs CPU offload):\n'
        printf '  Tip: add --split-inference to run larger models using GPU+CPU layer split.\n'
    fi

    for curated_entry in "${curated_models[@]}"; do
        curated_name="${curated_entry%%|*}"
        curated_desc="${curated_entry#*|}"
        curated_pull=1
        if [[ ${#downloaded_models[@]} -gt 0 ]] \
            && printf '%s\n' "${downloaded_models[@]}" | grep -Fxq "$curated_name"; then
            curated_pull=0
        fi
        vram_note="$(_agnt_vram_label "$curated_name" "$detected_vram_mib")"
        if [[ "$SPLIT_INFERENCE" == "1" && "$vram_note" != " [fits]" && -n "$vram_note" ]]; then
            _mult="$(_agnt_split_multiplier "$curated_name" "$detected_vram_mib")"
            if [[ "$_mult" == "1" || "$_mult" == "1.0" ]]; then
                vram_note=" [fits]"
            else
                vram_note=" [split ~${_mult}x slower]"
            fi
        fi
        dl_note=""
        [[ "$curated_pull" == "0" ]] && dl_note=" [downloaded]"
        printf '  %d) %-32s%s%s\n     %s\n' \
            "$menu_index" "$curated_name" "$vram_note" "$dl_note" "$curated_desc"
        menu_values+=("$curated_name")
        menu_pull+=("$curated_pull")
        menu_index=$((menu_index + 1))
    done

    if [[ ${#downloaded_models[@]} -gt 0 ]]; then
        echo
        echo "Additional downloaded models in your Ollama store:"
        for downloaded_entry in "${downloaded_models[@]}"; do
            already_listed=0
            for listed in "${menu_values[@]}"; do
                [[ "$listed" == "$downloaded_entry" ]] && {
                    already_listed=1; break
                }
            done
            [[ "$already_listed" == "1" ]] && continue
            vram_note="$(_agnt_vram_label "$downloaded_entry" "$detected_vram_mib")"
            if [[ "$SPLIT_INFERENCE" == "1" && "$vram_note" != " [fits]" && -n "$vram_note" ]]; then
                _mult="$(_agnt_split_multiplier "$downloaded_entry" "$detected_vram_mib")"
                if [[ "$_mult" != "1" && "$_mult" != "1.0" ]]; then
                    vram_note=" [split ~${_mult}x slower]"
                fi
            fi
            printf '  %d) %s%s\n' "$menu_index" "$downloaded_entry" "$vram_note"
            menu_values+=("$downloaded_entry")
            menu_pull+=("0")
            menu_index=$((menu_index + 1))
        done
    fi

    echo
    echo "  h) Browse HuggingFace GGUF models (public API, no credentials needed)"
    echo "  c) Enter a custom model name or tag"
    echo "  a) Add an extra model to also register in VS Code (without changing the runner model)"
    echo "  Enter) Leave blank – use whatever model is in the container store"
    read -r -p "Model [blank]: " ollama_model_choice

    case "$ollama_model_choice" in
        "")
            OLLAMA_MODEL="$saved_ollama_model"
            ;;
        h | H)
            read -r -p "HuggingFace search query [coding gguf]: " hf_query_input
            hf_search_gguf "${hf_query_input:-coding gguf}" "$detected_vram_mib" || true
            echo
            read -r -p "Ollama model name or hf.co/... path (blank to skip): " hf_model_choice
            OLLAMA_MODEL="${hf_model_choice:-}"
            [[ -n "$OLLAMA_MODEL" ]] && PULL_MODEL=1
            ;;
        c | C)
            read -r -p "Custom Ollama model name: " custom_ollama_model
            OLLAMA_MODEL="${custom_ollama_model:-}"
            [[ -n "$OLLAMA_MODEL" ]] && PULL_MODEL=1
            ;;
        a | A)
            read -r -p "Extra model to also register (comma-separated for multiple): " extra_models_input
            if [[ -n "$extra_models_input" ]]; then
                _extra="${extra_models_input//,/ }"
                OLLAMA_MODELS_LIST="${OLLAMA_MODELS_LIST:-${saved_ollama_model}} $_extra"
            fi
            OLLAMA_MODEL="$saved_ollama_model"
            ;;
        *[!0-9]*)
            OLLAMA_MODEL="$ollama_model_choice"
            PULL_MODEL=1
            ;;
        *)
            selection_index=$((ollama_model_choice - 1))
            if [[ $selection_index -ge 0 && $selection_index -lt ${#menu_values[@]} ]]; then
                OLLAMA_MODEL="${menu_values[$selection_index]}"
                if [[ "${menu_pull[$selection_index]}" == "1" ]]; then
                    PULL_MODEL=1
                fi
            fi
            ;;
    esac

    # Update the list to include the selected model
    if [[ -n "$OLLAMA_MODEL" ]]; then
        if [[ -z "$OLLAMA_MODELS_LIST" ]]; then
            OLLAMA_MODELS_LIST="$OLLAMA_MODEL"
        elif ! printf ' %s ' "$OLLAMA_MODELS_LIST" | grep -qF " $OLLAMA_MODEL "; then
            OLLAMA_MODELS_LIST="$OLLAMA_MODELS_LIST $OLLAMA_MODEL"
        fi
    fi
fi

if [[ "$RUNTIME" == "llama" && -z "$MODEL" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    mapfile -d '' llama_model_files < <(
        find "${AGNT_MODELS_DIR:-$AGNT_DIR/models}" -maxdepth 1 -type f -name '*.gguf' -print0 2>/dev/null | sort -z
    )
    if [[ ${#llama_model_files[@]} -gt 0 ]]; then
        echo "Available llama.cpp models:"
        for model_index in "${!llama_model_files[@]}"; do
            printf '  %d) %s\n' "$((model_index + 1))" "$(basename -- "${llama_model_files[$model_index]}")"
        done
        read -r -p "Model [1]: " llama_model_choice
        llama_model_index=$((${llama_model_choice:-1} - 1))
        if [[ $llama_model_index -ge 0 && $llama_model_index -lt ${#llama_model_files[@]} ]]; then
            MODEL="${llama_model_files[$llama_model_index]}"
        fi
    fi
fi

DETECTED_CONTAINER_RUNTIME=""
if [[ -z "$CONTAINER_RUNTIME" ]]; then
    DETECTED_CONTAINER_RUNTIME="$(detect_container_runtime 2>/dev/null || true)"
    CONTAINER_RUNTIME="$DETECTED_CONTAINER_RUNTIME"
fi

if [[ -z "$MODE" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    MODE="container"
fi

if [[ -z "$MODE" ]]; then
    MODE="container"
fi

case "$MODE" in
    container | auto)
        ;;
    *)
        echo "Unsupported installation mode: $MODE" >&2
        echo "AGNT runs inference and agent processes only in containers." >&2
        echo "Use --mode container." >&2
        exit 2
        ;;
esac

if [[ "$MODE" == "auto" ]]; then
    MODE="container"
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$INTERACTIVE" == "1" && -t 0 && "$CONTAINER_PROFILE_EXPLICIT" == "0" ]]; then
    echo "Select a container profile:"
    echo "  1) dev-tools, reuse the existing category image"
    echo "  2) Ubuntu 26.04 standalone"
    echo "  3) CUDA standalone"
    echo "  4) Lightweight Ubuntu 26.04 standalone"
    read -r -p "Container profile [1]: " container_profile_choice
    case "${container_profile_choice:-1}" in
        1)
            CONTAINER_PROFILE="dev-tools"
            ;;
        2)
            CONTAINER_PROFILE="ubuntu26.04"
            ;;
        3)
            CONTAINER_PROFILE="cuda"
            ;;
        4)
            CONTAINER_PROFILE="lightweight"
            ;;
        *)
            CONTAINER_PROFILE="dev-tools"
            ;;
    esac
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$CONTAINER_PROFILE" == "dev-tools" ]] \
    && [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" || "$RUNTIME" == "openai" ]]; then
    START_INFERENCE=1
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$RUNTIME" == "llama" ]]; then
    BUILD_LLAMA=1
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$RUNTIME" == "ollama" ]]; then
    INSTALL_OLLAMA=1
fi

if [[ "$RUNTIME" == "ollama" && "$MODE" == "container" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    read -r -p "Install Ollama inside agnt-host? [Y/n]: " ollama_container_choice
    case "${ollama_container_choice:-Y}" in
        [Yy]*)
            INSTALL_OLLAMA=1
            ;;
        *)
            INSTALL_OLLAMA=0
            ;;
    esac
    if [[ -n "$OLLAMA_MODEL" && "$PULL_MODEL" == "0" ]]; then
        read -r -p "Pull Ollama model now? [y/N]: " ollama_pull_choice
        case "${ollama_pull_choice:-N}" in
            [Yy]*)
                PULL_MODEL=1
                ;;
        esac
    fi
elif [[ "$RUNTIME" == "llama" && "$MODE" == "container" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    read -r -p "Build llama.cpp inside agnt-host? [Y/n]: " llama_build_choice
    case "${llama_build_choice:-Y}" in
        [Yy]*)
            BUILD_LLAMA=1
            CLONE_LLAMA=1
            ;;
        *)
            BUILD_LLAMA=0
            ;;
    esac
fi

if [[ "$INTERACTIVE" == "1" && -t 0
    && (-n "$PREVIOUS_RUNTIME" || -n "$PREVIOUS_MODE")
    && ("$PREVIOUS_RUNTIME" != "$RUNTIME" || "$PREVIOUS_MODE" != "$MODE") ]]; then
    read -r -p "Replace the previous AGNT runtime setup? [Y/n]: " replace_choice
    case "${replace_choice:-Y}" in
        [Yy]*)
            REPLACE_RUNTIME=1
            ;;
    esac
fi

if [[ "$MODE" == "container" || "$MODE" == "both" ]] \
    && [[ "$CONTAINER_PROFILE" == "dev-tools" ]] \
    && [[ -n "$CONTAINER_RUNTIME" ]] \
    && ! local_image_exists "$CONTAINER_RUNTIME" "$CONTAINER_IMAGE"; then
    if [[ "$INTERACTIVE" == "1" && -t 0 && "$DRY_RUN" != "1" ]]; then
        echo "The dev-tools category image is not available locally:"
        echo "  $CONTAINER_IMAGE"
        echo "Create or reuse it with dev-control:"
        echo "  dc contain --base --dev-tools --defaults"
        echo "  dc contain --img --dev-tools"
        echo "Then rerun:"
        echo "  ./install.sh --runtime $RUNTIME --mode container"
        exit 0
    elif [[ "$DRY_RUN" != "1" ]]; then
        echo "The dev-tools category image is not available locally: $CONTAINER_IMAGE" >&2
        echo "Create or reuse it with dev-control:" >&2
        echo "  dc contain --base --dev-tools --defaults" >&2
        echo "  dc contain --img --dev-tools" >&2
        exit 1
    fi
fi

if [[ "$RUNTIME" == "openai" && -z "$API_URL" && "$INTERACTIVE" == "1" && -t 0 ]]; then
    read -r -p "OpenAI-compatible chat-completions URL: " openai_api_choice
    API_URL="${openai_api_choice:-}"
fi

if [[ "$RUNTIME" == "openai" && -z "$API_URL" ]]; then
    echo "install.sh: openai runtime requires --api-url" >&2
    exit 2
fi

if [[ "$RUNTIME" == "llama" ]]; then
    if [[ -z "$API_URL" ]]; then
        API_URL="${LLAMA_API_URL:-http://127.0.0.1:9931/v1/chat/completions}"
    fi
elif [[ "$RUNTIME" == "ollama" ]]; then
    if [[ -z "$API_URL" ]]; then
        API_URL="${AGNT_OLLAMA_API_URL:-http://127.0.0.1:11434/v1/chat/completions}"
    fi
fi

print_status() {
    echo "AGNT directory: $AGNT_DIR"
    echo "Runtime: $RUNTIME"
    echo "Mode: $MODE"
    echo "Workspace: $WORKSPACE"
    echo "API URL: $API_URL"
    if [[ "$RUNTIME" == "llama" ]]; then
        echo "llama.cpp source: $AGNT_DIR/llama.cpp"
        echo "llama-server: $AGNT_DIR/llama.cpp/build/bin/llama-server"
        if [[ -n "$MODEL" ]]; then
            echo "Model: $MODEL"
        fi
    elif [[ "$RUNTIME" == "ollama" ]]; then
        echo "Ollama model: ${OLLAMA_MODEL:-not set}"
    fi
    if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
        echo "Container runtime: ${CONTAINER_RUNTIME:-not found}"
        echo "Container profile: $CONTAINER_PROFILE"
        if [[ "$CONTAINER_PROFILE" == "dev-tools" ]]; then
            echo "Workspace image: $CONTAINER_IMAGE"
        else
            echo "Standalone image: ${STANDALONE_IMAGE:-$CONTAINER_IMAGE}"
        fi
        if [[ "$START_INFERENCE" == "1" ]]; then
            echo "Runner image: $CONTAINER_IMAGE"
        fi
    fi
}

print_status

replace_previous_runtime() {
    if [[ "$REPLACE_RUNTIME" != "1" ]]; then
        return 0
    fi

    echo "Replacing the previous AGNT runtime setup."
    local -a cleanup_args=(--remove-agent-container --remove-inference-containers)

    if [[ "$DRY_RUN" == "1" ]]; then
        cleanup_args+=(--dry-run)
    fi

    "$SCRIPT_DIR/cleanup.sh" "${cleanup_args[@]}"
}

save_configuration() {
    if [[ "$SAVE_CONFIG" != "1" || "$DRY_RUN" == "1" ]]; then
        return 0
    fi

    shell_export_value() {
        local value="$1"
        value="${value//\\/\\\\}"
        value="${value//\"/\\\"}"
        value="${value//\$/\\\$}"
        value="${value//\`/\\\`}"
        printf '"%s"' "$value"
    }

    shell_export() {
        local name="$1"
        local value="$2"
        printf 'export %s=' "$name"
        shell_export_value "$value"
        printf '\n'
    }

    mkdir -p -- "$AGNT_DIR" "$USER_CONFIG_DIR"
    {
        printf 'export AGNT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"\n'
        shell_export AGNT_RUNTIME "$RUNTIME"
        shell_export AGNT_MODE "$MODE"
        printf 'export AGNT_WORKSPACE="$AGNT_DIR"\n'
        shell_export AGNT_API_URL "$API_URL"
        printf 'export AGNT_MODELS_DIR="$AGNT_DIR/models"\n'
        shell_export AGNT_MODEL "$MODEL"
        shell_export AGNT_OLLAMA_MODEL "$OLLAMA_MODEL"
        shell_export AGNT_CONTAINER_RUNTIME "$CONTAINER_RUNTIME"
        shell_export AGNT_CONTAINER_IMAGE "$CONTAINER_IMAGE"
        shell_export AGNT_CONTAINER_PROFILE "$CONTAINER_PROFILE"
        shell_export AGNT_STANDALONE_IMAGE "$STANDALONE_IMAGE"
        shell_export AGNT_CONTAINERFILE "$CONTAINERFILE"
        shell_export AGNT_CUDA_BASE_IMAGE "$CUDA_BASE_IMAGE"
        shell_export AGNT_GPU "$GPU"
        shell_export AGNT_NETWORK "$CONTAINER_NETWORK"
        shell_export AGNT_START_INFERENCE "$START_INFERENCE"
        shell_export AGNT_PULL_MODEL "$PULL_MODEL"
        shell_export AGNT_INSTALL_OLLAMA "$INSTALL_OLLAMA"
        printf 'export AGNT_OLLAMA_MODELS_DIR="$AGNT_DIR/models/ollama"\n'
        printf 'export AGNT_OLLAMA_DOWNLOAD_DIR="$AGNT_DIR/cache/downloads/ollama"\n'
        shell_export AGNT_OLLAMA_VERSION "${AGNT_OLLAMA_VERSION:-}"
        shell_export AGNT_OLLAMA_CHANNEL "${AGNT_OLLAMA_CHANNEL:-stable}"
        shell_export AGNT_CONTEXT_MESSAGES "${CONTEXT_MESSAGES:-80}"
        shell_export AGNT_COMPACT_CONTEXT_MESSAGES "${COMPACT_CONTEXT_MESSAGES:-40}"
        shell_export AGNT_COMPACT_KEEP_MESSAGES "${COMPACT_KEEP_MESSAGES:-12}"
        shell_export AGNT_APPROVAL_MODE "$APPROVAL_MODE"
        shell_export AGNT_MCP_ALLOW_EXEC "$MCP_ALLOW_EXEC"
        shell_export AGNT_AGENT_MODE "$AGENT_MODE"
        shell_export AGNT_ALLOW_UNSUPPORTED_TOOLS "$ALLOW_UNSUPPORTED_TOOLS"
        shell_export AGNT_SPLIT_INFERENCE "$SPLIT_INFERENCE"
        shell_export AGNT_SPLIT_CTX_SIZE "$SPLIT_CTX_SIZE"
        shell_export AGNT_SPLIT_GPU_LAYERS "$SPLIT_GPU_LAYERS"
        SPLIT_MODEL=""
        if [[ "$SPLIT_INFERENCE" == "1" && -n "$OLLAMA_MODEL" ]]; then
            SPLIT_MODEL="$(_agnt_split_model_tag "$OLLAMA_MODEL")"
        fi
        shell_export AGNT_OLLAMA_SPLIT_MODEL "$SPLIT_MODEL"
        _all_models="${OLLAMA_MODELS_LIST:-$OLLAMA_MODEL}"
        if [[ "$SPLIT_INFERENCE" == "1" && -n "$SPLIT_MODEL" ]] \
            && ! printf ' %s ' "$_all_models" | grep -qF " $SPLIT_MODEL "; then
            _all_models="${_all_models:+$_all_models }$SPLIT_MODEL"
        fi
        shell_export AGNT_OLLAMA_MODELS "$_all_models"
    } >"$REPO_CONFIG"

    cp -- "$REPO_CONFIG" "$USER_CONFIG"
}

if [[ "$CHECK_ONLY" == "1" ]]; then
    case "$RUNTIME" in
        llama)
            if [[ -n "$CONTAINER_RUNTIME" ]] \
                && [[ "$CONTAINER_RUNTIME" == "podman" || "$CONTAINER_RUNTIME" == "docker" ]] \
                && "$CONTAINER_RUNTIME" container inspect agnt-host >/dev/null 2>&1; then
                if "$CONTAINER_RUNTIME" exec agnt-host test -x /opt/agnt/llama.cpp/build/bin/llama-server >/dev/null 2>&1 \
                    && "$CONTAINER_RUNTIME" exec agnt-host curl -fsS --max-time 3 http://127.0.0.1:9931/health >/dev/null 2>&1; then
                    echo "llama-server is ready in agnt-host."
                else
                    echo "llama-server is not ready in agnt-host."
                fi
            else
                echo "agnt-host container is not available."
            fi
            ;;
        ollama)
            if [[ -n "$CONTAINER_RUNTIME" ]] \
                && [[ "$CONTAINER_RUNTIME" == "podman" || "$CONTAINER_RUNTIME" == "docker" ]] \
                && "$CONTAINER_RUNTIME" container inspect agnt-host >/dev/null 2>&1; then
                if "$CONTAINER_RUNTIME" exec agnt-host curl -fsS --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
                    echo "Ollama is ready in agnt-host."
                    MODEL_TO_CHECK="${OLLAMA_MODEL:-${AGNT_OLLAMA_MODEL:-}}"
                    if [[ -n "$MODEL_TO_CHECK" ]]; then
                        if SHOW_BODY="$("$CONTAINER_RUNTIME" exec agnt-host curl -fsS --max-time 5 \
                            -H "Content-Type: application/json" \
                            --data-binary "$(jq -nc --arg model "$MODEL_TO_CHECK" '{model:$model}')" \
                            http://127.0.0.1:11434/api/show 2>/dev/null)" \
                            && jq -e '.capabilities | index("tools")' >/dev/null 2>&1 <<<"$SHOW_BODY"; then
                            echo "Ollama model tool calling: advertised ($MODEL_TO_CHECK)"
                        else
                            echo "Ollama model tool calling: not advertised or unavailable ($MODEL_TO_CHECK)" >&2
                            if [[ "${AGNT_ALLOW_UNSUPPORTED_TOOLS:-0}" != "1" ]]; then
                                exit 1
                            fi
                            echo "Unsupported-tools override enabled: continuing."
                        fi
                    fi
                else
                    echo "Ollama is not ready in agnt-host."
                fi
            else
                echo "agnt-host container is not available."
            fi
            ;;
        openai)
            echo "OpenAI-compatible endpoint: $API_URL"
            ;;
    esac
else
    replace_previous_runtime
    if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
        if [[ -z "$CONTAINER_RUNTIME" ]]; then
            echo "No Podman or Docker executable was detected." >&2
            exit 1
        fi

        if [[ "$RUNTIME" == "llama" ]]; then
            if [[ "$DRY_RUN" == "1" ]]; then
                if [[ ! -d "$AGNT_DIR/llama.cpp/.git" ]]; then
                    echo "+ git clone https://github.com/ggml-org/llama.cpp $AGNT_DIR/llama.cpp"
                fi
            elif [[ ! -d "$AGNT_DIR/llama.cpp/.git" ]]; then
                git clone https://github.com/ggml-org/llama.cpp "$AGNT_DIR/llama.cpp"
            elif [[ "$UPDATE_LLAMA" == "1" ]]; then
                git -C "$AGNT_DIR/llama.cpp" pull --ff-only
            fi
        fi

        if [[ "$START_INFERENCE" == "1" ]] \
            && [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" || "$RUNTIME" == "openai" ]]; then
            CONTAINERISE_ARGS=(
                "$RUNTIME"
                --profile "$CONTAINER_PROFILE"
                --container-runtime "$CONTAINER_RUNTIME"
                --container-image "$CONTAINER_IMAGE"
                --workspace "$WORKSPACE"
                --gpu "$GPU"
                --network "$CONTAINER_NETWORK"
            )
            if [[ -n "$STANDALONE_IMAGE" ]]; then
                CONTAINERISE_ARGS+=(--standalone-image "$STANDALONE_IMAGE")
            fi
            if [[ -n "$CONTAINERFILE" ]]; then
                CONTAINERISE_ARGS+=(--containerfile "$CONTAINERFILE")
            fi
            if [[ -n "$CUDA_BASE_IMAGE" ]]; then
                CONTAINERISE_ARGS+=(--cuda-base-image "$CUDA_BASE_IMAGE")
            fi
            if [[ "$RUNTIME" == "openai" ]]; then
                CONTAINERISE_ARGS+=(--api-url "$API_URL")
            fi
            if [[ "$RUNTIME" == "llama" ]]; then
                if [[ -n "$MODEL" ]]; then
                    CONTAINERISE_ARGS+=(--model "$MODEL")
                fi
                if [[ "$BUILD_LLAMA" == "1" || "$REBUILD_LLAMA" == "1" || "$CLONE_LLAMA" == "1" ]]; then
                    CONTAINERISE_ARGS+=(--build-llama)
                fi
            elif [[ "$RUNTIME" == "ollama" ]]; then
                if [[ -n "$OLLAMA_MODEL" ]]; then
                    CONTAINERISE_ARGS+=(--ollama-model "$OLLAMA_MODEL")
                fi
                if [[ "$SPLIT_INFERENCE" == "1" ]]; then
                    CONTAINERISE_ARGS+=(--split-inference --split-ctx "$SPLIT_CTX_SIZE")
                fi
                if [[ -n "$SPLIT_GPU_LAYERS" ]]; then
                    CONTAINERISE_ARGS+=(--split-gpu-layers "$SPLIT_GPU_LAYERS")
                fi
                if [[ "$INSTALL_OLLAMA" == "1" ]]; then
                    CONTAINERISE_ARGS+=(--install-ollama)
                fi
                if [[ "$PULL_MODEL" == "1" ]]; then
                    CONTAINERISE_ARGS+=(--pull-model)
                fi
            fi
            if [[ "$PULL_IMAGE" == "1" ]]; then
                CONTAINERISE_ARGS+=(--pull-image)
            fi
            if [[ "$RECREATE_CONTAINER" == "1" ]]; then
                CONTAINERISE_ARGS+=(--recreate)
                CONTAINERISE_ARGS+=(--rebuild-image)
            fi
            if [[ "$CONTAINER_SMOKE" == "1" ]]; then
                CONTAINERISE_ARGS+=(--smoke)
            fi
            if [[ "$DRY_RUN" == "1" ]]; then
                CONTAINERISE_ARGS+=(--dry-run)
            fi
            "$SCRIPT_DIR/containerise.sh" "${CONTAINERISE_ARGS[@]}"
        fi

    fi
fi

save_configuration

echo
echo "Next:"
if [[ "$MODE" == "container" || "$MODE" == "both" ]]; then
    echo "  Container runner: agnt-host"
    echo "  Container profile: $CONTAINER_PROFILE"
    echo "  Container CLI chat: ./agent.sh --workspace $WORKSPACE"
    if [[ "$RUNTIME" == "llama" ]]; then
        echo "  Endpoint: http://127.0.0.1:9931/v1/chat/completions"
    elif [[ "$RUNTIME" == "ollama" ]]; then
        echo "  Endpoint: http://127.0.0.1:11434/v1/chat/completions"
    else
        echo "  Endpoint: $API_URL"
    fi
else
    echo "  Use container mode: ./install.sh --mode container"
fi
echo "  Run the agent: ./agent.sh --workspace $WORKSPACE"
if [[ "$RUNTIME" == "ollama" ]]; then
    echo
    echo "  Configure VS Code from the host (no AGNT checkout mount required):"
    echo "    ./vscode-host-setup.sh --workspace <project-path> --ollama-extension-only"
fi
