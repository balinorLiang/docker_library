#!/usr/bin/env bash
# Step 1, on the internet-connected machine: build the single base image.
#
# It downloads apt packages, Rust, ANTLR, the Oracle Instant Client, gosu,
# cargo-pgrx, the crates of every Rust extension and the Patroni wheelhouse.
# It does not need - and never writes - offline/vendor: to resolve crates it
# clones the pinned repositories into a throwaway directory inside the build.
# The internal network machine fetches the sources and compiles them.
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
BASE_IMAGE="${BASE_IMAGE:-highgobase-base:ivorysql5.6-hpedb104}"
RUNTIME_BASE_IMAGE="${RUNTIME_BASE_IMAGE:-highgobase-runtime-base:ivorysql5.6-hpedb104}"
GIT_BASE_URL="${GIT_BASE_URL:-https://github.com}"
GIT_BASE_URL="${GIT_BASE_URL%/}"
CARGO_MIRROR="${CARGO_MIRROR:-sparse+https://mirrors.ustc.edu.cn/crates.io-index/}"
PATRONI_VERSION="${PATRONI_VERSION:-4.1.5}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
RUST_VERSION="${RUST_VERSION:-1.97.1}"
INSTALL_ORACLE_CLIENT="${INSTALL_ORACLE_CLIENT:-true}"
USE_CHINA_MIRROR="${USE_CHINA_MIRROR:-false}"

# shellcheck disable=SC1091
source "$ROOT_DIR/extensions.env"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

log "Building base image $BASE_IMAGE (dependencies only, no project compile)"
docker buildx build \
	--network=host --allow=network.host --load --progress=plain \
	--target toolchain \
	-f "$OFFLINE_DIR/base/Dockerfile.toolchain" \
	--build-arg "GIT_BASE_URL=$GIT_BASE_URL" \
	--build-arg "CARGO_MIRROR=$CARGO_MIRROR" \
	--build-arg "PATRONI_VERSION=$PATRONI_VERSION" \
	--build-arg "USE_CHINA_MIRROR=$USE_CHINA_MIRROR" \
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT" \
	--build-arg "BUILD_JOBS=$BUILD_JOBS" \
	--build-arg "RUST_VERSION=$RUST_VERSION" \
	--build-arg "PGRX_019_VERSION=$PGRX_019_VERSION" \
	--build-arg "PGRX_016_VERSION=$PGRX_016_VERSION" \
	-t "$BASE_IMAGE" \
	"$ROOT_DIR"

log "Building runtime base image $RUNTIME_BASE_IMAGE"
docker buildx build \
	--load --progress=plain \
	--target runtime \
	-f "$OFFLINE_DIR/base/Dockerfile.toolchain" \
	--build-arg "USE_CHINA_MIRROR=$USE_CHINA_MIRROR" \
	-t "$RUNTIME_BASE_IMAGE" \
	"$ROOT_DIR"

log "Base images ready"
docker image inspect "$BASE_IMAGE" --format '{{.RepoTags}} {{.Id}} {{.Size}}'
docker image inspect "$RUNTIME_BASE_IMAGE" --format '{{.RepoTags}} {{.Id}} {{.Size}}'
