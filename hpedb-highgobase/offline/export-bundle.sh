#!/usr/bin/env bash
# Online-side helper: package the source bundle and base images for transfer.
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
NAME="$(basename "$ROOT_DIR")"
VERSION="${VERSION:-1.0.4}"
BASE_IMAGE="${BASE_IMAGE:-highgobase-base:ivorysql5.6-hpedb104}"
RUNTIME_BASE_IMAGE="${RUNTIME_BASE_IMAGE:-highgobase-runtime-base:ivorysql5.6-hpedb104}"
OUT="${1:-$OFFLINE_DIR/dist}"
INCLUDE_IMAGES="${INCLUDE_IMAGES:-true}"
INCLUDE_FINAL="${INCLUDE_FINAL:-false}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

if [[ ! -s "$OFFLINE_DIR/vendor/SOURCES.tsv" ]]; then
	log "note: offline/vendor is empty; the bundle will only carry the base image"
fi
mkdir -p "$OUT/images"

if [[ "$INCLUDE_IMAGES" == "true" ]]; then
	log "Saving base images"
	docker image inspect "$BASE_IMAGE" >/dev/null 2>&1 || die "missing image: $BASE_IMAGE"
	images=("$BASE_IMAGE")
	if docker image inspect "$RUNTIME_BASE_IMAGE" >/dev/null 2>&1; then
		images+=("$RUNTIME_BASE_IMAGE")
	else
		log "note: runtime base image $RUNTIME_BASE_IMAGE not found; saving only $BASE_IMAGE"
	fi
	docker save "${images[@]}" -o "$OUT/images/$NAME-base-image.tar"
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
