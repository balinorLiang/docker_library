#!/usr/bin/env bash
# Online-phase helper: runs inside offline/base/Dockerfile.toolchain only.
#
# Downloads every crate the Rust extensions need into $CARGO_HOME.  It never
# compiles project code and never writes to offline/vendor; the internal
# machine compiles from vendor with --network=none.
#
# Where the manifests come from:
#   MODE=git     clone each repository from GIT_BASE_URL at the ref pinned in
#                sources.tsv (default; no local sources needed)
#   MODE=vendor  extract offline/vendor/<name>-<version>.tar instead
set -Eeuo pipefail

MODE="${MODE:-git}"
CRATES_TSV="${CRATES_TSV:-/opt/ivorysql-base/crates.tsv}"
SOURCES_TSV="${SOURCES_TSV:-/opt/ivorysql-base/sources.tsv}"
VENDOR_DIR="${VENDOR_DIR:-/opt/vendor}"
GIT_BASE_URL="${GIT_BASE_URL:-https://github.com}"
GIT_BASE_URL="${GIT_BASE_URL%/}"
WORK="${WORK:-/tmp/prefetch-crates}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

command -v cargo >/dev/null 2>&1 || die "cargo not found in PATH"
command -v git >/dev/null 2>&1 || die "git not found in PATH"
[ -s "$CRATES_TSV" ] || die "missing crate list: $CRATES_TSV"
[ "$MODE" = "vendor" ] || [ -s "$SOURCES_TSV" ] || die "missing source manifest: $SOURCES_TSV"

rm -rf "$WORK"
mkdir -p "$WORK"

repo_url() {
	local url="$1"
	case "$url" in
		*://*|/*|*@*:*)
			printf '%s\n' "$url"
			;;
		*)
			printf '%s/%s.git\n' "$GIT_BASE_URL" "${url%.git}"
			;;
	esac
}

source_field() {
	awk -F'|' -v n="$1" -v f="$2" '$1 == n { print $f; exit }' "$SOURCES_TSV"
}

fetch_source() {
	local name="$1" dest="$2" archive repo ref kind url
	if [ "$MODE" = "vendor" ]; then
		[ -s "$VENDOR_DIR/SOURCES.tsv" ] || die "missing vendor manifest: $VENDOR_DIR/SOURCES.tsv"
		archive="$(awk -F'\t' -v n="$name" '$1 == n { print $2; exit }' "$VENDOR_DIR/SOURCES.tsv")"
		[ -n "$archive" ] || die "no vendored source for $name in $VENDOR_DIR/SOURCES.tsv"
		[ -f "$VENDOR_DIR/$archive" ] || die "missing vendored source: $VENDOR_DIR/$archive"
		mkdir -p "$dest"
		tar --extract --file "$VENDOR_DIR/$archive" --directory "$dest" --strip-components 1
		return 0
	fi

	repo="$(source_field "$name" 2)"
	ref="$(source_field "$name" 3)"
	kind="$(source_field "$name" 4)"
	[ -n "$repo" ] || die "no source entry for $name in $SOURCES_TSV"
	[ -n "$ref" ] || die "no ref for $name in $SOURCES_TSV"
	url="$(repo_url "$repo")"
	log "Cloning $name ($url @ $ref) for crate prefetch"
	rm -rf "$dest"
	if [ "$kind" = "commit" ]; then
		git -c advice.detachedHead=false clone --quiet "$url" "$dest"
		git -C "$dest" -c advice.detachedHead=false checkout --quiet "$ref"
	else
		git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$ref" "$url" "$dest"
	fi
}

while read -r name subdir features; do
	case "${name:-}" in
		''|\#*) continue ;;
	esac
	subdir="${subdir:-.}"
	features="${features:-}"

	dest="$WORK/$name"
	log "Prefetching crates for $name (subdir=$subdir, features=${features:-default})"
	fetch_source "$name" "$dest"

	[ -f "$dest/$subdir/Cargo.toml" ] || die "missing $dest/$subdir/Cargo.toml"

	(
		cd "$dest/$subdir"
		# `cargo fetch` does not accept --features. Cargo resolves the union of
		# all workspace features (including optional dependencies) into Cargo.lock,
		# and fetch downloads every package recorded in that lockfile.
		lock_dir="$(dirname "$(cargo locate-project --workspace --message-format plain)")"
		if [ -f "$lock_dir/Cargo.lock" ]; then
			cargo fetch --locked
		else
			cargo fetch
		fi
	)
	rm -rf "$dest"
done < "$CRATES_TSV"

rm -rf "$WORK"
log "Cargo cache ready: ${CARGO_HOME:-$HOME/.cargo}"
du -sh "${CARGO_HOME:-$HOME/.cargo}" 2>/dev/null || true
