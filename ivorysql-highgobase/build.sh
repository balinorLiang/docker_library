#!/usr/bin/env bash
set -Eeuo pipefail

# Build the standalone HighgoBase-compatible IvorySQL 5.6 image.
#
# The upstream docker_library/5 directory is intentionally left untouched.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE_NAME="${IMAGE_NAME:-ivorysql-highgobase}"
IVORYSQL_VERSION="${IVORYSQL_VERSION:-5.6}"
VARIANT="${VARIANT:-bookworm}"
TAG="${TAG:-$IVORYSQL_VERSION}"
USE_CHINA_MIRROR="${USE_CHINA_MIRROR:-false}"
INSTALL_ORACLE_CLIENT="${INSTALL_ORACLE_CLIENT:-true}"
BUILD_JOBS="${BUILD_JOBS:-2}"
CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-$BUILD_JOBS}"
RUST_VERSION="${RUST_VERSION:-1.97.1}"
RUSTUP_DIST_SERVER="${RUSTUP_DIST_SERVER:-https://static.rust-lang.org}"
RUSTUP_UPDATE_ROOT="${RUSTUP_UPDATE_ROOT:-https://static.rust-lang.org/rustup}"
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
  BUILD_JOBS               Parallel C/C++ make jobs (default: 2)
  CARGO_BUILD_JOBS         Parallel cargo jobs (default: BUILD_JOBS)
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

args=(
	build
	-f "$DOCKERFILE"
	--build-arg "IVORY_VERSION=$IVORYSQL_VERSION"
	--build-arg "USE_CHINA_MIRROR=$USE_CHINA_MIRROR"
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT"
	--build-arg "BUILD_JOBS=$BUILD_JOBS"
	--build-arg "CARGO_BUILD_JOBS=$CARGO_BUILD_JOBS"
	--build-arg "RUST_VERSION=$RUST_VERSION"
	--build-arg "RUSTUP_DIST_SERVER=$RUSTUP_DIST_SERVER"
	--build-arg "RUSTUP_UPDATE_ROOT=$RUSTUP_UPDATE_ROOT"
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
