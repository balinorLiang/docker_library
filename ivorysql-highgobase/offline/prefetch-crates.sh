#!/usr/bin/env bash
# Online-phase helper: runs inside offline/base/Dockerfile.toolchain only.
#
# Downloads every crate the Rust extensions need into $CARGO_HOME.  It never
# compiles project code; the air-gapped build does that with --network=none.
set -Eeuo pipefail

VENDOR_DIR="${VENDOR_DIR:-/opt/vendor}"
CRATES_TSV="${CRATES_TSV:-/opt/ivorysql-base/crates.tsv}"
WORK="${WORK:-/tmp/prefetch-crates}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

command -v cargo >/dev/null 2>&1 || die "cargo not found in PATH"
[ -s "$CRATES_TSV" ] || die "missing crate list: $CRATES_TSV"
[ -s "$VENDOR_DIR/SOURCES.tsv" ] || die "missing vendor manifest: $VENDOR_DIR/SOURCES.tsv"

rm -rf "$WORK"
mkdir -p "$WORK"

while read -r name subdir features; do
	case "${name:-}" in
		''|\#*) continue ;;
	esac
	subdir="${subdir:-.}"
	features="${features:-}"

	archive="$(awk -F'\t' -v n="$name" '$1 == n { print $2; exit }' "$VENDOR_DIR/SOURCES.tsv")"
	[ -n "$archive" ] || die "no vendored source for $name in $VENDOR_DIR/SOURCES.tsv"
	[ -f "$VENDOR_DIR/$archive" ] || die "missing vendored source: $VENDOR_DIR/$archive"

	dest="$WORK/$name"
	mkdir -p "$dest"
	log "Prefetching crates for $name ($archive, subdir=$subdir, features=${features:-default})"
	tar --extract --file "$VENDOR_DIR/$archive" --directory "$dest" --strip-components 1

	[ -f "$dest/$subdir/Cargo.toml" ] || die "missing $dest/$subdir/Cargo.toml"

	(
		cd "$dest/$subdir"
		args=(fetch)
		[ -z "$features" ] || args+=(--features "$features")
		lock_dir="$(dirname "$(cargo locate-project --workspace --message-format plain)")"
		if [ -f "$lock_dir/Cargo.lock" ]; then
			cargo "${args[@]}" --locked
		else
			cargo "${args[@]}"
		fi
	)
	rm -rf "$dest"
done < "$CRATES_TSV"

rm -rf "$WORK"
log "Cargo cache ready: ${CARGO_HOME:-$HOME/.cargo}"
du -sh "${CARGO_HOME:-$HOME/.cargo}" 2>/dev/null || true
