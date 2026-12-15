#!/usr/bin/env bash
# Online phase: build the single base image.
#
# This is the only phase allowed to reach the network.  It installs the apt
# packages, Rust, ANTLR, the Oracle Instant Client, gosu and cargo-pgrx, then
# runs `cargo fetch` for every Rust extension.  It never fetches project
# sources and never compiles project code: offline/build.sh does that from
# offline/vendor with --network=none.
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
BASE_IMAGE="${BASE_IMAGE:-hpedb-highgobase-base:1.0.4}"
BUILD_JOBS="${BUILD_JOBS:-$(nproc)}"
RUST_VERSION="${RUST_VERSION:-1.97.1}"
INSTALL_ORACLE_CLIENT="${INSTALL_ORACLE_CLIENT:-true}"
USE_CHINA_MIRROR="${USE_CHINA_MIRROR:-false}"

if [[ -f "$OFFLINE_DIR/sources.conf" ]]; then
	# shellcheck disable=SC1091
	source "$OFFLINE_DIR/sources.conf"
fi

# shellcheck disable=SC1091
source "$ROOT_DIR/extensions.env"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ -s "$OFFLINE_DIR/vendor/SOURCES.tsv" ]] || die "run the manual source step first (offline/vendor is empty)"
[[ -d "$OFFLINE_DIR/vendor/wheels" ]] || die "missing offline/vendor/wheels (run the manual source step)"

log "Building base image $BASE_IMAGE (online: dependencies only, no project compile)"
docker buildx build \
	--network=host --allow=network.host --load --progress=plain \
	-f "$OFFLINE_DIR/base/Dockerfile.toolchain" \
	--build-arg "USE_CHINA_MIRROR=$USE_CHINA_MIRROR" \
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT" \
	--build-arg "BUILD_JOBS=$BUILD_JOBS" \
	--build-arg "RUST_VERSION=$RUST_VERSION" \
	--build-arg "PGRX_019_VERSION=$PGRX_019_VERSION" \
	--build-arg "PGRX_016_VERSION=$PGRX_016_VERSION" \
	-t "$BASE_IMAGE" \
	"$ROOT_DIR"

log "Base image ready"
docker image inspect "$BASE_IMAGE" --format '{{.RepoTags}} {{.Id}} {{.Size}}'
