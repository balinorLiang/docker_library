#!/usr/bin/env bash
# Manual, config-driven source preparation.
#
# This script is NOT invoked by build.sh, build-base.sh, or any Dockerfile.
# Run it manually on a host that can reach GIT_BASE_URL. The resulting
# offline/vendor directory is the only source input used by the air-gapped
# build.
#
#   ./offline/prepare-sources.sh --list
#   ./offline/prepare-sources.sh --check
#   ./offline/prepare-sources.sh
set -Eeuo pipefail
export LC_ALL=C

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OFFLINE_DIR="$ROOT_DIR/offline"
VENDOR="$OFFLINE_DIR/vendor"
WORK="$OFFLINE_DIR/.work"
MANIFEST="$VENDOR/SOURCES.tsv"
CONFIG="${SOURCE_CONFIG:-$OFFLINE_DIR/sources.tsv}"
SETTINGS="${SOURCE_SETTINGS:-$OFFLINE_DIR/sources.conf}"
CLEAN_VENDOR="${CLEAN_VENDOR:-true}"
WHEELS_ONLY="${WHEELS_ONLY:-false}"
BUILD_WHEELS="${BUILD_WHEELS:-false}"
REBUILD_MANIFEST="${REBUILD_MANIFEST:-false}"
CHECK_ONLY=false
LIST_ONLY=false
PROFILE_OVERRIDE=""

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
	cat <<'EOF'
Usage: ./offline/prepare-sources.sh [options]

  --config PATH    Source manifest (default: offline/sources.tsv)
  --settings PATH  Profile config (default: offline/sources.conf)
  --profile NAME   Source profile: internal or external
  --list           List configured sources and exit
  --check          Check repository/ref reachability without downloading
  -h, --help       Show this help

Environment:
  SOURCE_PROFILE     internal (default) or external
  INTERNAL_GIT_BASE_URL  Internal Git base URL (default: http://192.168.95.7)
  EXTERNAL_GIT_BASE_URL  External Git base URL (default: https://github.com)
  GIT_BASE_URL       Explicit base URL; wins over the profile
  IVORYSQL_REF       Override the IvorySQL tag/ref from sources.tsv
  HPEDB_REPO         Override the HPEDB repo from sources.tsv
  HPEDB_REF          Override the HPEDB ref from sources.tsv
  HPEDB_TAR          Local HPEDB archive for kind=tar entries
  HPEDB_TAR_SHA256   Optional checksum for HPEDB_TAR
  SOURCE_CONFIG      Alternative source manifest path
  SOURCE_SETTINGS    Alternative profile config path
  CLEAN_VENDOR       true (default) removes offline/vendor before downloading
  WHEELS_ONLY        true to rebuild only the Patroni wheelhouse
  BUILD_WHEELS       true to also build the Patroni wheelhouse (default false;
                     the base image already ships one)
  REBUILD_MANIFEST   true to rebuild SOURCES.tsv from existing tarballs
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--config)
			[[ $# -ge 2 ]] || die "--config requires a path"
			CONFIG="$2"
			shift 2
			;;
		--settings)
			[[ $# -ge 2 ]] || die "--settings requires a path"
			SETTINGS="$2"
			shift 2
			;;
		--profile)
			[[ $# -ge 2 ]] || die "--profile requires internal or external"
			PROFILE_OVERRIDE="$2"
			shift 2
			;;
		--check)
			CHECK_ONLY=true
			shift
			;;
		--list)
			LIST_ONLY=true
			shift
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			die "unknown argument: $1"
			;;
	esac
done

if [ -n "$PROFILE_OVERRIDE" ]; then
	SOURCE_PROFILE="$PROFILE_OVERRIDE"
	export SOURCE_PROFILE
fi

if [ -f "$SETTINGS" ]; then
	# shellcheck disable=SC1090
	source "$SETTINGS"
fi

# shellcheck disable=SC1091
source "$ROOT_DIR/extensions.env"
GIT_BASE_URL="${GIT_BASE_URL:-http://192.168.95.7}"
GIT_BASE_URL="${GIT_BASE_URL%/}"
SOURCE_PROFILE="${SOURCE_PROFILE:-internal}"
export GIT_BASE_URL SOURCE_PROFILE

PATRONI_VERSION="${PATRONI_VERSION:-4.1.5}"
IVORYSQL_REF="${IVORYSQL_REF:-}"
HPEDB_REPO="${HPEDB_REPO:-}"
HPEDB_REF="${HPEDB_REF:-}"
HPEDB_TAR="${HPEDB_TAR:-}"
HPEDB_TAR_SHA256="${HPEDB_TAR_SHA256:-}"

printf 'Source profile: %s (%s, manifest=%s)\n' \
	"$SOURCE_PROFILE" "$GIT_BASE_URL" "$CONFIG" >&2

trim_to() {
	local value="$1"
	local out="$2"
	value="${value#"${value%%[![:space:]]*}"}"
	value="${value%"${value##*[![:space:]]}"}"
	printf -v "$out" '%s' "$value"
}

repo_url() {
	local url="$1"
	local path
	case "$url" in
		*://*|/*|*@*:*)
			# Full URLs are used verbatim, even for github.com.
			# Use group/project shorthand to apply GIT_BASE_URL.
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
		GIT_TERMINAL_PROMPT=0 git -c advice.detachedHead=false "$@"
	else
		GIT_TERMINAL_PROMPT=0 git -c advice.detachedHead=false \
			-c "url.$GIT_BASE_URL/.insteadOf=https://github.com/" "$@"
	fi
}

record() {
	local name="$1" file="$2" version="$3" sha
	[ -s "$VENDOR/$file" ] || die "empty archive: $VENDOR/$file"
	sha="$(sha256sum "$VENDOR/$file" | awk '{print $1}')"
	printf '%s\t%s\t%s\t%s\n' "$name" "$file" "$sha" "$version" >> "$MANIFEST"
}

vendor_clone() {
	local name="$1" url="$2" ref="$3" recursive="${4:-0}" version="${5:-}"
	local dir
	[ -n "$version" ] || die "missing version for $name"
	url="$(repo_url "$url")"
	dir="$WORK/$name-$version"
	log "Cloning $name ($ref) -> $name-$version.tar"
	rm -rf "$dir"
	if [ "$recursive" = "1" ]; then
		git_clone clone --depth 1 \
			--recurse-submodules --shallow-submodules \
			--branch "$ref" "$url" "$dir"
	else
		git_clone clone --depth 1 --branch "$ref" "$url" "$dir"
	fi
	find "$dir" -name .git -prune -exec rm -rf {} +
	tar -C "$WORK" -cf "$VENDOR/$name-$version.tar" "$name-$version"
	record "$name" "$name-$version.tar" "$version"
}

vendor_clone_commit() {
	local name="$1" repo="$2" ref="$3" version="$4"
	local dir="$WORK/$name-$version"
	repo="$(repo_url "$repo")"
	log "Cloning $name ($ref) from $repo -> $name-$version.tar"
	rm -rf "$dir"
	git_clone clone --quiet "$repo" "$dir"
	git -C "$dir" -c advice.detachedHead=false checkout --quiet "$ref"
	find "$dir" -name .git -prune -exec rm -rf {} +
	tar -C "$WORK" -cf "$VENDOR/$name-$version.tar" "$name-$version"
	record "$name" "$name-$version.tar" "$version"
}

vendor_tar() {
	local name="$1" src="$2" version="$3"
	[ "$src" = "${src#/}" ] && src="$ROOT_DIR/$src"
	[ -f "$src" ] || die "missing local archive for $name: $src"
	if [ "$name" = "hpedb" ] && [ -n "$HPEDB_TAR_SHA256" ]; then
		local actual
		actual="$(sha256sum "$src" | awk '{print $1}')"
		[ "$actual" = "$HPEDB_TAR_SHA256" ] || \
			die "checksum mismatch for $src: $actual"
	fi
	cp -f "$src" "$VENDOR/$name-$version.tar"
	record "$name" "$name-$version.tar" "$version"
}

apply_overrides() {
	if [ "$name" = "hpedb" ]; then
		[ -z "$HPEDB_REPO" ] || repo="$HPEDB_REPO"
		[ -z "$HPEDB_REF" ] || ref="$HPEDB_REF"
		if [ "$kind" = "tar" ] && [ -n "$HPEDB_TAR" ]; then
			repo="$HPEDB_TAR"
		fi
	elif [ "$name" = "ivorysql" ] && [ -n "$IVORYSQL_REF" ]; then
		ref="$IVORYSQL_REF"
	fi
}

config_entries() {
	local line name repo ref kind recursive version
	while IFS= read -r line || [ -n "$line" ]; do
		line="${line%$'\r'}"
		trim_to "$line" line
		[ -z "$line" ] && continue
		[ "${line#\#}" != "$line" ] && continue
		IFS='|' read -r name repo ref kind recursive version <<< "$line"
		trim_to "$name" name
		trim_to "$repo" repo
		trim_to "$ref" ref
		trim_to "$kind" kind
		trim_to "$recursive" recursive
		trim_to "$version" version
		[ -n "$name" ] || die "empty source name in $CONFIG: $line"
		[ -n "$repo" ] && [ -n "$ref" ] && [ -n "$kind" ] && [ -n "$version" ] || \
			die "incomplete source entry in $CONFIG: $line"
		[ "$recursive" = "0" ] || [ "$recursive" = "1" ] || \
			die "recursive must be 0 or 1 in $CONFIG: $line"
		case "$kind" in
			git|commit|tar) ;;
			*) die "unknown kind '$kind' in $CONFIG: $line" ;;
		esac
		printf '%s|%s|%s|%s|%s|%s\n' \
			"$name" "$repo" "$ref" "$kind" "$recursive" "$version"
	done < "$CONFIG"
}

manifest_names() {
	config_entries | cut -d'|' -f1 | sort -u
}

main_source_name() {
	case "$(basename "$ROOT_DIR")" in
		hpedb-*) printf 'hpedb\n' ;;
		*) printf 'ivorysql\n' ;;
	esac
}

expected_names() {
	{
		grep -hE '^[[:space:]]*(clone_ref|fetch_commit) ' \
			"$ROOT_DIR/build-extensions.sh" "$ROOT_DIR/build-extras.sh" \
			| sed -E 's/^[[:space:]]*(clone_ref|fetch_commit)[[:space:]]+([^[:space:]]+).*/\2/'
		printf '%s\n' groonga "$(main_source_name)"
	} | sort -u
}

verify_coverage() {
	local expected configured missing extra
	expected="$(mktemp)"
	configured="$(mktemp)"
	expected_names > "$expected"
	manifest_names > "$configured"
	missing="$(comm -23 "$expected" "$configured" || true)"
	if [ -n "$missing" ]; then
		rm -f "$expected" "$configured"
		die "source manifest is missing: $(printf '%s' "$missing" | tr '\n' ' ')"
	fi
	extra="$(comm -13 "$expected" "$configured" || true)"
	[ -z "$extra" ] || log "note: extra source entries: $(printf '%s' "$extra" | tr '\n' ' ')"
	rm -f "$expected" "$configured"
}

check_sources() {
	local list="$1" name repo ref kind recursive version url refs
	while IFS='|' read -r name repo ref kind recursive version; do
		apply_overrides
		case "$kind" in
			tar)
				[ "$repo" = "${repo#/}" ] && repo="$ROOT_DIR/$repo"
				[ -f "$repo" ] || die "missing local archive for $name: $repo"
				log "OK $name ($repo)"
				;;
			git|commit)
				url="$(repo_url "$repo")"
				if ! GIT_TERMINAL_PROMPT=0 git ls-remote "$url" >/dev/null 2>&1; then
					die "cannot read repository: $url"
				fi
				if [ "$kind" = "git" ]; then
					refs="$(GIT_TERMINAL_PROMPT=0 git ls-remote --heads --tags "$url" 2>/dev/null || true)"
					if ! grep -qF "refs/heads/$ref" <<< "$refs" && \
					   ! grep -qF "refs/tags/$ref" <<< "$refs"; then
						die "missing ref '$ref' in $url"
					fi
					log "OK $name ($ref)"
				else
					log "OK $name (commit $ref; repository reachable)"
				fi
				;;
		esac
	done < "$list"
}

build_wheels() {
	if ! command -v python3 >/dev/null 2>&1; then
		printf 'WARNING: python3/pip not found; copy the wheelhouse manually to %s\n' "$VENDOR/wheels" >&2
		return 0
	fi
	mkdir -p "$VENDOR/wheels"
	if ! python3 -c 'import wheel' >/dev/null 2>&1; then
		log "Bootstrapping the Python wheel package"
		python3 -m pip install --disable-pip-version-check --no-cache-dir --upgrade --user wheel \
			|| python3 -m pip install --disable-pip-version-check --no-cache-dir --upgrade wheel \
			|| python3 -m pip install --disable-pip-version-check --no-cache-dir --upgrade --break-system-packages wheel
	fi
	log "Building Patroni wheelhouse"
	python3 -m pip wheel --no-cache-dir -w "$VENDOR/wheels" \
		"urllib3<2" "patroni[etcd3]==$PATRONI_VERSION"
}

rebuild_manifest() {
	local list="$1" name repo ref kind recursive version found base
	: > "$MANIFEST"
	while IFS='|' read -r name repo ref kind recursive version; do
		apply_overrides
		found="$(find "$VENDOR" -maxdepth 1 -type f -name "$name-*.tar" -print -quit)"
		[ -n "$found" ] || die "missing vendored archive for $name in $VENDOR"
		base="$(basename "$found")"
		version="${base#"$name-"}"
		version="${version%.tar}"
		record "$name" "$base" "$version"
	done < "$list"
	sort -t $'\t' -k1,1 -o "$MANIFEST" "$MANIFEST"
}

LIST=""
cleanup() { [ -z "$LIST" ] || rm -f "$LIST"; }
trap cleanup EXIT

if [ "$WHEELS_ONLY" = "true" ]; then
	mkdir -p "$VENDOR/wheels"
	build_wheels
	exit 0
fi

[ -s "$CONFIG" ] || die "missing source manifest: $CONFIG"
[ -n "$GIT_BASE_URL" ] || die "GIT_BASE_URL is empty"

LIST="$(mktemp)"
config_entries > "$LIST"
[ -s "$LIST" ] || die "no source entries in $CONFIG"
verify_coverage

if [ "$LIST_ONLY" = "true" ]; then
	cat "$LIST"
	exit 0
fi

if [ "$CHECK_ONLY" = "true" ]; then
	check_sources "$LIST"
	exit 0
fi

if [ "$REBUILD_MANIFEST" = "true" ]; then
	mkdir -p "$VENDOR"
	rebuild_manifest "$LIST"
	log "Manifest rebuilt: $MANIFEST"
	wc -l "$MANIFEST"
	exit 0
fi

rm -rf "$WORK"
if [ "$CLEAN_VENDOR" = "true" ]; then
	rm -rf "$VENDOR"
fi
mkdir -p "$VENDOR" "$WORK"
[ "$BUILD_WHEELS" != "true" ] || mkdir -p "$VENDOR/wheels"
: > "$MANIFEST"

while IFS='|' read -r name repo ref kind recursive version; do
	apply_overrides
	case "$kind" in
		git) vendor_clone "$name" "$repo" "$ref" "$recursive" "$version" ;;
		commit) vendor_clone_commit "$name" "$repo" "$ref" "$version" ;;
		tar) vendor_tar "$name" "$repo" "$version" ;;
	esac
done < "$LIST"

if [ "$BUILD_WHEELS" = "true" ]; then
	build_wheels
fi

sort -t $'\t' -k1,1 -o "$MANIFEST" "$MANIFEST"
rm -rf "$WORK"

log "Vendor bundle ready: $VENDOR"
du -sh "$VENDOR"
wc -l "$MANIFEST"
