#!/usr/bin/env bash
set -Eeuo pipefail

# Build the standalone HighgoBase-compatible HPEDB 1.0.4 image.
#
# The upstream docker_library/5 directory is intentionally left untouched.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Optional source-selection profile (internal Git vs public GitHub).
if [[ -f "$ROOT_DIR/offline/sources.conf" ]]; then
        # shellcheck disable=SC1091
        source "$ROOT_DIR/offline/sources.conf"
fi

IMAGE_NAME="${IMAGE_NAME:-hpedb-highgobase}"
HPEDB_VERSION="${HPEDB_VERSION:-1.0.4}"
IVORYSQL_VERSION="${IVORYSQL_VERSION:-5.7}"
VARIANT="${VARIANT:-bookworm}"
TAG="${TAG:-$HPEDB_VERSION}"
HPEDB_TAR="${HPEDB_TAR:-}"
HPEDB_TAR_SHA256="${HPEDB_TAR_SHA256:-44172cf09c42699a2c8b74ec35535edb87a7f7b90e8021ab0843a35b19973e61}"
VERIFY_HPEDB_TAR="${VERIFY_HPEDB_TAR:-true}"
USE_CHINA_MIRROR="${USE_CHINA_MIRROR:-false}"
INSTALL_ORACLE_CLIENT="${INSTALL_ORACLE_CLIENT:-true}"
BUILD_JOBS="${BUILD_JOBS:-auto}"
CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-auto}"
RUST_VERSION="${RUST_VERSION:-1.97.1}"
RUSTUP_DIST_SERVER="${RUSTUP_DIST_SERVER:-https://static.rust-lang.org}"
RUSTUP_UPDATE_ROOT="${RUSTUP_UPDATE_ROOT:-https://static.rust-lang.org/rustup}"
GIT_BASE_URL="${GIT_BASE_URL:-}"
PLATFORM="${PLATFORM:-}"
NO_CACHE="${NO_CACHE:-false}"
SAVE_TAR="${SAVE_TAR:-}"

usage() {
	cat <<'EOF'
Usage: ./build.sh [options]

Build the standalone hpedb-highgobase image from the HPEDB 1.0.4 source
archive. Every third-party extension is compiled from the source pins in
extensions.env, matching ivorysql-highgobase.

Options:
  --tag TAG          Image tag (default: 1.0.4)
  --variant NAME     Debian variant (only bookworm is supported: bookworm)
  --source-tar PATH  HPEDB source tar (default: auto-detect hpedb.tar)
  --platform VALUE   Optional docker build --platform value
  --no-cache         Disable the Docker build cache
  --save PATH        Save the image tar to PATH (directory or file)
  -h, --help         Show this help

Environment:
  IMAGE_NAME               Default image name: hpedb-highgobase
  HPEDB_VERSION            Default HPEDB product version: 1.0.4
  IVORYSQL_VERSION         Default IvorySQL version: 5.7
  HPEDB_TAR                Source archive (default: auto-detect hpedb.tar)
  HPEDB_TAR_SHA256         Expected source archive SHA-256
  VERIFY_HPEDB_TAR         true to verify the source archive checksum
  USE_CHINA_MIRROR         true to use the USTC Debian mirror
  INSTALL_ORACLE_CLIENT    false to skip Oracle Instant Client and oracle_fdw
  BUILD_JOBS               Parallel C/C++ make jobs (auto or integer; default: auto)
  CARGO_BUILD_JOBS         Parallel cargo jobs (auto or integer; default: auto)
  RUST_VERSION             Rust toolchain version (default: 1.97.1)
  RUSTUP_DIST_SERVER       Optional rustup distribution mirror
  RUSTUP_UPDATE_ROOT       Optional rustup updater mirror
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--tag)
			[[ -n "${2:-}" ]] || { echo "ERROR: --tag requires a value" >&2; exit 2; }
			TAG="$2"
			shift 2
			;;
		--variant)
			[[ -n "${2:-}" ]] || { echo "ERROR: --variant requires a value" >&2; exit 2; }
			VARIANT="$2"
			shift 2
			;;
		--source-tar)
			[[ -n "${2:-}" ]] || { echo "ERROR: --source-tar requires a value" >&2; exit 2; }
			HPEDB_TAR="$2"
			shift 2
			;;
		--platform)
			[[ -n "${2:-}" ]] || { echo "ERROR: --platform requires a value" >&2; exit 2; }
			PLATFORM="$2"
			shift 2
			;;
		--no-cache)
			NO_CACHE=true
			shift
			;;
		--save)
			[[ -n "${2:-}" ]] || { echo "ERROR: --save requires a value" >&2; exit 2; }
			SAVE_TAR="$2"
			shift 2
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			echo "ERROR: unknown argument: $1" >&2
			usage >&2
			exit 2
			;;
	esac
done

if [[ "$VARIANT" != "bookworm" ]]; then
	echo "ERROR: this standalone image currently supports only the bookworm variant." >&2
	exit 2
fi
if [[ "$IVORYSQL_VERSION" != "5.7" ]]; then
	echo "ERROR: this standalone image currently supports only IvorySQL 5.7." >&2
	exit 2
fi
if [[ "$HPEDB_VERSION" != "1.0.4" ]]; then
	echo "ERROR: this standalone image currently supports only HPEDB 1.0.4." >&2
	exit 2
fi

# Resolve the source archive unless HPEDB_TAR or --source-tar set it.
if [[ -z "$HPEDB_TAR" ]]; then
	for candidate in \
		"$ROOT_DIR/hpedb.tar" \
		"$PWD/hpedb.tar" \
		"/d/IvorySQL/hpedb.tar" \
		"/mnt/d/IvorySQL/hpedb.tar" \
		"$HOME/IvorySQL/hpedb.tar" \
		"/data/IvorySQL/hpedb.tar" \
		"/opt/IvorySQL/hpedb.tar" \
		"/tmp/hpedb.tar"; do
		if [[ -f "$candidate" ]]; then
			HPEDB_TAR="$candidate"
			break
		fi
	done
fi

if [[ -z "$HPEDB_TAR" ]]; then
	echo "ERROR: HPEDB source archive not found." >&2
	echo "       Set HPEDB_TAR, pass --source-tar PATH, or place hpedb.tar in $ROOT_DIR." >&2
	echo "       Auto-detected locations include /d/IvorySQL, /mnt/d/IvorySQL, \$HOME/IvorySQL, /data/IvorySQL, /opt/IvorySQL and /tmp." >&2
	exit 1
fi
if [[ ! -f "$HPEDB_TAR" ]]; then
	echo "ERROR: HPEDB source archive not found: $HPEDB_TAR" >&2
	echo "       Set HPEDB_TAR or pass --source-tar PATH." >&2
	exit 1
fi
if [[ "$VERIFY_HPEDB_TAR" == "true" ]]; then
	actual_sha="$(sha256sum "$HPEDB_TAR" | awk '{print $1}')"
	if [[ "$actual_sha" != "$HPEDB_TAR_SHA256" ]]; then
		echo "ERROR: HPEDB source archive checksum mismatch." >&2
		echo "       expected: $HPEDB_TAR_SHA256" >&2
		echo "       actual:   $actual_sha" >&2
		exit 1
	fi
fi

DOCKERFILE="$ROOT_DIR/5/$VARIANT/Dockerfile"
if [[ ! -f "$DOCKERFILE" ]]; then
	echo "ERROR: missing Dockerfile: $DOCKERFILE" >&2
	exit 1
fi

command -v docker >/dev/null 2>&1 || {
	echo "ERROR: docker is required." >&2
	exit 1
}

# Cache mounts in the Dockerfile require BuildKit.
export DOCKER_BUILDKIT=1

# Stage the source archive in the build context. Use a hard link when the
# source and repository are on the same volume so the 400+ MB archive is not
# duplicated; otherwise fall back to a copy.
STAGED_TAR="$ROOT_DIR/hpedb.tar"
STAGED_TAR_CREATED=false
cleanup_staged_tar() {
	if [[ "$STAGED_TAR_CREATED" == "true" && -f "$STAGED_TAR" ]]; then
		rm -f "$STAGED_TAR"
	fi
}
trap cleanup_staged_tar EXIT

source_tar_abs="$(cd "$(dirname "$HPEDB_TAR")" && pwd)/$(basename "$HPEDB_TAR")"
if [[ "$source_tar_abs" != "$STAGED_TAR" ]]; then
	if [[ -e "$STAGED_TAR" ]]; then
		staged_sha="$(sha256sum "$STAGED_TAR" | awk '{print $1}')"
		if [[ "$staged_sha" != "$HPEDB_TAR_SHA256" ]]; then
			echo "ERROR: refusing to overwrite unexpected staged archive: $STAGED_TAR" >&2
			exit 1
		fi
	else
		ln -f "$HPEDB_TAR" "$STAGED_TAR" 2>/dev/null || cp "$HPEDB_TAR" "$STAGED_TAR"
		STAGED_TAR_CREATED=true
	fi
fi

# Pick conservative but useful parallelism from the Docker daemon's actual
# CPU and memory limits. Explicit BUILD_JOBS/CARGO_BUILD_JOBS values still win.
resolve_auto_jobs() {
	local info ncpu mem_bytes mem_mb build_jobs cargo_jobs

	info="$(docker info --format '{{.NCPU}} {{.MemTotal}}' 2>/dev/null || true)"
	read -r ncpu mem_bytes <<< "${info:-}"
	[[ "${ncpu:-}" =~ ^[1-9][0-9]*$ ]] || ncpu=2
	[[ "${mem_bytes:-}" =~ ^[0-9]+$ ]] || mem_bytes=0

	if [[ "$mem_bytes" -gt 0 ]]; then
		mem_mb=$((mem_bytes / 1024 / 1024))
		if [[ "$mem_mb" -gt 2048 ]]; then
			# Reserve 2 GiB for the OS/cache, then budget 1.5 GiB per C/C++
			# job and 3 GiB per Rust/Cargo job.
			build_jobs=$(((mem_mb - 2048) / 1536))
			cargo_jobs=$(((mem_mb - 2048) / 3072))
		else
			build_jobs=1
			cargo_jobs=1
		fi
	else
		# If MemTotal is unavailable, keep the old conservative defaults.
		build_jobs=2
		cargo_jobs=2
	fi

	[[ "$build_jobs" -ge 1 ]] || build_jobs=1
	[[ "$cargo_jobs" -ge 1 ]] || cargo_jobs=1
	[[ "$build_jobs" -le "$ncpu" ]] || build_jobs="$ncpu"
	[[ "$cargo_jobs" -le "$ncpu" ]] || cargo_jobs="$ncpu"
	[[ "$build_jobs" -le 16 ]] || build_jobs=16
	[[ "$cargo_jobs" -le 8 ]] || cargo_jobs=8

	printf '%s %s\n' "$build_jobs" "$cargo_jobs"
}

if [[ "$BUILD_JOBS" == "auto" || "$CARGO_BUILD_JOBS" == "auto" ]]; then
	read -r auto_build_jobs auto_cargo_jobs <<< "$(resolve_auto_jobs)"
	[[ "$BUILD_JOBS" == "auto" ]] && BUILD_JOBS="$auto_build_jobs"
	[[ "$CARGO_BUILD_JOBS" == "auto" ]] && CARGO_BUILD_JOBS="$auto_cargo_jobs"
fi
if [[ ! "$BUILD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
	echo "ERROR: BUILD_JOBS must be 'auto' or a positive integer." >&2
	exit 2
fi
if [[ ! "$CARGO_BUILD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
	echo "ERROR: CARGO_BUILD_JOBS must be 'auto' or a positive integer." >&2
	exit 2
fi

read_extensions_value() {
	local name="$1"
	sed -n "s/^${name}=//p" "$ROOT_DIR/extensions.env" | tr -d '\r' | tail -n 1
}

GIT_BASE_URL="${GIT_BASE_URL:-$(source "$ROOT_DIR/extensions.env"; printf '%s' "$GIT_BASE_URL")}"
GIT_BASE_URL="${GIT_BASE_URL:-http://192.168.95.7}"
GIT_BASE_URL="${GIT_BASE_URL%/}"

PGRX_019_VERSION="${PGRX_019_VERSION:-$(read_extensions_value PGRX_019_VERSION)}"
PGRX_016_VERSION="${PGRX_016_VERSION:-$(read_extensions_value PGRX_016_VERSION)}"
if [[ -z "$PGRX_019_VERSION" || -z "$PGRX_016_VERSION" ]]; then
	echo "ERROR: pgrx versions are missing from extensions.env" >&2
	exit 2
fi

echo "==> Build parallelism: BUILD_JOBS=$BUILD_JOBS CARGO_BUILD_JOBS=$CARGO_BUILD_JOBS"

args=(
	build
	-f "$DOCKERFILE"
	--build-arg "IVORY_VERSION=$IVORYSQL_VERSION"
	--build-arg "HPEDB_VERSION=$HPEDB_VERSION"
	--build-arg "USE_CHINA_MIRROR=$USE_CHINA_MIRROR"
	--build-arg "INSTALL_ORACLE_CLIENT=$INSTALL_ORACLE_CLIENT"
	--build-arg "BUILD_JOBS=$BUILD_JOBS"
	--build-arg "CARGO_BUILD_JOBS=$CARGO_BUILD_JOBS"
	--build-arg "PGRX_019_VERSION=$PGRX_019_VERSION"
	--build-arg "PGRX_016_VERSION=$PGRX_016_VERSION"
	--build-arg "RUST_VERSION=$RUST_VERSION"
	--build-arg "RUSTUP_DIST_SERVER=$RUSTUP_DIST_SERVER"
	--build-arg "RUSTUP_UPDATE_ROOT=$RUSTUP_UPDATE_ROOT"
	--build-arg "GIT_BASE_URL=$GIT_BASE_URL"
	-t "$IMAGE_NAME:$TAG"
	-t "$IMAGE_NAME:$TAG-$VARIANT"
	-t "$IMAGE_NAME:latest"
)

if [[ -n "$PLATFORM" ]]; then
	args+=(--platform "$PLATFORM")
fi
if [[ "$NO_CACHE" == "true" ]]; then
	args+=(--no-cache)
fi
args+=("$ROOT_DIR")

echo "==> Building $IMAGE_NAME:$TAG from $DOCKERFILE"
docker "${args[@]}"

if [[ -n "$SAVE_TAR" ]]; then
	if [[ "$SAVE_TAR" == */ ]]; then
		SAVE_TAR="${SAVE_TAR%/}/${IMAGE_NAME//\//_}-$TAG.tar"
	elif [[ -d "$SAVE_TAR" ]]; then
		SAVE_TAR="$SAVE_TAR/${IMAGE_NAME//\//_}-$TAG.tar"
	fi
	mkdir -p "$(dirname "$SAVE_TAR")"
	echo "==> Saving $IMAGE_NAME:$TAG to $SAVE_TAR"
	docker save "$IMAGE_NAME:$TAG" -o "$SAVE_TAR"
fi

echo "==> Built images:"
echo "    $IMAGE_NAME:$TAG"
echo "    $IMAGE_NAME:$TAG-$VARIANT"
echo "    $IMAGE_NAME:latest"
