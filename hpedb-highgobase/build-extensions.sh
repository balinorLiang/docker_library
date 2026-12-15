#!/usr/bin/env bash
set -Eeuo pipefail

# Build every PostgreSQL extension shipped by hpedb-highgobase from source.
# The version pins live in extensions.env next to this script.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/extensions.env"

PG_PREFIX="${PG_PREFIX:-/var/local/ivorysql/ivorysql-5}"
SRC="${EXT_SRC_DIR:-/usr/src/ivory-ext}"
# Offline builds set VENDOR_DIR to a directory containing <name>-<version>.tar
# files plus a SOURCES.tsv manifest (see offline/README.zh-CN.md). When unset,
# sources are cloned from GIT_BASE_URL.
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

# HPEDB reports "PostgreSQL 18.7 (IvorySQL 5.7)" from pg_config --version.
# Several extension build systems parse that string and would otherwise treat
# 5.7 as the server version (pg_repack is one example). Use a small wrapper
# that exposes only the PostgreSQL version while delegating every other query.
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
PG_BINDIR="$("$PG_CONFIG" --bindir)"
PG_SHAREDIR="$("$PG_CONFIG" --sharedir)"
BUILD_JOBS="${BUILD_JOBS:-2}"
CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-$BUILD_JOBS}"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-/opt/ivorysql-cargo-target}"
ORACLE_HOME="${ORACLE_HOME:-/opt/ivorysql/oracle}"

export PATH="$SRC:$PG_BINDIR:$PATH"
export PG_CONFIG
export LD_LIBRARY_PATH="$ORACLE_HOME:${LD_LIBRARY_PATH:-}"
export CARGO_BUILD_JOBS
export CARGO_NET_GIT_FETCH_WITH_CLI="${CARGO_NET_GIT_FETCH_WITH_CLI:-true}"
export PGDIR="$PG_PREFIX"
mkdir -p "$CARGO_TARGET_DIR"

log() {
	printf '\n==> %s\n' "$*"
}

die() {
	printf 'ERROR: %s\n' "$*" >&2
	exit 1
}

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
	local name="$1"
	local url="$2"
	local ref="$3"
	local dest="$SRC/$name"

	if [ -n "$VENDOR_DIR" ]; then
		vendor_extract "$name" "$dest"
		return 0
	fi

	url="$(repo_url "$url")"
	log "Fetching $name ($ref)"
	rm -rf "$dest"
	git_clone clone --depth 1 --branch "$ref" "$url" "$dest"
}

fetch_commit() {
	local name="$1"
	local repo="$2"
	local ref="$3"
	local dest="$SRC/$name"

	if [ -n "$VENDOR_DIR" ]; then
		vendor_extract "$name" "$dest"
		return 0
	fi

	repo="$(repo_url "$repo")"
	log "Fetching $name ($ref) from $repo"
	rm -rf "$dest"
	git_clone clone --quiet "$repo" "$dest"
	git -C "$dest" -c advice.detachedHead=false checkout --quiet "$ref"
}

build_pgxs() {
	local name="$1"
	local dir="$2"
	shift 2

	log "Building $name with PGXS"
	make -C "$dir" -j"$BUILD_JOBS" PG_CONFIG="$PG_CONFIG" USE_PGXS=1 "$@"
	make -C "$dir" install PG_CONFIG="$PG_CONFIG" USE_PGXS=1 "$@"
}

check_control() {
	local ext="$1"
	local expected="$2"
	local control="$PG_SHAREDIR/extension/$ext.control"
	local actual

	[ -f "$control" ] || die "missing extension control file: $control"
	actual="$(sed -n "s/^default_version *= *'\([^']*\)'.*/\1/p" "$control" | head -n 1)"
	[ "$actual" = "$expected" ] || die "$ext default_version is '$actual', expected '$expected'"
	log "Verified $ext default_version=$actual"
}

build_pgrx() {
	local name="$1"
	local dir="$2"
	local pgrx_version="$3"
	local features="$4"
	local pgrx_root="/opt/cargo-pgrx/$pgrx_version"
	local pgrx_home="/opt/pgrx/$pgrx_version"

	log "Building $name with cargo-pgrx $pgrx_version (features: $features)"
	if [ ! -x "$pgrx_root/bin/cargo-pgrx" ]; then
		cargo install cargo-pgrx --version "$pgrx_version" --locked --root "$pgrx_root"
	fi

	mkdir -p "$pgrx_home"
	(
		export PGRX_HOME="$pgrx_home"
		# cargo-pgrx 0.19 parses itself as `cargo pgrx <subcommand>`, so the
		# `pgrx` token is required even when the binary is invoked directly.
		"$pgrx_root/bin/cargo-pgrx" pgrx init --pg18 "$PG_CONFIG"
		cd "$dir"
		"$pgrx_root/bin/cargo-pgrx" pgrx install \
			--release \
			--no-default-features \
			--features "$features" \
			--pg-config "$PG_CONFIG"
	)
}

build_postgis() {
	log "Building PostGIS $POSTGIS_VERSION"
	clone_ref postgis https://github.com/postgis/postgis.git "$POSTGIS_VERSION"
	pushd "$SRC/postgis" >/dev/null
	./autogen.sh
	./configure \
		--prefix="$PG_PREFIX" \
		--with-pgconfig="$PG_CONFIG" \
		--with-geosconfig=/usr/bin/geos-config \
		--with-projdir=/usr \
		--with-gdalconfig=/usr/bin/gdal-config \
		--with-protobufdir=/usr \
		--with-sfcgal=/usr/bin/sfcgal-config
	make -j"$BUILD_JOBS"
	make install
	make -C extensions -j"$BUILD_JOBS"
	make -C extensions install
	popd >/dev/null
}

build_pointcloud() {
	log "Building pointcloud $POINTCLOUD_VERSION"
	clone_ref pointcloud https://github.com/pgpointcloud/pointcloud.git "v$POINTCLOUD_VERSION"
	# pointcloud appends the short git hash to POINTCLOUD_VERSION when the
	# checkout has .git metadata, which would produce an extension version
	# such as "1.2.5 1a2b3c4". Remove .git so configure uses Version.config.
	rm -rf "$SRC/pointcloud/.git"
	pushd "$SRC/pointcloud" >/dev/null
	./autogen.sh
	./configure --prefix="$PG_PREFIX" --with-pgconfig="$PG_CONFIG"
	make -j"$BUILD_JOBS"
	make install
	popd >/dev/null
}

build_pgrouting() {
	log "Building pgRouting $PGROUTING_VERSION"
	clone_ref pgrouting https://github.com/pgRouting/pgrouting.git "v$PGROUTING_VERSION"
	pushd "$SRC/pgrouting" >/dev/null
	cmake -S . -B build \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$PG_PREFIX" \
		-DPostgreSQL_ROOT="$PG_PREFIX" \
		-DPOSTGRESQL_PG_CONFIG="$PG_CONFIG"
	cmake --build build --parallel "$BUILD_JOBS"
	cmake --install build
	popd >/dev/null
}

build_timescaledb() {
	log "Building TimescaleDB $TIMESCALEDB_VERSION"
	clone_ref timescaledb https://github.com/timescale/timescaledb.git "$TIMESCALEDB_VERSION"
	pushd "$SRC/timescaledb" >/dev/null
	# IvorySQL exports ExecDeletePrologue/ExecUpdateAct/... from
	# executor/nodeModifyTable.h (upstream PostgreSQL keeps them static).
	# TimescaleDB carries static copies of the same functions in
	# modify_hypertable_exec.c, which then clash with the IvorySQL
	# declarations at compile time. Rename the local static copies; they are
	# only referenced inside that single file.
	sed -i \
		-e 's/\bExecDeletePrologue\b/TsdbExecDeletePrologue/g' \
		-e 's/\bExecDeleteAct\b/TsdbExecDeleteAct/g' \
		-e 's/\bExecDeleteEpilogue\b/TsdbExecDeleteEpilogue/g' \
		-e 's/\bExecUpdatePrologue\b/TsdbExecUpdatePrologue/g' \
		-e 's/\bExecUpdateAct\b/TsdbExecUpdateAct/g' \
		-e 's/\bExecUpdatePrepareSlot\b/TsdbExecUpdatePrepareSlot/g' \
		-e 's/\bExecUpdateEpilogue\b/TsdbExecUpdateEpilogue/g' \
		-e 's/\bExecMergeMatched\b/TsdbExecMergeMatched/g' \
		src/nodes/modify_hypertable_exec.c
	./bootstrap \
		-DCMAKE_BUILD_TYPE=Release \
		-DPG_CONFIG="$PG_CONFIG" \
		-DREGRESS_CHECKS=OFF \
		-DWARNINGS_AS_ERRORS=OFF \
		-DSEND_TELEMETRY_DEFAULT=OFF
	make -C build -j"$BUILD_JOBS"
	make -C build install
	popd >/dev/null
}

build_age() {
	log "Building Apache AGE $AGE_SOURCE_VERSION"
	clone_ref age https://github.com/apache/age.git "PG18/v$AGE_SOURCE_VERSION"
	build_pgxs age "$SRC/age"
}

build_oracle_fdw() {
	if [ -f "$ORACLE_HOME/sdk/include/oci.h" ]; then
		log "Building oracle_fdw $ORACLE_FDW_SOURCE_VERSION"
		clone_ref oracle_fdw https://github.com/laurenz/oracle_fdw.git "ORACLE_FDW_${ORACLE_FDW_SOURCE_VERSION//./_}"
		build_pgxs oracle_fdw "$SRC/oracle_fdw" ORACLE_HOME="$ORACLE_HOME"
	else
		log "Skipping oracle_fdw: Oracle Instant Client SDK was not installed"
	fi
}

build_pgagent() {
	log "Building pgAgent $PGAGENT_VERSION"
	clone_ref pgagent https://github.com/pgadmin-org/pgagent.git "pgagent-$PGAGENT_VERSION"
	pushd "$SRC/pgagent" >/dev/null
	cmake -S . -B build \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX=/usr/local \
		-DPG_CONFIG_PATH="$PG_CONFIG" \
		-DPG_EXTENSION=ON
	cmake --build build --parallel "$BUILD_JOBS"
	cmake --install build
	popd >/dev/null
}

[ -x "$PG_CONFIG" ] || die "pg_config not found or not executable: $PG_CONFIG"
command -v git >/dev/null 2>&1 || die "git is required"
command -v cargo >/dev/null 2>&1 || die "cargo is required"
command -v cmake >/dev/null 2>&1 || die "cmake is required"

mkdir -p "$SRC"
log "Building extensions for $("$PG_CONFIG" --version) into $PG_PREFIX"

phase_core() {
# Supabase/HighgoBase core extensions.
clone_ref pg_net https://github.com/supabase/pg_net.git "v$PG_NET_VERSION"
build_pgxs pg_net "$SRC/pg_net" EXTVERSION="$PG_NET_VERSION"

fetch_commit pgsodium "michelp/pgsodium" "$PGSODIUM_REF"
build_pgxs pgsodium "$SRC/pgsodium"

clone_ref vault https://github.com/supabase/vault.git "v$SUPABASE_VAULT_VERSION"
build_pgxs supabase_vault "$SRC/vault"

clone_ref pgmq https://github.com/pgmq/pgmq.git "v$PGMQ_VERSION"
build_pgxs pgmq "$SRC/pgmq/pgmq-extension"

fetch_commit pgjwt "michelp/pgjwt" "$PGJWT_REF"
build_pgxs pgjwt "$SRC/pgjwt"

fetch_commit pg_hashids "iCyberon/pg_hashids" "$PG_HASHIDS_REF"
build_pgxs pg_hashids "$SRC/pg_hashids"

clone_ref hypopg https://github.com/hypopg/hypopg.git "$HYPOPG_VERSION"
build_pgxs hypopg "$SRC/hypopg"

clone_ref index_advisor https://github.com/supabase/index_advisor.git "v$INDEX_ADVISOR_VERSION"
build_pgxs index_advisor "$SRC/index_advisor"

# C/C++ PostgreSQL extensions installed through PGXS or CMake.
clone_ref pg_cron https://github.com/citusdata/pg_cron.git "v$PG_CRON_VERSION"
build_pgxs pg_cron "$SRC/pg_cron"

clone_ref pg_partman https://github.com/pgpartman/pg_partman.git "v$PG_PARTMAN_VERSION"
build_pgxs pg_partman "$SRC/pg_partman"

clone_ref pgaudit https://github.com/pgaudit/pgaudit.git "$PGAUDIT_VERSION"
build_pgxs pgaudit "$SRC/pgaudit"

clone_ref pgauditlogtofile https://github.com/fmbiete/pgauditlogtofile.git "v$PGAUDITLOGTOFILE_SOURCE_VERSION"
build_pgxs pgauditlogtofile "$SRC/pgauditlogtofile"

clone_ref credcheck https://github.com/HexaCluster/credcheck.git "v$CREDCHECK_VERSION"
build_pgxs credcheck "$SRC/credcheck"

clone_ref pg_hint_plan https://github.com/ossc-db/pg_hint_plan.git "REL18_${PG_HINT_PLAN_VERSION//./_}"
build_pgxs pg_hint_plan "$SRC/pg_hint_plan"

clone_ref pg_qualstats https://github.com/powa-team/pg_qualstats.git "$PG_QUALSTATS_VERSION"
build_pgxs pg_qualstats "$SRC/pg_qualstats"

clone_ref pg_stat_kcache https://github.com/powa-team/pg_stat_kcache.git "REL${PG_STAT_KCACHE_VERSION//./_}"
build_pgxs pg_stat_kcache "$SRC/pg_stat_kcache"

clone_ref pg_track_settings https://github.com/rjuju/pg_track_settings.git "$PG_TRACK_SETTINGS_VERSION"
build_pgxs pg_track_settings "$SRC/pg_track_settings"

clone_ref pg_wait_sampling https://github.com/postgrespro/pg_wait_sampling.git "v$PG_WAIT_SAMPLING_VERSION"
build_pgxs pg_wait_sampling "$SRC/pg_wait_sampling"

clone_ref pglogical https://github.com/2ndQuadrant/pglogical.git "REL${PGLOGICAL_VERSION//./_}"
build_pgxs pglogical "$SRC/pglogical"

clone_ref pgsphere https://github.com/postgrespro/pgsphere.git "$PGSPHERE_VERSION"
build_pgxs pg_sphere "$SRC/pgsphere"

clone_ref pgtap https://github.com/theory/pgtap.git "v$PGTAP_VERSION"
build_pgxs pgtap "$SRC/pgtap"

clone_ref pg_repack https://github.com/reorg/pg_repack.git "ver_$PG_REPACK_VERSION"
build_pgxs pg_repack "$SRC/pg_repack"

clone_ref rum https://github.com/postgrespro/rum.git "$RUM_SOURCE_VERSION"
build_pgxs rum "$SRC/rum"

clone_ref wal2json https://github.com/eulerto/wal2json.git "wal2json_${WAL2JSON_VERSION//./_}"
build_pgxs wal2json "$SRC/wal2json"

clone_ref pgvector https://github.com/pgvector/pgvector.git "v$PGVECTOR_VERSION"
build_pgxs vector "$SRC/pgvector"

clone_ref http https://github.com/pramsey/pgsql-http.git "v$HTTP_VERSION"
build_pgxs http "$SRC/http"

clone_ref plpgsql_check https://github.com/okbob/plpgsql_check.git "v$PLPGSQL_CHECK_VERSION"
build_pgxs plpgsql_check "$SRC/plpgsql_check"

clone_ref plprofiler https://github.com/bigsql/plprofiler.git "REL${PLPROFILER_SOURCE_VERSION//./_}"
build_pgxs plprofiler "$SRC/plprofiler"

build_postgis

clone_ref address_standardizer https://github.com/postgis/address_standardizer.git "v$ADDRESS_STANDARDIZER_SOURCE_VERSION"
build_pgxs address_standardizer "$SRC/address_standardizer"

clone_ref postgis_tiger_geocoder https://github.com/postgis/postgis_tiger_geocoder.git "$TIGER_GEOCODER_VERSION"
build_pgxs postgis_tiger_geocoder "$SRC/postgis_tiger_geocoder"

build_pgrouting
build_pointcloud
build_timescaledb
build_age
build_oracle_fdw
}

phase_rust_core() {
# Rust/pgrx extensions.
clone_ref pg_graphql https://github.com/supabase/pg_graphql.git "v$PG_GRAPHQL_VERSION"
build_pgrx pg_graphql "$SRC/pg_graphql" "$PGRX_019_VERSION" pg18

clone_ref pg_jsonschema https://github.com/supabase/pg_jsonschema.git "v$PG_JSONSCHEMA_VERSION"
build_pgrx pg_jsonschema "$SRC/pg_jsonschema" "$PGRX_016_VERSION" pg18

clone_ref wrappers https://github.com/supabase/wrappers.git "v$WRAPPERS_VERSION"
build_pgrx wrappers "$SRC/wrappers/wrappers" "$PGRX_019_VERSION" pg18,all_fdws

}

phase_rust_search() {
clone_ref pg_search https://github.com/paradedb/paradedb.git "v$PG_SEARCH_VERSION"
# IvorySQL extends FuncExpr with Oracle-compatibility fields (function_from,
# parent_func, function_name, ref_pkgtype, pkgoid). pg_search builds FuncExpr
# literals that list every upstream PostgreSQL 18 field, so the literals no
# longer compile against the IvorySQL headers. Add the IvorySQL-only fields
# with the same defaults makeFuncExpr() uses (FUNC_FROM_PG_PROC = 's').
python3 - "$SRC/pg_search/pg_search/src" <<'PYEOF'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
fields = (
    "function_from: b's' as _, "
    "parent_func: std::ptr::null_mut(), "
    "function_name: std::ptr::null_mut(), "
    "ref_pkgtype: false, "
    "pkgoid: pg_sys::Oid::INVALID,"
)
pattern = re.compile(r"(?m)^([ \t]*)pg_sys::FuncExpr \{$")
patched = 0
for path in root.rglob("*.rs"):
    text = path.read_text()
    new = pattern.sub(lambda m: m.group(0) + "\n" + m.group(1) + "    " + fields, text)
    if new != text:
        path.write_text(new)
        patched += 1
print(f"patched FuncExpr literals in {patched} file(s)")
PYEOF
build_pgrx pg_search "$SRC/pg_search/pg_search" "$PGRX_016_VERSION" pg18

build_pgagent
}

phase_verify() {
# Verify the source-built extension versions.
check_control pg_net "$PG_NET_VERSION"
check_control pgsodium "$PGSODIUM_EXT_VERSION"
check_control supabase_vault "$SUPABASE_VAULT_EXT_VERSION"
check_control pgmq "$PGMQ_EXT_VERSION"
check_control pgjwt "$PGJWT_EXT_VERSION"
check_control pg_hashids "$PG_HASHIDS_EXT_VERSION"
check_control index_advisor "$INDEX_ADVISOR_EXT_VERSION"
check_control pg_graphql "$PG_GRAPHQL_VERSION"
check_control pg_jsonschema "$PG_JSONSCHEMA_VERSION"
check_control wrappers "$WRAPPERS_VERSION"
check_control pg_search "$PG_SEARCH_VERSION"
check_control postgis "$POSTGIS_EXT_VERSION"
check_control postgis_raster "$POSTGIS_EXT_VERSION"
check_control postgis_topology "$POSTGIS_EXT_VERSION"
if [ -f "$PG_SHAREDIR/extension/postgis_sfcgal.control" ]; then
	check_control postgis_sfcgal "$POSTGIS_EXT_VERSION"
fi
check_control address_standardizer "$ADDRESS_STANDARDIZER_EXT_VERSION"
check_control address_standardizer_data_us "$ADDRESS_STANDARDIZER_EXT_VERSION"
check_control postgis_tiger_geocoder "$TIGER_GEOCODER_EXT_VERSION"
check_control pgrouting "$PGROUTING_EXT_VERSION"
check_control timescaledb "$TIMESCALEDB_EXT_VERSION"
check_control age "$AGE_EXT_VERSION"
check_control pg_sphere "$PGSPHERE_EXT_VERSION"
check_control pointcloud "$POINTCLOUD_EXT_VERSION"
check_control pgtap "$PGTAP_EXT_VERSION"
check_control pg_repack "$PG_REPACK_EXT_VERSION"
check_control rum "$RUM_EXT_VERSION"
check_control pglogical "$PGLOGICAL_EXT_VERSION"
check_control pg_cron "$PG_CRON_EXT_VERSION"
check_control pg_partman "$PG_PARTMAN_EXT_VERSION"
check_control pgaudit "$PGAUDIT_EXT_VERSION"
check_control pgauditlogtofile "$PGAUDITLOGTOFILE_EXT_VERSION"
check_control credcheck "$CREDCHECK_EXT_VERSION"
check_control pg_hint_plan "$PG_HINT_PLAN_EXT_VERSION"
check_control pg_qualstats "$PG_QUALSTATS_EXT_VERSION"
check_control pg_stat_kcache "$PG_STAT_KCACHE_EXT_VERSION"
check_control pg_track_settings "$PG_TRACK_SETTINGS_EXT_VERSION"
check_control pg_wait_sampling "$PG_WAIT_SAMPLING_EXT_VERSION"
check_control hypopg "$HYPOPG_EXT_VERSION"
check_control plpgsql_check "$PLPGSQL_CHECK_EXT_VERSION"
check_control plprofiler "$PLPROFILER_EXT_VERSION"
check_control vector "$PGVECTOR_EXT_VERSION"
check_control http "$HTTP_EXT_VERSION"
check_control pgagent "$PGAGENT_EXT_VERSION"
if [ -f "$PG_SHAREDIR/extension/oracle_fdw.control" ]; then
	check_control oracle_fdw "$ORACLE_FDW_EXT_VERSION"
fi

# wal2json is a logical decoding output plugin: it installs wal2json.so but has
# no extension control file, so there is nothing for CREATE EXTENSION to load.
if [ -e $PG_SHAREDIR/extension/wal2json.control ]; then
	log 'wal2json also provides an extension control file'
fi
if [ ! -e $($PG_CONFIG --pkglibdir)/wal2json.so ]; then
	die 'wal2json.so was not installed'
fi

log "All source-built extensions are installed"

rm -rf "$SRC"
}

PHASE="${1:-all}"
case "$PHASE" in
	core) phase_core ;;
	rust-core) phase_rust_core ;;
	rust-search) phase_rust_search ;;
	verify) phase_verify ;;
	all)
		phase_core
		phase_rust_core
		phase_rust_search
		phase_verify
		;;
	*) die "unknown phase: $PHASE (expected core|rust-core|rust-search|verify|all)" ;;
esac
