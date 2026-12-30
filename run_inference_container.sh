#!/usr/bin/env bash
# HOST-ORCHESTRATION-ONLY: manages the agnt-host inference container.
# All agent work (inference, file ops, compilation) runs inside containers.
# This script uses podman/docker to create, start, configure, and check the agnt-host container. It does not perform any agent-level work itself.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGNT_DIR="${AGNT_DIR:-$SCRIPT_DIR}"
USER_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/agnt/config.env"
REPO_CONFIG="$AGNT_DIR/config.env"
LEGACY_OLLAMA_DOWNLOAD_DIR="${AGNT_LEGACY_OLLAMA_DOWNLOAD_DIR:-${AGNT_OLLAMA_DOWNLOAD_DIR:-}}"

if [[ -f "$USER_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$USER_CONFIG"
    if [[ -z "$LEGACY_OLLAMA_DOWNLOAD_DIR" ]]; then
        LEGACY_OLLAMA_DOWNLOAD_DIR="${AGNT_OLLAMA_DOWNLOAD_DIR:-}"
    fi
fi
AGNT_DIR="$SCRIPT_DIR"
REPO_CONFIG="$AGNT_DIR/config.env"
if [[ -f "$REPO_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$REPO_CONFIG"
fi
AGNT_DIR="$SCRIPT_DIR"

MODELS_DIR="${AGNT_MODELS_DIR:-$AGNT_DIR/models}"
CACHE_DIR="${AGNT_CACHE_DIR:-$AGNT_DIR/cache}"
SESSIONS_DIR="${AGNT_SESSIONS_DIR:-$AGNT_DIR/sessions}"
OLLAMA_MODELS_DIR="${AGNT_OLLAMA_MODELS_DIR:-$AGNT_DIR/models/ollama}"
OLLAMA_CACHE_DIR="${AGNT_OLLAMA_CACHE_DIR:-$CACHE_DIR/ollama}"
CANONICAL_OLLAMA_DOWNLOAD_DIR="$CACHE_DIR/downloads/ollama"
OLLAMA_DOWNLOAD_DIR="$CANONICAL_OLLAMA_DOWNLOAD_DIR"
APT_CACHE_DIR="${AGNT_APT_CACHE_DIR:-$CACHE_DIR/apt}"
APT_ARCHIVES_DIR="${AGNT_APT_ARCHIVES_DIR:-$APT_CACHE_DIR/archives}"
APT_LISTS_DIR="${AGNT_APT_LISTS_DIR:-$APT_CACHE_DIR/lists}"
WORKSPACE="${AGNT_WORKSPACE:-}"

usage() {
    cat <<EOF
Usage: run_inference_container.sh [llama|ollama|openai] [options]

Run the inference host runner in the existing dev-tools category container.

Options:
  --runtime llama|ollama|openai
  --model NAME
  --api-url URL
  --workspace PATH
  --gpu none|auto|nvidia|amd
  --network NAME
  --container-runtime podman|docker
  --image IMAGE
  --pull-image
  --install-ollama
  --pull-model
  --split-inference
  --split-ctx COUNT
  --split-gpu-layers COUNT
  --build-llama
  --recreate
  --stop
  --logs
  --check
  --smoke
  --dry-run
  -h, --help

Environment:
  AGNT_RUNTIME             llama, ollama or openai
  AGNT_CONTAINER_IMAGE     dev-tools category image
  AGNT_MODELS_DIR          Host GGUF directory
  AGNT_OLLAMA_MODELS_DIR   Host Ollama model directory
  AGNT_OLLAMA_DOWNLOAD_DIR Host Ollama runtime archive cache
  AGNT_OLLAMA_DOWNLOAD_DIR Host Ollama archive cache directory
  AGNT_CACHE_DIR           Host persistent cache directory
  AGNT_CONTAINER_RUNTIME   podman or docker
  AGNT_MODEL               GGUF filename or Ollama model name
  AGNT_PORT                llama.cpp host port (default: 9931)
  AGNT_OLLAMA_PORT         Ollama host port (default: 11434)
  AGNT_GPU                 none, auto, nvidia or amd
  AGNT_NETWORK             AGNT private container network (default: agnt)
  AGNT_SPLIT_INFERENCE     0 or 1; create a derived GPU/CPU split model
  AGNT_SPLIT_CTX_SIZE      Context length for split-mode derived models
  AGNT_SPLIT_GPU_LAYERS    Optional exact GPU layer count; blank means estimate

The script reuses devcontrol/dev-tools:latest. It adds no resource flags.
Image pulling and model loading remain explicit operator actions.
EOF
}

RUNTIME="${AGNT_RUNTIME:-llama}"
CONTAINER_RUNTIME="${AGNT_CONTAINER_RUNTIME:-}"
CONTAINER_IMAGE="${AGNT_CONTAINER_IMAGE:-devcontrol/dev-tools:latest}"
CONTAINER_NAME="${AGNT_HOST_CONTAINER_NAME:-agnt-host}"
MODEL="${AGNT_MODEL:-${AGNT_OLLAMA_MODEL:-}}"
API_URL="${AGNT_API_URL:-}"
GPU="${AGNT_GPU:-auto}"
CONTAINER_NETWORK="${AGNT_NETWORK:-agnt}"
SPLIT_INFERENCE="${AGNT_SPLIT_INFERENCE:-0}"
SPLIT_CTX_SIZE="${AGNT_SPLIT_CTX_SIZE:-8192}"
SPLIT_GPU_LAYERS="${AGNT_SPLIT_GPU_LAYERS:-}"
PULL_IMAGE=0
INSTALL_OLLAMA=0
PULL_MODEL=0
BUILD_LLAMA=0
RECREATE=0
STOP_ONLY=0
LOGS_ONLY=0
CHECK_ONLY=0
SMOKE=0
DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        llama | llama.cpp)
            RUNTIME="llama"
            shift
            ;;
        ollama)
            RUNTIME="ollama"
            shift
            ;;
        openai | openai-compatible)
            RUNTIME="openai"
            shift
            ;;
        --runtime)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --runtime requires llama, ollama or openai" >&2
                exit 2
            }
            RUNTIME="$2"
            shift 2
            ;;
        --model)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --model requires a model name" >&2
                exit 2
            }
            MODEL="$2"
            shift 2
            ;;
        --api-url)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --api-url requires a URL" >&2
                exit 2
            }
            API_URL="$2"
            shift 2
            ;;
        --workspace)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --workspace requires a path" >&2
                exit 2
            }
            WORKSPACE="$2"
            shift 2
            ;;
        --gpu)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --gpu requires none, auto, nvidia or amd" >&2
                exit 2
            }
            GPU="$2"
            shift 2
            ;;
        --network)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --network requires a network name" >&2
                exit 2
            }
            CONTAINER_NETWORK="$2"
            shift 2
            ;;
        --container-runtime)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --container-runtime requires podman or docker" >&2
                exit 2
            }
            CONTAINER_RUNTIME="$2"
            shift 2
            ;;
        --image)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --image requires an image name" >&2
                exit 2
            }
            CONTAINER_IMAGE="$2"
            shift 2
            ;;
        --pull-image)
            PULL_IMAGE=1
            shift
            ;;
        --install-ollama)
            INSTALL_OLLAMA=1
            shift
            ;;
        --pull-model)
            PULL_MODEL=1
            shift
            ;;
        --split-inference)
            SPLIT_INFERENCE=1
            shift
            ;;
        --split-ctx)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --split-ctx requires a token count" >&2
                exit 2
            }
            if [[ ! "$2" =~ ^[0-9]+$ ]] || [[ "$2" -lt 1024 ]]; then
                echo "run_inference_container.sh: --split-ctx requires an integer of at least 1024" >&2
                exit 2
            fi
            SPLIT_CTX_SIZE="$2"
            shift 2
            ;;
        --split-gpu-layers)
            [[ $# -ge 2 ]] || {
                echo "run_inference_container.sh: --split-gpu-layers requires a non-negative layer count" >&2
                exit 2
            }
            if [[ ! "$2" =~ ^[0-9]+$ ]]; then
                echo "run_inference_container.sh: --split-gpu-layers requires a non-negative integer" >&2
                exit 2
            fi
            SPLIT_GPU_LAYERS="$2"
            shift 2
            ;;
        --build-llama)
            BUILD_LLAMA=1
            shift
            ;;
        --recreate)
            RECREATE=1
            shift
            ;;
        --stop)
            STOP_ONLY=1
            shift
            ;;
        --logs)
            LOGS_ONLY=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --smoke)
            SMOKE=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "run_inference_container.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$RUNTIME" in
    llama | llama.cpp)
        RUNTIME="llama"
        HOST_PORT="${AGNT_PORT:-9931}"
        CONTAINER_PORT=9931
        HEALTH_URL="http://127.0.0.1:$HOST_PORT/health"
        ;;
    ollama)
        HOST_PORT="${AGNT_OLLAMA_PORT:-11434}"
        CONTAINER_PORT=11434
        HEALTH_URL="http://127.0.0.1:$HOST_PORT/api/tags"
        ;;
    openai)
        HEALTH_URL="${API_URL:-${AGNT_API_URL:-}}"
        HOST_PORT=0
        CONTAINER_PORT=0
        ;;
    *)
        echo "Unknown runtime: $RUNTIME" >&2
        exit 2
        ;;
esac

if [[ "$RUNTIME" == "openai" ]]; then
    if [[ -z "$HEALTH_URL" ]]; then
        echo "AGNT_API_URL must identify the existing OpenAI-compatible endpoint." >&2
        exit 2
    fi
    echo "OpenAI-compatible runtime endpoint: $HEALTH_URL"
fi

if [[ -z "$CONTAINER_RUNTIME" ]]; then
    if command -v podman >/dev/null 2>&1; then
        CONTAINER_RUNTIME="podman"
    elif command -v docker >/dev/null 2>&1; then
        CONTAINER_RUNTIME="docker"
    elif [[ "$DRY_RUN" == "1" ]]; then
        CONTAINER_RUNTIME="podman"
    else
        echo "Neither Podman nor Docker was found." >&2
        exit 1
    fi
elif ! command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1 && [[ "$DRY_RUN" != "1" ]]; then
    echo "Container runtime was not found: $CONTAINER_RUNTIME" >&2
    exit 1
fi

case "$GPU" in
    none | cpu)
        GPU_PROFILE="none"
        ;;
    nvidia | amd)
        GPU_PROFILE="$GPU"
        ;;
    auto)
        if [[ -e /dev/nvidia0 || -e /dev/nvidiactl ]] \
            || command -v nvidia-smi >/dev/null 2>&1; then
            GPU_PROFILE="nvidia"
        elif [[ -e /dev/kfd && -d /dev/dri ]]; then
            GPU_PROFILE="amd"
        else
            GPU_PROFILE="none"
        fi
        ;;
    metal)
        echo "Metal GPU passthrough is unavailable in Linux containers." >&2
        echo "Use a containerized desktop model runner as an OpenAI-compatible endpoint." >&2
        exit 2
        ;;
    *)
        echo "Unknown GPU profile: $GPU" >&2
        exit 2
        ;;
esac

container_exists() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman container exists "$CONTAINER_NAME" >/dev/null 2>&1
    else
        docker container inspect "$CONTAINER_NAME" >/dev/null 2>&1
    fi
}

container_running() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        [[ "$(podman inspect --format '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null)" == "running" ]]
    else
        [[ "$(docker inspect --format '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null)" == "running" ]]
    fi
}

ensure_container_network() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman network exists "$CONTAINER_NETWORK" >/dev/null 2>&1 \
            || podman network create "$CONTAINER_NETWORK" >/dev/null
    else
        docker network inspect "$CONTAINER_NETWORK" >/dev/null 2>&1 \
            || docker network create "$CONTAINER_NETWORK" >/dev/null
    fi
}

container_is_on_network() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman inspect --format '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{"\n"}}{{end}}' "$CONTAINER_NAME" 2>/dev/null \
            | grep -Fxq "$CONTAINER_NETWORK"
    else
        docker inspect --format '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{"\n"}}{{end}}' "$CONTAINER_NAME" 2>/dev/null \
            | grep -Fxq "$CONTAINER_NETWORK"
    fi
}

image_exists() {
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        podman image exists "$CONTAINER_IMAGE" >/dev/null 2>&1
    else
        docker image inspect "$CONTAINER_IMAGE" >/dev/null 2>&1
    fi
}

migrate_legacy_ollama_download_cache() {
    [[ -n "$LEGACY_OLLAMA_DOWNLOAD_DIR" ]] || return 0
    [[ "$LEGACY_OLLAMA_DOWNLOAD_DIR" != "$CANONICAL_OLLAMA_DOWNLOAD_DIR" ]] || return 0
    [[ -d "$LEGACY_OLLAMA_DOWNLOAD_DIR" ]] || return 0

    echo "[agnt-host] migrating Ollama download cache"
    echo "[agnt-host] legacy cache: $LEGACY_OLLAMA_DOWNLOAD_DIR"
    echo "[agnt-host] canonical cache: $CANONICAL_OLLAMA_DOWNLOAD_DIR"
    mkdir -p -- "$CANONICAL_OLLAMA_DOWNLOAD_DIR"

    local source
    local destination
    local base
    local migrated=0
    for source in \
        "$LEGACY_OLLAMA_DOWNLOAD_DIR"/*.tar.zst \
        "$LEGACY_OLLAMA_DOWNLOAD_DIR"/*.tar.zst.part \
        "$LEGACY_OLLAMA_DOWNLOAD_DIR"/*.tar.zst.sha256 \
        "$LEGACY_OLLAMA_DOWNLOAD_DIR"/*.tar.zst.url; do
        [[ -f "$source" ]] || continue
        base="$(basename -- "$source")"
        destination="$CANONICAL_OLLAMA_DOWNLOAD_DIR/$base"
        if [[ -f "$destination" ]] && [[ "$base" == *.tar.zst ]]; then
            local source_sha
            local destination_sha
            source_sha="$(sha256sum "$source" 2>/dev/null | awk '{print $1}')"
            destination_sha="$(sha256sum "$destination" 2>/dev/null | awk '{print $1}')"
            if [[ -n "$source_sha" && "$source_sha" == "$destination_sha" ]]; then
                echo "[agnt-host] cache file already matches: $base sha256=$source_sha"
                continue
            fi
        fi
        if [[ ! -f "$destination" ]] || [[ "$source" -nt "$destination" ]]; then
            cp -p -- "$source" "$destination"
            echo "[agnt-host] migrated cache file: $base"
            ((migrated += 1))
        fi
    done

    if ((migrated == 0)); then
        echo "[agnt-host] legacy cache migration complete: no newer or missing files"
    else
        echo "[agnt-host] legacy cache migration complete: $migrated file(s) copied"
    fi
}

workspace_mount_matches() {
    [[ -n "$WORKSPACE" ]] || return 0
    [[ -d "$WORKSPACE" ]] || return 1
    local workspace_real
    workspace_real="$(cd -- "$WORKSPACE" && pwd -P)"
    local mounted_source
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        mounted_source="$(podman inspect --format '{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    else
        mounted_source="$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    fi
    [[ -n "$mounted_source" ]] || return 1
    mounted_source="${mounted_source%%:*}"
    mounted_source="${mounted_source%%:*}"
    mounted_source="$(cd -- "$mounted_source" 2>/dev/null && pwd -P || printf '%s' "$mounted_source")"
    [[ "$mounted_source" == "$workspace_real" ]]
}

port_binding_is_loopback_only() {
    [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" ]] || return 0
    local bindings
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        bindings="$(podman inspect --format '{{json .HostConfig.PortBindings}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    else
        bindings="$(docker inspect --format '{{json .HostConfig.PortBindings}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    fi
    [[ -n "$bindings" ]] || return 1
    jq -e --arg port "$CONTAINER_PORT/tcp" '
        .[$port]?
        | type == "array"
        and length > 0
        and all(.[]; (.HostIp // "") == "127.0.0.1")
    ' >/dev/null 2>&1 <<<"$bindings"
}

container_gpu_profile_matches() {
    local env_json
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        env_json="$(podman inspect --format '{{json .Config.Env}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    else
        env_json="$(docker inspect --format '{{json .Config.Env}}' "$CONTAINER_NAME" 2>/dev/null || true)"
    fi
    [[ -n "$env_json" ]] || return 1
    jq -e --arg profile "AGNT_GPU=$GPU_PROFILE" 'index($profile) != null' >/dev/null 2>&1 <<<"$env_json"
}

wait_for_health() {
    local attempt
    for attempt in $(seq 1 30); do
        if curl -fsS --max-time 2 "$HEALTH_URL" >/dev/null 2>&1; then
            echo "Inference endpoint is ready: $HEALTH_URL"
            return 0
        fi
        sleep 1
    done
    echo "Inference endpoint did not become ready: $HEALTH_URL" >&2
    return 1
}

ollama_arch() {
    case "$(uname -m)" in
        x86_64 | amd64)
            printf 'amd64\n'
            ;;
        aarch64 | arm64)
            printf 'arm64\n'
            ;;
        *)
            return 1
            ;;
    esac
}

ollama_container_binary() {
    local candidate
    for candidate in /usr/local/bin/ollama /usr/local/lib/ollama/bin/ollama /usr/bin/ollama /opt/ollama/bin/ollama; do
        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -x "$candidate" >/dev/null 2>&1; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done

    "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" command -v ollama 2>/dev/null || true
}

ollama_model_present() {
    local model="$1"
    "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
        "$OLLAMA_CONTAINER_BIN" show "$model" >/dev/null 2>&1
}

ollama_model_supports_tools() {
    local model="$1"
    local show_body
    show_body="$(
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
            curl -fsS --max-time 5 \
            -H "Content-Type: application/json" \
            --data-binary "$(jq -nc --arg model "$model" '{model:$model}')" \
            http://127.0.0.1:11434/api/show 2>/dev/null
    )" || return 2
    jq -e '.capabilities | index("tools")' >/dev/null 2>&1 <<<"$show_body"
}

split_model_tag() {
    local base="$1"
    if [[ "$base" == *:* ]]; then
        printf '%s:%s-agnt-split' "${base%:*}" "${base##*:}"
    else
        printf '%s:latest-agnt-split' "$base"
    fi
}

split_model_param_b() {
    local model_name="$1"
    local tag="${model_name##*:}"
    local param_b=0
    if [[ "$tag" =~ ^([0-9]+)[bB] ]]; then
        param_b="${BASH_REMATCH[1]}"
    fi
    case "$model_name" in
        devstral | devstral:* | devstral-*) param_b=24 ;;
        mistral | mistral:* | mistral-*) param_b=7 ;;
        codestral | codestral:* | codestral-*) param_b=22 ;;
    esac
    printf '%s' "$param_b"
}

split_model_layers() {
    local param_b="$1"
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

split_estimated_gpu_layers() {
    local model="$1"
    local vram_mib="$2"
    local param_b
    param_b="$(split_model_param_b "$model")"
    if [[ "$param_b" -eq 0 || "$vram_mib" -eq 0 ]]; then
        printf '-1'
        return 0
    fi
    local weight_mib=$((param_b * 650))
    local layer_count
    layer_count="$(split_model_layers "$param_b")"
    local layer_mib=$((weight_mib / layer_count))
    local usable_vram=$((vram_mib - 1500))
    if [[ "$usable_vram" -le 0 ]]; then
        printf '0'
        return 0
    fi
    local gpu_layers=$((usable_vram / layer_mib))
    if [[ "$gpu_layers" -gt "$layer_count" ]]; then
        gpu_layers="$layer_count"
    fi
    printf '%s' "$gpu_layers"
}

create_split_model() {
    local base="$1"
    local derived
    derived="$(split_model_tag "$base")"
    local gpu_layers="$SPLIT_GPU_LAYERS"
    if [[ -z "$gpu_layers" ]]; then
        local vram_mib=0
        vram_mib="$(
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
                sh -c 'nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d " "' \
                2>/dev/null || printf '0'
        )"
        gpu_layers="$(split_estimated_gpu_layers "$base" "${vram_mib:-0}")"
    fi

    if [[ "$gpu_layers" =~ ^[0-9]+$ ]]; then
        echo "[agnt-host] creating split model: $derived" >&2
        echo "[agnt-host] split settings: base=$base context=$SPLIT_CTX_SIZE gpu_layers=$gpu_layers" >&2
        "$CONTAINER_RUNTIME" exec -u root \
            --env AGNT_BASE="$base" \
            --env AGNT_CTX="$SPLIT_CTX_SIZE" \
            --env AGNT_GPU="$gpu_layers" \
            "$CONTAINER_NAME" \
            sh -c 'printf "FROM %s\nPARAMETER num_ctx %s\nPARAMETER num_gpu %s\n" "$AGNT_BASE" "$AGNT_CTX" "$AGNT_GPU" > /tmp/agnt-split-Modelfile'

        if "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
            "$OLLAMA_CONTAINER_BIN" create "$derived" -f /tmp/agnt-split-Modelfile >/dev/null 2>&1; then
            echo "[agnt-host] split model ready: $derived" >&2
        else
            echo "[agnt-host] num_gpu Modelfile creation failed; retrying context-only split model." >&2
            "$CONTAINER_RUNTIME" exec -u root \
                --env AGNT_BASE="$base" \
                --env AGNT_CTX="$SPLIT_CTX_SIZE" \
                "$CONTAINER_NAME" \
                sh -c 'printf "FROM %s\nPARAMETER num_ctx %s\n" "$AGNT_BASE" "$AGNT_CTX" > /tmp/agnt-split-Modelfile'
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
                "$OLLAMA_CONTAINER_BIN" create "$derived" -f /tmp/agnt-split-Modelfile >/dev/null 2>&1
            echo "[agnt-host] automatic split model ready: $derived" >&2
            echo "[agnt-host] exact num_gpu setting unavailable; Ollama will split automatically." >&2
        fi
    else
        echo "[agnt-host] split GPU layers could not be estimated; using Ollama automatic split." >&2
        "$CONTAINER_RUNTIME" exec -u root \
            --env AGNT_BASE="$base" \
            --env AGNT_CTX="$SPLIT_CTX_SIZE" \
            "$CONTAINER_NAME" \
            sh -c 'printf "FROM %s\nPARAMETER num_ctx %s\n" "$AGNT_BASE" "$AGNT_CTX" > /tmp/agnt-split-Modelfile'
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
            "$OLLAMA_CONTAINER_BIN" create "$derived" -f /tmp/agnt-split-Modelfile >/dev/null 2>&1
    fi

    printf '%s' "$derived"
}

install_cached_ollama_runtime() {
    local arch
    arch="$(ollama_arch)" || {
        echo "[agnt-host] unsupported architecture: $(uname -m)" >&2
        return 1
    }

    local base_url="https://ollama.com/download"
    local download_url="$base_url/ollama-linux-$arch.tar.zst"
    local version="${AGNT_OLLAMA_VERSION:-}"
    local channel="${AGNT_OLLAMA_CHANNEL:-stable}"
    local archive_name="ollama-linux-$arch"
    if [[ -n "$version" ]]; then
        download_url="${download_url}?version=$version"
        archive_name="${archive_name}-${version}"
    elif [[ "$channel" != "stable" ]]; then
        download_url="${download_url}?channel=$channel"
        archive_name="${archive_name}-${channel}"
    fi

    local archive="/opt/agnt/cache/downloads/ollama/$archive_name.tar.zst"
    local archive_part="${archive}.part"
    local archive_sha_file="${archive}.sha256"
    local archive_url_file="${archive}.url"

    prepare_container_ollama_dependencies

    "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
        bash --noprofile --norc -c 'mkdir -p /opt/agnt/cache/downloads/ollama'

    local archive_ready=0
    local download_performed=0
    local archive_size=0
    local archive_sha_actual=""
    local expected_sha=""
    local cached_url=""

    if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -s "$archive" >/dev/null 2>&1; then
        archive_size="$("$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" stat -c '%s' "$archive" 2>/dev/null || printf '0')"
        archive_sha_actual="$("$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" sha256sum "$archive" 2>/dev/null | awk '{print $1}')"
        echo "[agnt-host] cached Ollama archive found: $archive"
        echo "[agnt-host] cached archive size: ${archive_size} bytes"
        echo "[agnt-host] cached archive sha256: ${archive_sha_actual:-unavailable}"

        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" zstd -t -q "$archive" >/dev/null 2>&1; then
            echo "[agnt-host] cached archive zstd check: valid"
        else
            echo "[agnt-host] cached archive zstd check: invalid"
        fi

        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -s "$archive_sha_file" >/dev/null 2>&1; then
            expected_sha="$("$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" awk '{print $1}' "$archive_sha_file" 2>/dev/null)"
            echo "[agnt-host] cached archive SHA sidecar: $expected_sha"
        elif [[ -n "$archive_sha_actual" ]]; then
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
                bash --noprofile --norc -c "cd / && sha256sum '$archive' > '$archive_sha_file'"
            expected_sha="$archive_sha_actual"
            echo "[agnt-host] cached archive SHA sidecar created: $archive_sha_file"
            echo "[agnt-host] cached archive SHA value: $expected_sha"
        fi

        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -s "$archive_url_file" >/dev/null 2>&1; then
            cached_url="$("$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" cat "$archive_url_file" 2>/dev/null)"
            echo "[agnt-host] cached archive URL sidecar: $cached_url"
        else
            echo "[agnt-host] cached archive URL sidecar: absent"
        fi

        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" zstd -t -q "$archive" >/dev/null 2>&1 \
            && [[ -n "$archive_sha_actual" && "$expected_sha" == "$archive_sha_actual" ]] \
            && [[ -z "$cached_url" || "$cached_url" == "$download_url" ]]; then
            archive_ready=1
            echo "[agnt-host] cache decision: reuse archive"
        else
            if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" zstd -t -q "$archive" >/dev/null 2>&1; then
                :
            else
                echo "[agnt-host] cache decision reason: zstd validation failed"
            fi
            if [[ -n "$expected_sha" && "$expected_sha" != "$archive_sha_actual" ]]; then
                echo "[agnt-host] cache decision reason: SHA mismatch (sidecar=$expected_sha actual=$archive_sha_actual)"
            fi
            if [[ -n "$cached_url" && "$cached_url" != "$download_url" ]]; then
                echo "[agnt-host] cache decision reason: download URL changed (sidecar=$cached_url requested=$download_url)"
            fi
            echo "[agnt-host] cache decision: replace archive"
        fi
    elif "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -s "$archive_part" >/dev/null 2>&1 \
        && "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" zstd -t -q "$archive_part" >/dev/null 2>&1; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" mv "$archive_part" "$archive"
        archive_ready=1
        echo "[agnt-host] recovered complete Ollama archive: $archive"
    else
        echo "[agnt-host] cached Ollama archive absent: $archive"
    fi

    if [[ "$archive_ready" == "0" ]]; then
        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -e "$archive_part" >/dev/null 2>&1; then
            echo "[agnt-host] removing invalid partial archive: $archive_part"
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" rm -f "$archive_part"
        fi
        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -e "$archive" >/dev/null 2>&1; then
            echo "[agnt-host] removing invalid cached archive: $archive"
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" rm -f "$archive"
        fi
        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -e "$archive_sha_file" >/dev/null 2>&1; then
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" rm -f "$archive_sha_file"
        fi
        if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -e "$archive_url_file" >/dev/null 2>&1; then
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" rm -f "$archive_url_file"
        fi
        echo "[agnt-host] downloading Ollama runtime archive"
        echo "[agnt-host] URL: $download_url"
        if ! "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
            bash --noprofile --norc -c \
            "curl --fail --location --retry 3 --continue-at - --progress-bar --output '$archive_part' '$download_url' &&
             zstd -t -q '$archive_part' &&
             mv '$archive_part' '$archive'"; then
            echo "[agnt-host] Ollama runtime archive download or verification failed" >&2
            return 1
        fi
        download_performed=1
        echo "[agnt-host] Ollama runtime archive cached: $archive"
    fi

    if ! "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -s "$archive_sha_file" >/dev/null 2>&1; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
            bash --noprofile --norc -c \
            "cd / && sha256sum '$archive' > '$archive_sha_file'"
    fi
    printf '%s\n' "$download_url" | "$CONTAINER_RUNTIME" exec -i -u root "$CONTAINER_NAME" \
        tee "$archive_url_file" >/dev/null

    archive_size="$("$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" stat -c '%s' "$archive" 2>/dev/null || printf '0')"
    archive_sha_actual="$("$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" sha256sum "$archive" 2>/dev/null | awk '{print $1}')"
    if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" zstd -t -q "$archive" >/dev/null 2>&1; then
        echo "[agnt-host] final archive zstd check: valid"
    else
        echo "[agnt-host] final archive zstd check: invalid" >&2
        return 1
    fi
    if [[ "$download_performed" == "1" ]]; then
        echo "[agnt-host] download complete"
    else
        echo "[agnt-host] cache reuse complete"
    fi
    echo "[agnt-host] final archive size: ${archive_size} bytes"
    echo "[agnt-host] final archive sha256: ${archive_sha_actual:-unavailable}"
    echo "[agnt-host] final archive URL: $download_url"

    "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
        bash --noprofile --norc -c \
        "sha256sum -c '$archive_sha_file' >/dev/null"

    if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -x /usr/local/bin/ollama >/dev/null 2>&1; then
        echo "[agnt-host] Ollama runtime already installed; reuse cached archive"
        return 0
    fi

    echo "[agnt-host] extracting cached Ollama runtime"
    "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
        bash --noprofile --norc -c \
        "set -e
         stage=\$(mktemp -d)
         trap 'rm -rf \"\$stage\"' EXIT
         zstd -d -c '$archive' | tar -xf - -C \"\$stage\"
         mkdir -p /usr/local/bin /usr/local/lib/ollama
         if [ -x \"\$stage/bin/ollama\" ]; then
             install -m755 \"\$stage/bin/ollama\" /usr/local/bin/ollama
         elif [ -x \"\$stage/ollama\" ]; then
             install -m755 \"\$stage/ollama\" /usr/local/bin/ollama
         else
             echo 'Ollama binary missing after archive extraction' >&2
             exit 1
         fi
         if [ -d \"\$stage/lib/ollama\" ]; then
             cp -a \"\$stage/lib/ollama\"/. /usr/local/lib/ollama/
         fi"

    echo "[agnt-host] Ollama runtime extracted and verified"
}

prepare_container_ollama_dependencies() {
    echo "[agnt-host] checking Ollama prerequisites"
    if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v curl >/dev/null 2>&1 && command -v zstd >/dev/null 2>&1'; then
        echo "[agnt-host] Ollama prerequisites ready: curl, zstd"
        return 0
    fi

    echo "[agnt-host] installing Ollama prerequisites: curl, zstd, tar, ca-certificates"
    if "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v apt-get >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'DEBIAN_FRONTEND=noninteractive apt-get update &&
             DEBIAN_FRONTEND=noninteractive apt-get install -y curl zstd tar ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v dnf >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'dnf install -y curl zstd tar ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v pacman >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'pacman -Sy --needed --noconfirm curl zstd tar ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v zypper >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'zypper install -y curl zstd tar ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v apk >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'apk add curl zstd tar ca-certificates'
    else
        echo "No supported package manager was found in agnt-host." >&2
        echo "Install curl and zstd inside agnt-host, then rerun this command." >&2
        return 1
    fi

    if ! "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v curl >/dev/null 2>&1 && command -v zstd >/dev/null 2>&1'; then
        echo "Ollama container dependencies are still missing after package installation." >&2
        return 1
    fi
    echo "[agnt-host] Ollama prerequisites installed"
}

prepare_container_llama_dependencies() {
    echo "[agnt-host] checking llama.cpp build prerequisites"
    if "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v c++ >/dev/null 2>&1 &&
         command -v cmake >/dev/null 2>&1 &&
         command -v ninja >/dev/null 2>&1 &&
         command -v git >/dev/null 2>&1 &&
         command -v curl >/dev/null 2>&1 &&
         command -v zstd >/dev/null 2>&1'; then
        echo "[agnt-host] llama.cpp build prerequisites ready"
        return 0
    fi

    echo "[agnt-host] installing llama.cpp build prerequisites"
    if "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v apt-get >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'DEBIAN_FRONTEND=noninteractive apt-get update &&
             DEBIAN_FRONTEND=noninteractive apt-get install -y build-essential cmake ninja-build pkg-config curl git zstd ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v dnf >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'dnf install -y gcc gcc-c++ cmake ninja-build pkgconf-pkg-config curl git zstd ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v pacman >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'pacman -Sy --needed --noconfirm base-devel cmake ninja pkgconf curl git zstd ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v zypper >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'zypper install -y gcc gcc-c++ cmake ninja pkg-config curl git zstd ca-certificates'
    elif "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v apk >/dev/null 2>&1'; then
        "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" bash --noprofile --norc -c \
            'apk add build-base cmake ninja pkgconf curl git zstd ca-certificates'
    else
        echo "No supported package manager was found in agnt-host." >&2
        echo "Install GCC/G++, CMake, Ninja, pkg-config, curl, Git and zstd manually." >&2
        return 1
    fi

    if ! "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" bash --noprofile --norc -c \
        'command -v c++ >/dev/null 2>&1 &&
         command -v cmake >/dev/null 2>&1 &&
         command -v ninja >/dev/null 2>&1 &&
         command -v git >/dev/null 2>&1 &&
         command -v curl >/dev/null 2>&1 &&
         command -v zstd >/dev/null 2>&1'; then
        echo "llama.cpp container build dependencies are still missing." >&2
        return 1
    fi
    echo "[agnt-host] llama.cpp build prerequisites installed"
}

echo "Runtime: $RUNTIME"
echo "Image: $CONTAINER_IMAGE"
echo "Container: $CONTAINER_NAME"
echo "Container runtime: $CONTAINER_RUNTIME"
echo "[agnt] target=container name=$CONTAINER_NAME runtime=$CONTAINER_RUNTIME"

prune_stale_runner_storage() {
    if [[ "$DRY_RUN" == "1" ]]; then
        echo "[agnt] prune preview: stale AGNT containers"
        return 0
    fi

    echo "[agnt] pruning stale AGNT containers"
    local stale
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        mapfile -t stale < <(
            podman ps -a --format '{{.Names}}' 2>/dev/null \
                | grep -E '^agnt-(dev-tools|llama|ollama|host)(-|$)' \
                | grep -vxF "$CONTAINER_NAME" \
                | sort -u
        )
        for stale in "${stale[@]}"; do
            podman rm -f "$stale" >/dev/null 2>&1 || true
            echo "[agnt] removed stale container: $stale"
        done
    else
        mapfile -t stale < <(
            docker ps -a --format '{{.Names}}' 2>/dev/null \
                | grep -E '^agnt-(dev-tools|llama|ollama|host)(-|$)' \
                | grep -vxF "$CONTAINER_NAME" \
                | sort -u
        )
        for stale in "${stale[@]}"; do
            docker rm -f "$stale" >/dev/null 2>&1 || true
            echo "[agnt] removed stale container: $stale"
        done
    fi
}

if [[ "$STOP_ONLY" == "1" ]]; then
    if container_exists; then
        if container_running; then
            "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
        fi
        "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
        echo "Stopped and removed $CONTAINER_NAME"
    else
        echo "Container does not exist: $CONTAINER_NAME"
    fi
    exit 0
fi

if [[ "$LOGS_ONLY" == "1" ]]; then
    if container_exists; then
        "$CONTAINER_RUNTIME" logs --tail 200 "$CONTAINER_NAME"
    else
        echo "Container does not exist: $CONTAINER_NAME" >&2
        exit 1
    fi
    exit 0
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    if image_exists; then
        echo "Image: locally available"
    else
        echo "Image: not found locally"
    fi
    if container_exists; then
        if container_running; then
            echo "Container: running"
            if [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" ]]; then
                if port_binding_is_loopback_only; then
                    echo "Port binding: loopback-only"
                else
                    echo "Port binding: unsafe or unverified" >&2
                    exit 1
                fi
            fi
            if container_gpu_profile_matches; then
                echo "GPU profile: $GPU_PROFILE"
            else
                echo "GPU profile: mismatch" >&2
                exit 1
            fi
            if [[ "$RUNTIME" == "ollama" && -n "$MODEL" ]]; then
                if ollama_model_supports_tools "$MODEL"; then
                    echo "Ollama model tool calling: advertised ($MODEL)"
                else
                    echo "Ollama model tool calling: not advertised or unavailable ($MODEL)" >&2
                    if [[ "${AGNT_ALLOW_UNSUPPORTED_TOOLS:-0}" != "1" ]]; then
                        exit 1
                    fi
                    echo "Unsupported-tools override enabled: continuing."
                fi
            fi
        else
            echo "Container: exists but is not running"
        fi
    else
        echo "Container: not created"
    fi
    if [[ "$RUNTIME" != "openai" ]] && curl -fsS --max-time 3 "$HEALTH_URL" >/dev/null 2>&1; then
        echo "Endpoint: ready"
    else
        echo "Endpoint: not checked"
    fi
    exit 0
fi

prune_stale_runner_storage

if [[ "$DRY_RUN" != "1" ]]; then
    ensure_container_network
fi

if [[ "$PULL_IMAGE" == "1" ]]; then
    if [[ "$DRY_RUN" == "1" ]]; then
        echo "+ $CONTAINER_RUNTIME pull $CONTAINER_IMAGE"
    else
        "$CONTAINER_RUNTIME" pull "$CONTAINER_IMAGE"
    fi
fi
if [[ "$DRY_RUN" == "1" ]]; then
    echo "+ reuse image: $CONTAINER_IMAGE"
    echo "+ GPU profile: $GPU_PROFILE"
    echo "+ network: $CONTAINER_NETWORK"
    if [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" ]]; then
        echo "+ publish: 127.0.0.1:$HOST_PORT:$CONTAINER_PORT"
    fi
    echo "+ bind: $AGNT_DIR/agent.sh:/opt/agnt/agent.sh:ro"
    echo "+ bind: $AGNT_DIR/mcp_server.sh:/opt/agnt/mcp_server.sh:ro"
    echo "+ bind: $AGNT_DIR/vscode-setup.sh:/opt/agnt/vscode-setup.sh:ro"
    echo "+ bind: $SESSIONS_DIR:/opt/agnt/sessions:rw"
    if [[ -n "$WORKSPACE" ]]; then
        echo "+ bind: $WORKSPACE:/workspace:rw"
    fi
    if [[ "$RUNTIME" == "llama" ]]; then
        echo "+ bind: $AGNT_DIR/llama.cpp:/opt/agnt/llama.cpp:rw"
        echo "+ bind: $MODELS_DIR:/models:ro"
        echo "+ bind: $CACHE_DIR:/cache:rw"
        if [[ "$BUILD_LLAMA" == "1" ]]; then
            echo "+ ensure llama.cpp build packages"
            echo "+ build llama-server inside $CONTAINER_NAME"
        fi
    elif [[ "$RUNTIME" == "ollama" ]]; then
        echo "+ bind: $OLLAMA_MODELS_DIR:/root/.ollama:rw"
        echo "+ bind: $OLLAMA_CACHE_DIR:/var/cache/ollama:rw"
        echo "+ bind: $OLLAMA_DOWNLOAD_DIR:/opt/agnt/cache/downloads/ollama:rw"
        echo "+ bind: $APT_ARCHIVES_DIR:/var/cache/apt/archives:rw"
        echo "+ bind: $APT_LISTS_DIR:/var/lib/apt/lists:rw"
        if [[ "$INSTALL_OLLAMA" == "1" ]]; then
            echo "+ ensure container packages: curl zstd tar ca-certificates"
            echo "+ install Ollama inside $CONTAINER_NAME"
        fi
        if [[ "$PULL_MODEL" == "1" && -n "$MODEL" ]]; then
            echo "+ pull Ollama model: $MODEL"
        fi
    fi
    echo "+ loopback-only publication"
    echo "+ container GPU pass-through: $GPU_PROFILE"
    exit 0
fi

if ! image_exists; then
    if [[ -t 0 ]]; then
        echo "The dev-tools category image is not available locally:"
        echo "  $CONTAINER_IMAGE"
        echo "  1) Reuse or create it with dev-control"
        echo "  2) Cancel"
        read -r -p "Fallback [1]: " fallback_choice
        case "${fallback_choice:-1}" in
            1)
                echo "Create the dev-tools image with dev-control:"
                echo "  dc-contain --base --dev-tools --defaults"
                echo "  dc-contain --img --dev-tools"
                exit 0
                ;;
            *)
                echo "Host runner setup cancelled."
                exit 0
                ;;
        esac
    fi
    echo "The dev-tools category image is not available locally: $CONTAINER_IMAGE" >&2
    exit 1
fi

if [[ "$RUNTIME" == "llama" ]] && [[ ! -d "$AGNT_DIR/llama.cpp/.git" ]]; then
    echo "llama.cpp source is not available at $AGNT_DIR/llama.cpp." >&2
    echo "Clone it before starting the host runner:" >&2
    echo "  git clone https://github.com/ggml-org/llama.cpp $AGNT_DIR/llama.cpp" >&2
    exit 1
fi

migrate_legacy_ollama_download_cache

mkdir -p -- \
    "$MODELS_DIR" \
    "$OLLAMA_MODELS_DIR" \
    "$OLLAMA_CACHE_DIR" \
    "$OLLAMA_DOWNLOAD_DIR" \
    "$APT_ARCHIVES_DIR" \
    "$APT_LISTS_DIR" \
    "$CACHE_DIR" \
    "$SESSIONS_DIR"

if [[ -n "$SESSIONS_DIR" ]]; then
    chmod u+rwx,g+rwx,o-rwx "$SESSIONS_DIR" 2>/dev/null || true
fi

if [[ -n "$WORKSPACE" ]]; then
    if [[ ! -d "$WORKSPACE" ]]; then
        echo "Runner workspace not found: $WORKSPACE" >&2
        exit 2
    fi
    WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"
fi

if [[ -n "$WORKSPACE" ]] && container_exists && ! workspace_mount_matches; then
    echo "[agnt-host] workspace mount changed: recreating container"
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
fi

if container_exists && container_running && ! container_is_on_network; then
    echo "[agnt-host] container network changed: recreating container on $CONTAINER_NETWORK"
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
fi

if container_exists && ! port_binding_is_loopback_only; then
    echo "[agnt-host] inference port is not loopback-only: recreating container"
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
fi

if container_exists && ! container_gpu_profile_matches; then
    echo "[agnt-host] GPU passthrough profile changed: recreating container"
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
fi

if [[ "$RECREATE" == "1" ]] && container_exists; then
    echo "[agnt-host] recreating container"
    if container_running; then
        "$CONTAINER_RUNTIME" stop "$CONTAINER_NAME"
    fi
    "$CONTAINER_RUNTIME" rm "$CONTAINER_NAME"
fi

if container_exists; then
    if ! container_running; then
        echo "[agnt-host] starting existing container"
        "$CONTAINER_RUNTIME" start "$CONTAINER_NAME"
    fi
else
    echo "[agnt-host] creating container from $CONTAINER_IMAGE"
    bind_args=(
        -v "$AGNT_DIR/agent.sh:/opt/agnt/agent.sh:ro"
        -v "$AGNT_DIR/mcp_server.sh:/opt/agnt/mcp_server.sh:ro"
        -v "$AGNT_DIR/vscode-setup.sh:/opt/agnt/vscode-setup.sh:ro"
        -v "$SESSIONS_DIR:/opt/agnt/sessions:rw"
    )
    if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
        bind_args=(
            -v "$AGNT_DIR/agent.sh:/opt/agnt/agent.sh:ro,Z"
            -v "$AGNT_DIR/mcp_server.sh:/opt/agnt/mcp_server.sh:ro,Z"
            -v "$AGNT_DIR/vscode-setup.sh:/opt/agnt/vscode-setup.sh:ro,Z"
            -v "$SESSIONS_DIR:/opt/agnt/sessions:rw,Z"
        )
    fi

    if [[ -n "$WORKSPACE" ]]; then
        if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
            bind_args+=(-v "$WORKSPACE:/workspace:rw,Z")
        else
            bind_args+=(-v "$WORKSPACE:/workspace:rw")
        fi
    fi

    if [[ "$RUNTIME" == "llama" ]]; then
        if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
            bind_args+=(
                -v "$AGNT_DIR/llama.cpp:/opt/agnt/llama.cpp:rw,Z"
                -v "$MODELS_DIR:/models:ro,Z"
                -v "$CACHE_DIR:/cache:rw,Z"
            )
        else
            bind_args+=(
                -v "$AGNT_DIR/llama.cpp:/opt/agnt/llama.cpp:rw"
                -v "$MODELS_DIR:/models:ro"
                -v "$CACHE_DIR:/cache:rw"
            )
        fi
    elif [[ "$RUNTIME" == "ollama" ]]; then
        if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
            bind_args+=(-v "$OLLAMA_MODELS_DIR:/root/.ollama:rw,Z")
            bind_args+=(-v "$OLLAMA_CACHE_DIR:/var/cache/ollama:rw,Z")
            bind_args+=(-v "$OLLAMA_DOWNLOAD_DIR:/opt/agnt/cache/downloads/ollama:rw,Z")
            bind_args+=(-v "$APT_ARCHIVES_DIR:/var/cache/apt/archives:rw,Z")
            bind_args+=(-v "$APT_LISTS_DIR:/var/lib/apt/lists:rw,Z")
        else
            bind_args+=(-v "$OLLAMA_MODELS_DIR:/root/.ollama:rw")
            bind_args+=(-v "$OLLAMA_CACHE_DIR:/var/cache/ollama:rw")
            bind_args+=(-v "$OLLAMA_DOWNLOAD_DIR:/opt/agnt/cache/downloads/ollama:rw")
            bind_args+=(-v "$APT_ARCHIVES_DIR:/var/cache/apt/archives:rw")
            bind_args+=(-v "$APT_LISTS_DIR:/var/lib/apt/lists:rw")
        fi
    fi

    publish_args=()
    if [[ "$RUNTIME" == "llama" || "$RUNTIME" == "ollama" ]]; then
        publish_args=(-p "127.0.0.1:$HOST_PORT:$CONTAINER_PORT")
    fi

    gpu_args=()
    case "$GPU_PROFILE" in
        nvidia)
            if [[ "$CONTAINER_RUNTIME" == "docker" ]]; then
                gpu_args+=(--gpus all)
            else
                gpu_args+=(--device nvidia.com/gpu=all)
            fi
            ;;
        amd)
            gpu_args+=(--device amd.com/gpu=all)
            ;;
        none)
            ;;
    esac

    if [[ "$GPU_PROFILE" != "none" ]]; then
        echo "[agnt-host] GPU passthrough profile: $GPU_PROFILE"
    fi

    if [[ "$RUNTIME" == "llama" ]]; then
        API_URL_IN_CONTAINER="http://127.0.0.1:9931/v1/chat/completions"
    elif [[ "$RUNTIME" == "ollama" ]]; then
        API_URL_IN_CONTAINER="http://127.0.0.1:11434/v1/chat/completions"
    else
        API_URL_IN_CONTAINER="$HEALTH_URL"
        if [[ "$CONTAINER_RUNTIME" == "podman" ]]; then
            API_URL_IN_CONTAINER="${API_URL_IN_CONTAINER/127.0.0.1/host.containers.internal}"
            API_URL_IN_CONTAINER="${API_URL_IN_CONTAINER/localhost/host.containers.internal}"
        else
            API_URL_IN_CONTAINER="${API_URL_IN_CONTAINER/127.0.0.1/host.docker.internal}"
            API_URL_IN_CONTAINER="${API_URL_IN_CONTAINER/localhost/host.docker.internal}"
        fi
    fi

    RUNNER_ENV_ARGS=(
        --env AGNT_DIR=/opt/agnt
        --env AGNT_MCP_SERVER=/opt/agnt/mcp_server.sh
        --env AGNT_SESSIONS_DIR=/opt/agnt/sessions
        --env AGNT_RUNTIME="$RUNTIME"
        --env AGNT_API_URL="$API_URL_IN_CONTAINER"
        --env LLAMA_API_URL="$API_URL_IN_CONTAINER"
        --env AGNT_NETWORK="$CONTAINER_NETWORK"
        --env AGNT_GPU="$GPU_PROFILE"
    )
    if [[ -n "$WORKSPACE" ]]; then
        RUNNER_ENV_ARGS+=(--env AGNT_WORKSPACE=/workspace)
    fi

    "$CONTAINER_RUNTIME" run -d \
        --name "$CONTAINER_NAME" \
        --network "$CONTAINER_NETWORK" \
        --init \
        --restart=unless-stopped \
        --add-host=host.containers.internal:host-gateway \
        --add-host=host.docker.internal:host-gateway \
        "${bind_args[@]}" \
        "${publish_args[@]}" \
        "${gpu_args[@]}" \
        "${RUNNER_ENV_ARGS[@]}" \
        "$CONTAINER_IMAGE" \
        tail -f /dev/null
fi

if container_running; then
    "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
        bash --noprofile --norc -c \
        'mkdir -p /opt/agnt/sessions &&
         chown -R 1000:1000 /opt/agnt/sessions &&
         chmod -R u+rwX,g+rwX,o-rwx /opt/agnt/sessions'
fi

SETUP_REQUESTED=0
if [[ "$BUILD_LLAMA" == "1" || "$INSTALL_OLLAMA" == "1" || "$PULL_MODEL" == "1" || "$SMOKE" == "1" ]]; then
    SETUP_REQUESTED=1
fi

if container_running; then
    if [[ "$SETUP_REQUESTED" == "0" && "$RUNTIME" == "llama" ]] \
        && "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" curl -fsS --max-time 3 http://127.0.0.1:9931/health >/dev/null 2>&1; then
        echo "Inference endpoint is ready: $HEALTH_URL"
        echo "Host runner ready: $CONTAINER_NAME"
        exit 0
    fi
    if [[ "$SETUP_REQUESTED" == "0" && "$RUNTIME" == "ollama" ]] \
        && "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" curl -fsS --max-time 3 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
        echo "Inference endpoint is ready: $HEALTH_URL"
        echo "Host runner ready: $CONTAINER_NAME"
        exit 0
    fi
fi

if [[ "$RUNTIME" == "llama" ]]; then
    llserver="/opt/agnt/llama.cpp/build/bin/llama-server"
    if [[ "$BUILD_LLAMA" == "1" ]]; then
        prepare_container_llama_dependencies
        "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" \
            bash --noprofile --norc -c 'if ! command -v cmake >/dev/null 2>&1 || ! command -v c++ >/dev/null 2>&1; then echo "llama.cpp build dependencies are missing from the dev-tools image." >&2; exit 1; fi; cmake -S /opt/agnt/llama.cpp -B /opt/agnt/llama.cpp/build -DCMAKE_BUILD_TYPE=Release; cmake --build /opt/agnt/llama.cpp/build --config Release --target llama-server -j'
    fi
    if ! "$CONTAINER_RUNTIME" exec "$CONTAINER_NAME" test -x "$llserver"; then
        echo "llama-server is not built inside the dev-tools container." >&2
        echo "Build it with: $CONTAINER_RUNTIME exec -it $CONTAINER_NAME bash" >&2
        echo "Then run: $CONTAINER_RUNTIME exec $CONTAINER_NAME bash --noprofile --norc -c 'cmake -S /opt/agnt/llama.cpp -B /opt/agnt/llama.cpp/build -DCMAKE_BUILD_TYPE=Release && cmake --build /opt/agnt/llama.cpp/build --target llama-server -j'" >&2
        exit 1
    fi
    if [[ -z "$MODEL" ]]; then
        mapfile -d '' model_files < <(find "$MODELS_DIR" -maxdepth 1 -type f -name '*.gguf' -print0 | sort -z)
        if [[ ${#model_files[@]} -gt 0 ]]; then
            MODEL="$(basename -- "${model_files[0]}")"
        fi
    fi
    if [[ -z "$MODEL" ]]; then
        echo "No GGUF model was found in $MODELS_DIR." >&2
        exit 2
    fi
    if [[ "$MODEL" == /* ]]; then
        MODEL_NAME="$(basename -- "$MODEL")"
        MODEL_PATH="$(realpath -e -- "$MODEL" 2>/dev/null || true)"
        if [[ -z "$MODEL_PATH" || "$MODEL_PATH" != "$MODELS_DIR/"* ]]; then
            echo "Container llama.cpp model must be inside $MODELS_DIR." >&2
            echo "Copy or place the GGUF there, or pass a filename." >&2
            exit 2
        fi
        MODEL_NAME="$(basename -- "$MODEL_PATH")"
    else
        MODEL_NAME="$MODEL"
        MODEL_PATH="$MODELS_DIR/$MODEL_NAME"
    fi
    if [[ ! -f "$MODEL_PATH" ]]; then
        echo "GGUF model was not found: $MODEL_PATH" >&2
        exit 2
    fi
    "$CONTAINER_RUNTIME" exec -d \
        "$CONTAINER_NAME" \
        "$llserver" \
        -m "/models/$MODEL_NAME" \
        --host 0.0.0.0 \
        --port 9931 \
        --ctx-size "${AGNT_CTX_SIZE:-32768}" \
        --parallel "${AGNT_PARALLEL:-1}" \
        --n-gpu-layers "${AGNT_N_GPU_LAYERS:-99}" \
        --flash-attn "${AGNT_FLASH_ATTN:-on}" \
        --cache-prompt \
        --cache-reuse "${AGNT_CACHE_REUSE:-256}" \
        --cont-batching \
        --jinja
elif [[ "$RUNTIME" == "ollama" ]]; then
    echo "[agnt-host] checking Ollama runtime"
    OLLAMA_CONTAINER_BIN="$(ollama_container_binary)"
    if [[ -z "$OLLAMA_CONTAINER_BIN" ]]; then
        if [[ "$INSTALL_OLLAMA" == "1" ]]; then
            echo "[agnt-host] Ollama binary absent"
            echo "[agnt-host] installing Ollama runtime"
            prepare_container_ollama_dependencies
            install_cached_ollama_runtime
            OLLAMA_CONTAINER_BIN="$(ollama_container_binary)"
        else
            echo "Ollama is not installed in agnt-host." >&2
            echo "Re-run with --install-ollama or use the installer with --install-ollama." >&2
            exit 1
        fi
    fi
    if [[ -z "$OLLAMA_CONTAINER_BIN" ]]; then
        echo "[agnt-host] Ollama binary verification failed" >&2
        exit 1
    fi
    echo "[agnt-host] Ollama binary: $OLLAMA_CONTAINER_BIN"
    echo "[agnt-host] persistent model cache: $OLLAMA_MODELS_DIR -> /root/.ollama"

    # log GPU resources detected inside the runner container
    _container_gpu_line="$("$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
        sh -c 'command -v nvidia-smi >/dev/null 2>&1 \
            && nvidia-smi --query-gpu=name,memory.total --format=csv,noheader 2>/dev/null \
            || echo "unavailable"' 2>/dev/null || printf 'unavailable')"
    echo "[agnt-host] GPU: $_container_gpu_line"
    mkdir -p -- "$AGNT_DIR/runtime"
    printf 'runner_start: %s\ncontainer: %s\ngpu: %s\nollama_model: %s\nsplit_inference: %s\nsplit_ctx_size: %s\nsplit_gpu_layers: %s\n' \
        "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$CONTAINER_NAME" \
        "$_container_gpu_line" "${MODEL:-none}" "$SPLIT_INFERENCE" "$SPLIT_CTX_SIZE" "${SPLIT_GPU_LAYERS:-auto}" \
        >>"$AGNT_DIR/runtime/resources.log"

    if ! "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" curl -fsS --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
        echo "[agnt-host] starting Ollama API on 127.0.0.1:11434"
        declare -a _ollama_serve_env=(
            --env OLLAMA_HOST=0.0.0.0:11434
        )
        if [[ "${AGNT_SPLIT_INFERENCE:-0}" == "1" ]]; then
            # maximise GPU layer count and prevent multi-model VRAM fragmentation
            _ollama_serve_env+=(
                --env OLLAMA_GPU_OVERHEAD=0
                --env OLLAMA_MAX_LOADED_MODELS=1
                --env OLLAMA_NUM_PARALLEL=1
                --env "OLLAMA_CONTEXT_LENGTH=$SPLIT_CTX_SIZE"
            )
            echo "[agnt-host] split mode: OLLAMA_GPU_OVERHEAD=0  OLLAMA_MAX_LOADED_MODELS=1"
        fi
        "$CONTAINER_RUNTIME" exec -d -u root \
            "${_ollama_serve_env[@]}" \
            "$CONTAINER_NAME" \
            "$OLLAMA_CONTAINER_BIN" serve
    else
        echo "[agnt-host] Ollama API already running"
    fi

    if [[ "$PULL_MODEL" == "1" && -n "$MODEL" ]]; then
        echo "[agnt-host] waiting for Ollama API"
        for attempt in $(seq 1 30); do
            if "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" curl -fsS --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
                break
            fi
            sleep 1
        done
        if ! "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" curl -fsS --max-time 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
            echo "[agnt-host] Ollama API did not become ready in 30 seconds" >&2
            exit 1
        fi
        echo "[agnt-host] Ollama API ready"

        if ollama_model_present "$MODEL"; then
            echo "[agnt-host] Ollama model already present: $MODEL"
            echo "[agnt-host] skipping model download"
        else
            echo "[agnt-host] Ollama model absent: $MODEL"
            echo "[agnt-host] pulling Ollama model: $MODEL"
            echo "[agnt-host] partial downloads remain in /root/.ollama for resume"
            "$CONTAINER_RUNTIME" exec -u root "$CONTAINER_NAME" \
                "$OLLAMA_CONTAINER_BIN" pull "$MODEL"
            if ! ollama_model_present "$MODEL"; then
                echo "[agnt-host] Ollama model verification failed after pull: $MODEL" >&2
                exit 1
            fi
            echo "[agnt-host] Ollama model verified: $MODEL"
        fi
    fi

    if [[ "$SPLIT_INFERENCE" == "1" && -n "$MODEL" ]]; then
        BASE_MODEL="$MODEL"
        SPLIT_MODEL="$(create_split_model "$MODEL")"
        if [[ -n "$SPLIT_MODEL" ]]; then
            MODEL="$SPLIT_MODEL"
            echo "[agnt-host] VS Code and CLI model target: $MODEL"
        fi
    fi

    if [[ "$CHECK_ONLY" != "1" && "$DRY_RUN" != "1" ]]; then
        BASE_MODEL="${BASE_MODEL:-${MODEL:-}}"
        if [[ "$SPLIT_INFERENCE" == "1" && -n "${SPLIT_MODEL:-}" ]]; then
            BASE_MODEL="${BASE_MODEL:-${AGNT_OLLAMA_MODEL:-}}"
            MODELS_PRINT="${AGNT_OLLAMA_MODELS:-}"
            for _model in "$BASE_MODEL" "$SPLIT_MODEL"; do
                if [[ -n "$_model" ]] \
                    && ! printf ' %s ' "$MODELS_PRINT" | grep -qF " $_model "; then
                    MODELS_PRINT="${MODELS_PRINT:+$MODELS_PRINT }$_model"
                fi
            done
        else
            MODELS_PRINT="${AGNT_OLLAMA_MODELS:-${MODEL:-${AGNT_OLLAMA_MODEL:-}}}"
        fi

        if [[ -n "$MODELS_PRINT" ]]; then
            echo
            echo "── chatLanguageModels.json block (copy to VS Code Manage Language Models) ──"
            PRINT_CHAT_URL="http://127.0.0.1:11434/v1/chat/completions"
            if getent hosts agnt-host >/dev/null 2>&1; then
                PRINT_CHAT_URL="http://agnt-host:11434/v1/chat/completions"
            elif [[ -f /.dockerenv || -f /run/.containerenv ]]; then
                if command -v podman >/dev/null 2>&1 && ! command -v docker >/dev/null 2>&1; then
                    PRINT_CHAT_URL="http://host.containers.internal:11434/v1/chat/completions"
                else
                    PRINT_CHAT_URL="http://host.docker.internal:11434/v1/chat/completions"
                fi
            fi
            AGNT_SPLIT_INFERENCE="$SPLIT_INFERENCE" \
                AGNT_SPLIT_CTX_SIZE="$SPLIT_CTX_SIZE" \
                AGNT_OLLAMA_SPLIT_MODEL="${SPLIT_MODEL:-}" \
                AGNT_CHAT_CONTEXT_WINDOW="32768" \
                "$AGNT_DIR/vscode-setup.sh" \
                --print-models-json \
                --chat-url "$PRINT_CHAT_URL" \
                --models "$MODELS_PRINT" \
                --context-window 32768
            echo "── end ──"
        fi
    fi

    if [[ -n "$MODEL" ]]; then
        if ollama_model_supports_tools "$MODEL"; then
            echo "[agnt-host] Ollama model tool calling: advertised: $MODEL"
        else
            capability_status=$?
            if [[ "$capability_status" == "1" ]]; then
                echo "[agnt-host] Ollama model tool calling: not advertised: $MODEL" >&2
            else
                echo "[agnt-host] Ollama model tool capability check unavailable: $MODEL" >&2
            fi
            echo "[agnt-host] use an Ollama model whose capabilities include tools" >&2
            if [[ "${AGNT_ALLOW_UNSUPPORTED_TOOLS:-0}" != "1" ]]; then
                exit 1
            fi
            echo "[agnt-host] unsupported-tools override enabled: continuing"
        fi
    fi
fi

if [[ "$RUNTIME" != "openai" ]]; then
    wait_for_health
fi

if [[ "$SMOKE" == "1" && "$RUNTIME" == "llama" ]]; then
    "$CONTAINER_RUNTIME" exec \
        --env AGNT_RESULT_ONLY=1 \
        --env AGNT_API_URL="http://127.0.0.1:9931/v1/chat/completions" \
        --env AGNT_APPROVAL_MODE=deny \
        --env AGNT_ALLOW_SUBAGENTS=0 \
        "$CONTAINER_NAME" \
        /opt/agnt/agent.sh \
        --session container-smoke \
        --workspace /opt/agnt \
        --result-only \
        "Reply exactly: CONTAINER_OK"
fi

echo "Host runner ready: $CONTAINER_NAME"
