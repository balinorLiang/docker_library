#!/usr/bin/env bash
# Online-phase helper: pre-populate Groonga's bundled dependency tarballs.
#
# Groonga's CMakeLists.txt checks ${CMAKE_CURRENT_SOURCE_DIR}/vendor/<file>.tar.gz
# before falling back to FetchContent/ExternalProject downloads from GitHub.
# Versions and SHA256 hashes below mirror groonga 16.1.5's CMakeLists.txt and
# vendor/download.rb so the air-gapped build compiles the exact same features.
set -Eeuo pipefail

DEST="${GROONGA_VENDOR_DIR:-/opt/groonga-vendor}"
WORK="${WORK:-/tmp/prefetch-groonga-vendor}"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

command -v curl >/dev/null 2>&1 || die "curl not found"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum not found"

rm -rf "$DEST" "$WORK"
mkdir -p "$DEST" "$WORK"

fetch() {
	local url="$1" file="$2" sha256="$3"
	log "Fetching $file"
	curl --fail --location --show-error --silent --retry 5 --retry-connrefused \
		"$url" -o "$WORK/$file"
	printf '%s  %s\n' "$sha256" "$WORK/$file" | sha256sum -c -
	mv "$WORK/$file" "$DEST/$file"
}

# name/version/sha256 from groonga-16.1.5/CMakeLists.txt
fetch "https://github.com/simdjson/simdjson/archive/refs/tags/v3.13.0.tar.gz" \
	"simdjson-3.13.0.tar.gz" \
	"07a1bb3587aac18fd6a10a83fe4ab09f1100ab39f0cb73baea1317826b9f9e0d"

fetch "https://github.com/xtensor-stack/xsimd/archive/refs/tags/14.0.0.tar.gz" \
	"xsimd-14.0.0.tar.gz" \
	"17de0236954955c10c09d6938d4c5f3a3b92d31be5dadd1d5d09fc1b15490dce"

fetch "https://github.com/uber/h3/archive/refs/tags/v4.1.0.tar.gz" \
	"h3-4.1.0.tar.gz" \
	"ec99f1f5974846bde64f4513cf8d2ea1b8d172d2218ab41803bf6a63532272bc"

fetch "https://github.com/ggerganov/llama.cpp/archive/refs/tags/b8263.tar.gz" \
	"llama.cpp-b8263.tar.gz" \
	"53ae7042f70c577a6fbd32a3a44a5ecd0ff043fa29da83b76706dbb36c58dbdf"

fetch "https://github.com/facebookresearch/faiss/archive/refs/tags/v1.12.0.tar.gz" \
	"faiss-1.12.0.tar.gz" \
	"561376d1a44771bf1230fabeef9c81643468009b45a585382cf38d3a7a94990a"

fetch "https://github.com/aklomp/base64/archive/refs/tags/v0.5.2.tar.gz" \
	"base64-0.5.2.tar.gz" \
	"723a0f9f4cf44cf79e97bcc315ec8f85e52eb104c8882942c3f2fba95acc080d"

fetch "https://github.com/danielaparker/jsoncons/archive/refs/tags/v1.7.0.tar.gz" \
	"jsoncons-1.7.0.tar.gz" \
	"5a2aad4e791a1c93b0b0b326973459753a96a4c48d06d3035cd0ea0d262198d4"

# OpenZL needs its own zstd and lz4 sources unpacked under deps/, just like
# groonga's vendor/download.rb does, otherwise its CMake downloads them again.
log "Fetching openzl-0.3.0.tar.gz and its zstd/lz4 dependencies"
openzl_ver="0.3.0"
curl --fail --location --show-error --silent --retry 5 --retry-connrefused \
	"https://github.com/facebook/openzl/archive/refs/tags/v${openzl_ver}.tar.gz" \
	-o "$WORK/openzl-$openzl_ver.tar.gz"
printf '%s  %s\n' \
	"6e105e5c49187ebf63e0bf62fb3ecb22b628248c0bf55bd40ace434721f394f5" \
	"$WORK/openzl-$openzl_ver.tar.gz" | sha256sum -c -
tar -xzf "$WORK/openzl-$openzl_ver.tar.gz" -C "$WORK"

deps_cmake="$WORK/openzl-$openzl_ver/build-scripts/cmake/openzl-deps.cmake"
[ -f "$deps_cmake" ] || die "missing openzl-deps.cmake"
zstd_ver="$(sed -n 's/.*set(ZSTD_VERSION "\([^"]*\)").*/\1/p' "$deps_cmake" | head -n 1)"
lz4_ver="$(sed -n 's/.*set(LZ4_VERSION "\([^"]*\)").*/\1/p' "$deps_cmake" | head -n 1)"
[ -n "$zstd_ver" ] && [ -n "$lz4_ver" ] || die "could not parse openzl zstd/lz4 versions"

mkdir -p "$WORK/openzl-$openzl_ver/deps/zstd" "$WORK/openzl-$openzl_ver/deps/lz4"
curl --fail --location --show-error --silent --retry 5 --retry-connrefused \
	"https://github.com/facebook/zstd/releases/download/v${zstd_ver}/zstd-${zstd_ver}.tar.gz" \
	| tar -xz -C "$WORK/openzl-$openzl_ver/deps/zstd" --strip-components=1
curl --fail --location --show-error --silent --retry 5 --retry-connrefused \
	"https://github.com/lz4/lz4/releases/download/v${lz4_ver}/lz4-${lz4_ver}.tar.gz" \
	| tar -xz -C "$WORK/openzl-$openzl_ver/deps/lz4" --strip-components=1

tar -C "$WORK" -czf "$DEST/openzl-$openzl_ver.tar.gz" "openzl-$openzl_ver"
rm -rf "$WORK"

log "Groonga vendor cache ready: $DEST"
du -sh "$DEST"
