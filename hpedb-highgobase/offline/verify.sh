#!/usr/bin/env bash
# Structural checks that do not require a full image build.
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
BUILD_BASE="${BUILD_BASE:-hpedb-highgobase-build-base:1.0.4}"
RUNTIME_BASE="${RUNTIME_BASE:-hpedb-highgobase-runtime-base:1.0.4}"
CHECK_BUILDX="${CHECK_BUILDX:-true}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# shellcheck disable=SC1091
source "$ROOT_DIR/extensions.env"

log "Checking shell syntax"
for f in \
	"$ROOT_DIR/build-extensions.sh" \
	"$ROOT_DIR/build-extras.sh" \
	"$OFFLINE_DIR/prepare-sources.sh" \
	"$OFFLINE_DIR/build-base.sh" \
	"$OFFLINE_DIR/build.sh" \
	"$OFFLINE_DIR/export-bundle.sh"; do
	bash -n "$f"
done

log "Checking the online base-image stage"
[[ -f "$OFFLINE_DIR/base/Dockerfile.toolchain" ]] \
	|| die "missing offline/base/Dockerfile.toolchain"
grep -q 'Dockerfile.toolchain' "$OFFLINE_DIR/build-base.sh" \
	|| die "build-base.sh does not use Dockerfile.toolchain"
grep -q -- '--target builder' "$OFFLINE_DIR/build-base.sh" \
	|| die "build-base.sh does not warm the vendor-driven builder stage"
if grep -q 'ROOT_DIR/5/bookworm/Dockerfile' "$OFFLINE_DIR/build-base.sh"; then
	die "build-base.sh must not build the network-cloning Dockerfile"
fi

log "Checking that prepare-sources.sh is manual only"
if grep -Rq 'prepare-sources.sh' \
	"$ROOT_DIR/build.sh" "$OFFLINE_DIR/build.sh" "$OFFLINE_DIR/build-base.sh" \
	"$OFFLINE_DIR/5" "$OFFLINE_DIR/patroni"; then
	die "prepare-sources.sh must never be invoked by the build"
fi

log "Checking source profile wiring"
[[ -f "$OFFLINE_DIR/sources.conf" ]] || die "missing offline/sources.conf"
grep -q 'SOURCE_PROFILE' "$OFFLINE_DIR/sources.conf" \
	|| die "sources.conf does not define SOURCE_PROFILE"
grep -q 'sources.conf' "$OFFLINE_DIR/prepare-sources.sh" \
	|| die "prepare-sources.sh does not read sources.conf"
grep -q 'sources.conf' "$ROOT_DIR/build.sh" \
	|| die "build.sh does not read sources.conf"

log "Checking offline Dockerfile invariants"
grep -q 'CARGO_NET_OFFLINE=\$CARGO_NET_OFFLINE' "$OFFLINE_DIR/5/bookworm/Dockerfile" \
	|| die "CARGO_NET_OFFLINE is not parameterized"
grep -q 'VENDOR_DIR=/opt/vendor' "$OFFLINE_DIR/5/bookworm/Dockerfile" \
	|| die "VENDOR_DIR is not set"
grep -q -- '--network=none' "$OFFLINE_DIR/build.sh" \
	|| die "build.sh does not force --network=none"
if grep -nE 'git clone|curl |wget |apt-get |cargo install' \
	"$OFFLINE_DIR/5/bookworm/Dockerfile"; then
	die "offline Dockerfile still downloads something"
fi

if [[ "$CHECK_BUILDX" == "true" ]]; then
	if [[ ! -s "$OFFLINE_DIR/vendor/SOURCES.tsv" ]]; then
		log "Skipping docker buildx --check (offline/vendor is empty)"
	elif ! docker image inspect "$BUILD_BASE" >/dev/null 2>&1 || \
	   ! docker image inspect "$RUNTIME_BASE" >/dev/null 2>&1; then
		log "Skipping docker buildx --check (base images are not built yet)"
	else
		log "Running docker buildx --check"
		docker buildx build --check \
			-f "$OFFLINE_DIR/5/bookworm/Dockerfile" \
			--build-arg "BUILD_BASE_IMAGE=$BUILD_BASE" \
			--build-arg "RUNTIME_BASE_IMAGE=$RUNTIME_BASE" \
			--build-arg "IVORY_VERSION=$IVORYSQL_VERSION" \
			--build-arg "HPEDB_VERSION=$HPEDB_VERSION" \
			"$ROOT_DIR"
		docker buildx build --check \
			-f "$OFFLINE_DIR/patroni/Dockerfile" \
			--build-arg "BASE_IMAGE=hpedb-highgobase:1.0.4" \
			"$ROOT_DIR"
	fi
fi

log "Offline layout checks passed"
