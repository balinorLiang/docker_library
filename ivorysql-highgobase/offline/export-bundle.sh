#!/usr/bin/env bash
# Online-side helper: package the source bundle and base images for transfer.
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
NAME="$(basename "$ROOT_DIR")"
VERSION="${VERSION:-5.6}"
BUILD_BASE="${BUILD_BASE:-ivorysql-highgobase-build-base:5.6}"
RUNTIME_BASE="${RUNTIME_BASE:-ivorysql-highgobase-runtime-base:5.6}"
OUT="${1:-$OFFLINE_DIR/dist}"
INCLUDE_IMAGES="${INCLUDE_IMAGES:-true}"
INCLUDE_FINAL="${INCLUDE_FINAL:-false}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[[ -s "$OFFLINE_DIR/vendor/SOURCES.tsv" ]] || die "run offline/prepare-sources.sh first"
mkdir -p "$OUT/images"

if [[ "$INCLUDE_IMAGES" == "true" ]]; then
	log "Saving base images"
	for image in "$BUILD_BASE" "$RUNTIME_BASE"; do
		docker image inspect "$image" >/dev/null 2>&1 || die "missing image: $image"
	done
	docker save "$BUILD_BASE" "$RUNTIME_BASE" -o "$OUT/images/$NAME-base-images.tar"
fi

if [[ "$INCLUDE_FINAL" == "true" ]]; then
	log "Saving final images"
	for image in "$NAME:$VERSION" "$NAME-ha:$VERSION"; do
		docker image inspect "$image" >/dev/null 2>&1 || die "missing image: $image"
	done
	docker save "$NAME:$VERSION" "$NAME-ha:$VERSION" -o "$OUT/images/$NAME-final-images.tar"
fi

log "Packing repository + vendor bundle"
tar -C "$ROOT_DIR" \
	--exclude=.git \
	--exclude=offline/.work \
	--exclude=offline/dist \
	--exclude=hpedb.tar \
	-czf "$OUT/$NAME-offline-src.tar.gz" .

(
	cd "$OUT"
	files=("$NAME-offline-src.tar.gz")
	if compgen -G "images/*.tar" >/dev/null 2>&1; then
		files+=(images/*.tar)
	fi
	sha256sum "${files[@]}" > SHA256SUMS
)

log "Bundle ready: $OUT"
du -sh "$OUT" "$OUT"/* 2>/dev/null || true