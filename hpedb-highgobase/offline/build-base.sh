#!/usr/bin/env bash
# Online-only: build the toolchain, warm builder and runtime base images.
#
# This phase is the only one allowed to reach the network.  It never fetches
# project sources: HPEDB and every extension are compiled from
# offline/vendor/<name>-<version>.tar produced by the manual source step.
# The warm builder image bakes the Cargo registry/target caches into image
# layers so the air-gapped phase can run with CARGO_NET_OFFLINE=true.
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
TOOLCHAIN="${TOOLCHAIN:-hpedb-highgobase-toolchain:1.0.4}"
BUILD_BASE="${BUILD_BASE:-hpedb-highgobase-build-base:1.0.4}"
RUNTIME_BASE="${RUNTIME_BASE:-hpedb-highgobase-runtime-base:1.0.4}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"
RUST_VERSION="${RUST_VERSION:-1.97.1}"
INSTALL_ORACLE_CLIENT="${INSTALL_ORACLE_CLIENT:-true}"
USE_CHINA_MIRROR="${USE_CHINA_MIRROR:-false}"
TOOLCHAIN_ONLY="${TOOLCHAIN_ONLY:-false}"

if [[ -f "$OFFLINE_DIR/sources.conf" ]]; then
	# shellcheck disable=SC1091
	source "$OFFLINE_DIR/sources.conf"
fi

# shellcheck disable=SC1091
source "$ROOT_DIR/extensions.env"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

log "Building toolchain image $TOOLCHAIN"
docker buildx build \
	--network=host --allow=network.host --load --progress=plain \
	-f "$OFFLINE_DIR/base/Dockerfile.toolchain" \
	--build-arg "USE_CHINA_MIRROR=$USE_CHINA_MIRROR" \
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT" \
	--build-arg "BUILD_JOBS=$BUILD_JOBS" \
	--build-arg "RUST_VERSION=$RUST_VERSION" \
	--build-arg "PGRX_019_VERSION=$PGRX_019_VERSION" \
	--build-arg "PGRX_016_VERSION=$PGRX_016_VERSION" \
	-t "$TOOLCHAIN" \
	"$ROOT_DIR"

if [[ "$TOOLCHAIN_ONLY" == "true" ]]; then
	log "Toolchain image ready (TOOLCHAIN_ONLY=true)"
	docker image inspect "$TOOLCHAIN" --format '{{.RepoTags}} {{.Id}} {{.Size}}'
	exit 0
fi

[[ -s "$OFFLINE_DIR/vendor/SOURCES.tsv" ]] || die "run the manual source step first (offline/vendor is empty)"

# Build the vendor-driven builder stage online once so the Cargo registry,
# pgrx homes and target directories are part of the image filesystem.
log "Warming $BUILD_BASE from offline/vendor"
docker buildx build \
	--network=host --allow=network.host --load --progress=plain \
	--target builder \
	-f "$OFFLINE_DIR/5/bookworm/Dockerfile" \
	--build-arg "BUILD_BASE_IMAGE=$TOOLCHAIN" \
	--build-arg "RUNTIME_BASE_IMAGE=debian:bookworm-slim" \
	--build-arg "CARGO_NET_OFFLINE=false" \
	--build-arg "IVORY_VERSION=$IVORYSQL_VERSION" \
	--build-arg "HPEDB_VERSION=$HPEDB_VERSION" \
	--build-arg "BUILD_JOBS=$BUILD_JOBS" \
	--build-arg "CARGO_BUILD_JOBS=$CARGO_BUILD_JOBS" \
	--build-arg "PGRX_019_VERSION=$PGRX_019_VERSION" \
	--build-arg "PGRX_016_VERSION=$PGRX_016_VERSION" \
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT" \
	-t "$BUILD_BASE" \
	"$ROOT_DIR"

log "Building $RUNTIME_BASE"
docker buildx build \
	--load \
	-f "$OFFLINE_DIR/base/Dockerfile.runtime" \
	--build-arg "BUILDER_IMAGE=$TOOLCHAIN" \
	-t "$RUNTIME_BASE" \
	"$OFFLINE_DIR/base"

log "Base images ready"
docker image inspect "$TOOLCHAIN" --format '{{.RepoTags}} {{.Id}} {{.Size}}'
docker image inspect "$BUILD_BASE" --format '{{.RepoTags}} {{.Id}} {{.Size}}'
docker image inspect "$RUNTIME_BASE" --format '{{.RepoTags}} {{.Id}} {{.Size}}'
