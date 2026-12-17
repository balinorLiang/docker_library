#!/usr/bin/env bash
# Air-gapped build: no network, no apt, no git, no crates.io, no PyPI index.
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
IMAGE_NAME="${IMAGE_NAME:-hpedb-highgobase}"
VERSION="${VERSION:-1.0.4}"
BASE_IMAGE="${BASE_IMAGE:-highgobase-base:ivorysql5.6-hpedb104}"
RUNTIME_BASE_IMAGE="${RUNTIME_BASE_IMAGE:-highgobase-runtime-base:ivorysql5.6-hpedb104}"
RUST_VERSION="${RUST_VERSION:-1.97.1}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
INSTALL_ORACLE_CLIENT="${INSTALL_ORACLE_CLIENT:-true}"
PATRONI_VERSION="${PATRONI_VERSION:-4.1.5}"
TAG="${TAG:-$VERSION}"
SAVE_TAR="${SAVE_TAR:-}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ -s "$OFFLINE_DIR/vendor/SOURCES.tsv" ]] || die "missing offline/vendor/SOURCES.tsv"
docker image inspect "$BASE_IMAGE" >/dev/null 2>&1 || die "missing base image $BASE_IMAGE"
if ! docker image inspect "$RUNTIME_BASE_IMAGE" >/dev/null 2>&1; then
	log "note: runtime base image $RUNTIME_BASE_IMAGE not found; using $BASE_IMAGE"
	RUNTIME_BASE_IMAGE="$BASE_IMAGE"
fi

# shellcheck disable=SC1091
source "$ROOT_DIR/extensions.env"

log "Building $IMAGE_NAME:$TAG (offline)"
docker buildx build \
	--network=none --load --progress=plain \
	-f "$OFFLINE_DIR/5/bookworm/Dockerfile" \
	--build-arg "BUILD_BASE_IMAGE=$BASE_IMAGE" \
	--build-arg "RUNTIME_BASE_IMAGE=$RUNTIME_BASE_IMAGE" \
	--build-arg "RUST_VERSION=$RUST_VERSION" \
	--build-arg "IVORY_VERSION=$IVORYSQL_VERSION" \
	--build-arg "HPEDB_VERSION=$HPEDB_VERSION" \
	--build-arg "BUILD_JOBS=$BUILD_JOBS" \
	--build-arg "CARGO_BUILD_JOBS=$CARGO_BUILD_JOBS" \
	--build-arg "PGRX_019_VERSION=$PGRX_019_VERSION" \
	--build-arg "PGRX_016_VERSION=$PGRX_016_VERSION" \
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT" \
	-t "$IMAGE_NAME:$TAG" \
	-t "$IMAGE_NAME:$TAG-bookworm" \
	-t "$IMAGE_NAME:latest" \
	"$ROOT_DIR"

log "Building $IMAGE_NAME-ha:$TAG (offline)"
docker buildx build \
	--network=none --load --progress=plain \
	-f "$OFFLINE_DIR/patroni/Dockerfile" \
	--build-arg "BASE_IMAGE=$IMAGE_NAME:$TAG" \
	--build-arg "PATRONI_VERSION=$PATRONI_VERSION" \
	-t "$IMAGE_NAME-ha:$TAG" \
	"$ROOT_DIR"

if [[ -n "$SAVE_TAR" ]]; then
	mkdir -p "$(dirname "$SAVE_TAR")"
	docker save "$IMAGE_NAME:$TAG" "$IMAGE_NAME-ha:$TAG" -o "$SAVE_TAR"
fi

log "Done"
docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}' | grep -E "^${IMAGE_NAME}(-ha)?:" || true
