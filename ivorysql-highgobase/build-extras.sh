#!/usr/bin/env bash
set -Eeuo pipefail

# Extra components layered on top of the base ivorysql-highgobase build:
#   - Groonga (source build; pgroonga 4.x requires groonga >= 14.1, which is
#     newer than the Debian bookworm package)
#   - pgroonga (multilingual full-text search, PostgreSQL 18 support since 4.0.4)
#   - pgvectorscale (DiskANN vector indexing, PostgreSQL 18 support since 0.9.0)
#   - pgBackRest (backup tool; PostgreSQL 18 support since 2.55, built from
#     source because the Debian package is too old)
#
# This script is intentionally separate from build-extensions.sh so the
# expensive cached extension phases are not invalidated when this list grows.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/extensions.env"

# Version pins for the extra components. They live here (not in
# extensions.env) so the cached COPY of build-extensions.sh/extensions.env and
# every extension phase after it stay valid.
PGVECTORSCALE_VERSION="${PGVECTORSCALE_VERSION:-0.9.1}"
PGVECTORSCALE_EXT_VERSION="${PGVECTORSCALE_EXT_VERSION:-0.9.1}"
PGROONGA_VERSION="${PGROONGA_VERSION:-4.0.9}"
PGROONGA_EXT_VERSION="${PGROONGA_EXT_VERSION:-4.0.9}"
GROONGA_VERSION="${GROONGA_VERSION:-16.1.5}"
PGBACKREST_VERSION="${PGBACKREST_VERSION:-2.59.1}"

PG_PREFIX="${PG_PREFIX:-/var/local/ivorysql/ivorysql-5}"
SRC="${EXT_SRC_DIR:-/usr/src/ivory-ext}"
# Offline builds set VENDOR_DIR (see offline/README.zh-CN.md).
VENDOR_DIR="${VENDOR_DIR:-}"
GIT_BASE_URL="${GIT_BASE_URL:-http://192.168.95.7}"
GIT_BASE_URL="${GIT_BASE_URL%/}"
REAL_PG_CONFIG="${PG_CONFIG:-$PG_PREFIX/bin/pg_config}"
if [ "$REAL_PG_CONFIG" = "$SRC/pg_config" ]; then
	REAL_PG_CONFIG="$PG_PREFIX/bin/pg_config"
fi
if [ ! -x "$REAL_PG_CONFIG" ]; then
	printf 'ERROR: pg_config not found or not executable: %s\n' "$REAL_PG_CONFIG" >&2
	exit 1
fi

# Same pg_config wrapper as build-extensions.sh: expose only the PostgreSQL
# version so build systems do not mistake "IvorySQL 5.6" for the server version.
mkdir -p "$SRC"
cat > "$SRC/pg_config" <<'PG_CONFIG_WRAPPER'
#!/bin/sh
set -eu
real='@REAL_PG_CONFIG@'
if [ "${1:-}" = "--version" ]; then
	ver="$("$real" --version)"
	case "$ver" in
		PostgreSQL*) printf '%s\n' "$ver" | sed -E 's/^(PostgreSQL [0-9]+\.[0-9]+).*/\1/' ;;
		*) printf '%s\n' "$ver" ;;
	esac
	exit 0
fi
exec "$real" "$@"
PG_CONFIG_WRAPPER
sed -i "s|@REAL_PG_CONFIG@|$REAL_PG_CONFIG|" "$SRC/pg_config"
chmod +x "$SRC/pg_config"
PG_CONFIG="$SRC/pg_config"
export PG_CONFIG

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

repo_url() {
	local url="$1"
	local path
	case "$url" in
		https://github.com/*)
			path="${url#https://github.com/}"
			path="${path%.git}"
			printf '%s/%s.git\n' "$GIT_BASE_URL" "$path"
			;;
		*://*|/*)
			printf '%s\n' "$url"
			;;
		*)
			path="${url%.git}"
			printf '%s/%s.git\n' "$GIT_BASE_URL" "$path"
			;;
	esac
}

git_clone() {
	if [ "$GIT_BASE_URL" = "https://github.com" ]; then
		git -c advice.detachedHead=false "$@"
	else
		git -c advice.detachedHead=false \
			-c "url.$GIT_BASE_URL/.insteadOf=https://github.com/" "$@"
	fi
}

vendor_extract() {
	local name="$1"
	local dest="$2"
	local manifest="$VENDOR_DIR/SOURCES.tsv"
	local archive

	[ -f "$manifest" ] || die "vendor manifest not found: $manifest"
	archive="$(awk -F'\t' -v n="$name" '$1 == n { print $2; exit }' "$manifest")"
	[ -n "$archive" ] || die "no vendored source for $name in $manifest"
	[ -f "$VENDOR_DIR/$archive" ] || die "vendored source missing: $VENDOR_DIR/$archive"

	log "Extracting $name from vendor ($archive)"
	rm -rf "$dest"
	mkdir -p "$dest"
	tar --extract --file "$VENDOR_DIR/$archive" --directory "$dest" --strip-components 1
}

clone_ref() {
	local name="$1" url="$2" ref="$3" dest="$SRC/$1"
	if [ -n "$VENDOR_DIR" ]; then
		vendor_extract "$name" "$dest"
		return 0
	fi
	url="$(repo_url "$url")"
	log "Fetching $name ($ref)"
	rm -rf "$dest"
	git_clone clone --depth 1 --branch "$ref" "$url" "$dest"
}

build_pgrx() {
	local name="$1" dir="$2" pgrx_version="$3" features="$4"
	local pgrx_root="/opt/cargo-pgrx/$pgrx_version"
	local pgrx_home="/opt/pgrx/$pgrx_version"

	log "Building $name with cargo-pgrx $pgrx_version (features: $features)"
	if [ ! -x "$pgrx_root/bin/cargo-pgrx" ]; then
		cargo install cargo-pgrx --version "$pgrx_version" --locked --root "$pgrx_root"
	fi
	mkdir -p "$pgrx_home"
	(
		export PGRX_HOME="$pgrx_home"
		"$pgrx_root/bin/cargo-pgrx" pgrx init --pg18 "$PG_CONFIG"
		cd "$dir"
		"$pgrx_root/bin/cargo-pgrx" pgrx install \
			--release \
			--no-default-features \
			--features "$features" \
			--pg-config "$PG_CONFIG"
	)
}

check_control() {
	local ext="$1" expected="$2"
	local control="$PG_PREFIX/share/postgresql/extension/$ext.control"
	local actual
	[ -f "$control" ] || die "missing extension control file: $control"
	actual="$(sed -n "s/^default_version *= *'\([^']*\)'.*/\1/p" "$control" | head -n 1)"
	[ "$actual" = "$expected" ] || die "$ext default_version is '$actual', expected '$expected'"
	log "Verified $ext default_version=$actual"
}

build_groonga() {
	log "Building Groonga $GROONGA_VERSION"
	# groonga keeps onigmo and other vendors as git submodules, so a plain
	# shallow clone cannot build.
	if [ -n "$VENDOR_DIR" ]; then
		vendor_extract groonga "$SRC/groonga"
	else
		log "Fetching groonga (v$GROONGA_VERSION)"
		rm -rf "$SRC/groonga"
		groonga_url="$(repo_url https://github.com/groonga/groonga.git)"
		git_clone clone --depth 1 \
			--recurse-submodules --shallow-submodules \
			--branch "v$GROONGA_VERSION" "$groonga_url" "$SRC/groonga"
	fi

	# Use bundled dependency tarballs prefetched into the online base image so
	# CMake FetchContent/ExternalProject never reaches github.com offline.
	if [ -d /opt/groonga-vendor ]; then
		cp -a /opt/groonga-vendor/. "$SRC/groonga/vendor/"
	fi

	cmake -S "$SRC/groonga" -B "$SRC/groonga/build" \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$PG_PREFIX" \
		-DBUILD_TESTING=OFF
	cmake --build "$SRC/groonga/build" --parallel "$BUILD_JOBS"
	cmake --install "$SRC/groonga/build"
}

build_pgroonga() {
	log "Building PGroonga $PGROONGA_VERSION"
	clone_ref pgroonga https://github.com/pgroonga/pgroonga.git "$PGROONGA_VERSION"
	export PKG_CONFIG_PATH="$PG_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
	meson setup "$SRC/pgroonga/build" "$SRC/pgroonga" \
		-Dpg_config="$PG_CONFIG" \
		-Dtest=false \
		--buildtype=release
	ninja -C "$SRC/pgroonga/build"
	ninja -C "$SRC/pgroonga/build" install
}

build_pgbackrest() {
	log "Building pgBackRest $PGBACKREST_VERSION"
	clone_ref pgbackrest https://github.com/pgbackrest/pgbackrest.git "release/$PGBACKREST_VERSION"
	export PKG_CONFIG_PATH="$PG_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
	meson setup "$SRC/pgbackrest/build" "$SRC/pgbackrest" \
		--buildtype=release \
		-Dlibssh2=enabled
	ninja -C "$SRC/pgbackrest/build"
	install -m 0755 "$SRC/pgbackrest/build/src/pgbackrest" "$PG_PREFIX/bin/pgbackrest"
}

[ -x "$PG_CONFIG" ] || die "pg_config not found or not executable: $PG_CONFIG"
command -v git >/dev/null 2>&1 || die "git is required"
command -v cargo >/dev/null 2>&1 || die "cargo is required"
command -v cmake >/dev/null 2>&1 || die "cmake is required"
command -v meson >/dev/null 2>&1 || die "meson is required"
command -v ninja >/dev/null 2>&1 || die "ninja is required"

BUILD_JOBS="${BUILD_JOBS:-2}"

log "Building extra components for $("$PG_CONFIG" --version) into $PG_PREFIX"

build_groonga
build_pgroonga

clone_ref pgvectorscale https://github.com/timescale/pgvectorscale.git "$PGVECTORSCALE_VERSION"
build_pgrx pgvectorscale "$SRC/pgvectorscale/pgvectorscale" "$PGRX_016_VERSION" pg18,build_parallel

build_pgbackrest

check_control pgroonga "$PGROONGA_EXT_VERSION"
check_control vectorscale "$PGVECTORSCALE_EXT_VERSION"
PBR_VER="$("$PG_PREFIX/bin/pgbackrest" version | sed -n 's/^pgBackRest \([0-9.]*\).*/\1/p')"
[ "$PBR_VER" = "$PGBACKREST_VERSION" ] || die "pgbackrest version is '$PBR_VER', expected '$PGBACKREST_VERSION'"
log "Verified pgbackrest $PBR_VER"

rm -rf "$SRC"
log "Extra components installed"
