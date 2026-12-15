#!/usr/bin/env bash
set -Eeuo pipefail

# Build the standalone HighgoBase-compatible IvorySQL 5.6 image.
#
# The upstream docker_library/5 directory is intentionally left untouched.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Optional source-selection profile (internal Git vs public GitHub).
if [[ -f "$ROOT_DIR/offline/sources.conf" ]]; then
        # shellcheck disable=SC1091
        source "$ROOT_DIR/offline/sources.conf"
fi

IMAGE_NAME="${IMAGE_NAME:-ivorysql-highgobase}"
IVORYSQL_VERSION="${IVORYSQL_VERSION:-5.6}"
VARIANT="${VARIANT:-bookworm}"
TAG="${TAG:-$IVORYSQL_VERSION}"
USE_CHINA_MIRROR="${USE_CHINA_MIRROR:-false}"
INSTALL_ORACLE_CLIENT="${INSTALL_ORACLE_CLIENT:-true}"
BUILD_JOBS="${BUILD_JOBS:-auto}"
CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-auto}"
RUST_VERSION="${RUST_VERSION:-1.97.1}"
RUSTUP_DIST_SERVER="${RUSTUP_DIST_SERVER:-https://static.rust-lang.org}"
RUSTUP_UPDATE_ROOT="${RUSTUP_UPDATE_ROOT:-https://static.rust-lang.org/rustup}"
GIT_BASE_URL="${GIT_BASE_URL:-}"
IVORYSQL_REF="${IVORYSQL_REF:-}"
PLATFORM="${PLATFORM:-}"
NO_CACHE="${NO_CACHE:-false}"
SAVE_TAR="${SAVE_TAR:-}"

usage() {
	cat <<'EOF'
Usage: ./build.sh [options]

Build the standalone ivorysql-highgobase image from IvorySQL 5.6. Every
third-party extension is compiled from the source pins in extensions.env.

Options:
  --tag TAG          Image tag (default: 5.6)
  --variant NAME     Debian variant (only bookworm is supported: bookworm)
  --platform VALUE   Optional docker build --platform value
  --no-cache         Disable the Docker build cache
  --save PATH        Save the image tar to PATH (directory or file)
  -h, --help         Show this help

Environment:
  IMAGE_NAME               Default image name: ivorysql-highgobase
  IVORYSQL_VERSION         Default IvorySQL version: 5.6
  USE_CHINA_MIRROR         true to use the USTC Debian mirror
  INSTALL_ORACLE_CLIENT    false to skip Oracle Instant Client and oracle_fdw
  BUILD_JOBS               Parallel C/C++ make jobs (auto or integer; default: auto)
  CARGO_BUILD_JOBS         Parallel cargo jobs (auto or integer; default: auto)
  RUST_VERSION             Rust toolchain version (default: 1.97.1)
  RUSTUP_DIST_SERVER       Optional rustup distribution mirror
  RUSTUP_UPDATE_ROOT       Optional rustup updater mirror
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--tag)
			[[ -n "${2:-}" ]] || { echo "ERROR: --tag requires a value" >&2; exit 2; }
			TAG="$2"
			shift 2
			;;
		--variant)
			[[ -n "${2:-}" ]] || { echo "ERROR: --variant requires a value" >&2; exit 2; }
			VARIANT="$2"
			shift 2
			;;
		--platform)
			[[ -n "${2:-}" ]] || { echo "ERROR: --platform requires a value" >&2; exit 2; }
			PLATFORM="$2"
			shift 2
			;;
		--no-cache)
			NO_CACHE=true
			shift
			;;
		--save)
			[[ -n "${2:-}" ]] || { echo "ERROR: --save requires a value" >&2; exit 2; }
			SAVE_TAR="$2"
			shift 2
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			echo "ERROR: unknown argument: $1" >&2
			usage >&2
			exit 2
			;;
	esac
done

if [[ "$VARIANT" != "bookworm" ]]; then
	echo "ERROR: this standalone image currently supports only the bookworm variant." >&2
	exit 2
fi
if [[ "$IVORYSQL_VERSION" != "5.6" ]]; then
	echo "ERROR: this standalone image currently supports only IvorySQL 5.6." >&2
	exit 2
fi

DOCKERFILE="$ROOT_DIR/5/$VARIANT/Dockerfile"
if [[ ! -f "$DOCKERFILE" ]]; then
	echo "ERROR: missing Dockerfile: $DOCKERFILE" >&2
	exit 1
fi

command -v docker >/dev/null 2>&1 || {
	echo "ERROR: docker is required." >&2
	exit 1
}

# Cache mounts in the Dockerfile require BuildKit.
export DOCKER_BUILDKIT=1

# Pick conservative but useful parallelism from the Docker daemon's actual
# CPU and memory limits. Explicit BUILD_JOBS/CARGO_BUILD_JOBS values still win.
resolve_auto_jobs() {
	local info ncpu mem_bytes mem_mb build_jobs cargo_jobs

	info="$(docker info --format '{{.NCPU}} {{.MemTotal}}' 2>/dev/null || true)"
	read -r ncpu mem_bytes <<< "${info:-}"
	[[ "${ncpu:-}" =~ ^[1-9][0-9]*$ ]] || ncpu=2
	[[ "${mem_bytes:-}" =~ ^[0-9]+$ ]] || mem_bytes=0

	if [[ "$mem_bytes" -gt 0 ]]; then
		mem_mb=$((mem_bytes / 1024 / 1024))
		if [[ "$mem_mb" -gt 2048 ]]; then
			# Reserve 2 GiB for the OS/cache, then budget 1.5 GiB per C/C++
			# job and 3 GiB per Rust/Cargo job.
			build_jobs=$(((mem_mb - 2048) / 1536))
			cargo_jobs=$(((mem_mb - 2048) / 3072))
		else
			build_jobs=1
			cargo_jobs=1
		fi
	else
		# If MemTotal is unavailable, keep the old conservative defaults.
		build_jobs=2
		cargo_jobs=2
	fi

	[[ "$build_jobs" -ge 1 ]] || build_jobs=1
	[[ "$cargo_jobs" -ge 1 ]] || cargo_jobs=1
	[[ "$build_jobs" -le "$ncpu" ]] || build_jobs="$ncpu"
	[[ "$cargo_jobs" -le "$ncpu" ]] || cargo_jobs="$ncpu"
	[[ "$build_jobs" -le 16 ]] || build_jobs=16
	[[ "$cargo_jobs" -le 8 ]] || cargo_jobs=8

	printf '%s %s\n' "$build_jobs" "$cargo_jobs"
}

if [[ "$BUILD_JOBS" == "auto" || "$CARGO_BUILD_JOBS" == "auto" ]]; then
	read -r auto_build_jobs auto_cargo_jobs <<< "$(resolve_auto_jobs)"
	[[ "$BUILD_JOBS" == "auto" ]] && BUILD_JOBS="$auto_build_jobs"
	[[ "$CARGO_BUILD_JOBS" == "auto" ]] && CARGO_BUILD_JOBS="$auto_cargo_jobs"
fi
if [[ ! "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
	echo "ERROR: BUILD_JOBS must be 'auto' or a positive integer." >&2
	exit 2
fi
if [[ ! "$CARGO_BUILD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
	echo "ERROR: CARGO_BUILD_JOBS must be 'auto' or a positive integer." >&2
	exit 2
fi

read_extensions_value() {
	local name="$1"
	sed -n "s/^${name}=//p" "$ROOT_DIR/extensions.env" | tr -d '\r' | tail -n 1
}

GIT_BASE_URL="${GIT_BASE_URL:-$(source "$ROOT_DIR/extensions.env"; printf '%s' "$GIT_BASE_URL")}"
GIT_BASE_URL="${GIT_BASE_URL:-http://192.168.95.7}"
GIT_BASE_URL="${GIT_BASE_URL%/}"

PGRX_019_VERSION="${PGRX_019_VERSION:-$(read_extensions_value PGRX_019_VERSION)}"
PGRX_016_VERSION="${PGRX_016_VERSION:-$(read_extensions_value PGRX_016_VERSION)}"
if [[ -z "$PGRX_019_VERSION" || -z "$PGRX_016_VERSION" ]]; then
	echo "ERROR: pgrx versions are missing from extensions.env" >&2
	exit 2
fi

echo "==> Build parallelism: BUILD_JOBS=$BUILD_JOBS CARGO_BUILD_JOBS=$CARGO_BUILD_JOBS"

args=(
	build
	-f "$DOCKERFILE"
	--build-arg "IVORY_VERSION=$IVORYSQL_VERSION"
	--build-arg "USE_CHINA_MIRROR=$USE_CHINA_MIRROR"
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT"
	--build-arg "BUILD_JOBS=$BUILD_JOBS"
	--build-arg "CARGO_BUILD_JOBS=$CARGO_BUILD_JOBS"
	--build-arg "PGRX_019_VERSION=$PGRX_019_VERSION"
	--build-arg "PGRX_016_VERSION=$PGRX_016_VERSION"
	--build-arg "RUST_VERSION=$RUST_VERSION"
	--build-arg "RUSTUP_DIST_SERVER=$RUSTUP_DIST_SERVER"
	--build-arg "RUSTUP_UPDATE_ROOT=$RUSTUP_UPDATE_ROOT"
	--build-arg "GIT_BASE_URL=$GIT_BASE_URL"
	--build-arg "IVORYSQL_REF=$IVORYSQL_REF"
	-t "$IMAGE_NAME:$TAG"
	-t "$IMAGE_NAME:$TAG-$VARIANT"
	-t "$IMAGE_NAME:latest"
)

if [[ -n "$PLATFORM" ]]; then
	args+=(--platform "$PLATFORM")
fi
if [[ "$NO_CACHE" == "true" ]]; then
	args+=(--no-cache)
fi
args+=("$ROOT_DIR")

echo "==> Building $IMAGE_NAME:$TAG from $DOCKERFILE"
docker "${args[@]}"

if [[ -n "$SAVE_TAR" ]]; then
	if [[ "$SAVE_TAR" == */ ]]; then
		SAVE_TAR="${SAVE_TAR%/}/${IMAGE_NAME//\//_}-$TAG.tar"
	elif [[ -d "$SAVE_TAR" ]]; then
		SAVE_TAR="$SAVE_TAR/${IMAGE_NAME//\//_}-$TAG.tar"
	fi
	mkdir -p "$(dirname "$SAVE_TAR")"
	echo "==> Saving $IMAGE_NAME:$TAG to $SAVE_TAR"
	docker save "$IMAGE_NAME:$TAG" -o "$SAVE_TAR"
fi

echo "==> Built images:"
echo "    $IMAGE_NAME:$TAG"
echo "    $IMAGE_NAME:$TAG-$VARIANT"
echo "    $IMAGE_NAME:latest"
