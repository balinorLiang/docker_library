# HPEDB 1.0.4 HighgoBase standalone image.
#
# HPEDB 1.0.4 is based on IvorySQL 5.7 / PostgreSQL 18.7. The source archive
# is staged as hpedb.tar by build.sh from /d/IvorySQL/hpedb.tar unless
# HPEDB_TAR overrides it. Every third-party extension is built from the pinned
# source tag or commit in extensions.env, matching ivorysql-highgobase.

FROM debian:bookworm-slim AS builder

ENV DEBIAN_FRONTEND=noninteractive

ARG USE_CHINA_MIRROR=false
ARG BUILD_JOBS=2
ARG CARGO_BUILD_JOBS=2
ARG RUST_VERSION=1.97.1
ARG RUSTUP_DIST_SERVER=https://static.rust-lang.org
ARG RUSTUP_UPDATE_ROOT=https://static.rust-lang.org/rustup
ARG INSTALL_ORACLE_CLIENT=true
# build.sh passes these from extensions.env; keep the defaults in sync for
# direct docker build users.
ARG PGRX_019_VERSION=0.19.2
ARG PGRX_016_VERSION=0.16.1

RUN if [ "$USE_CHINA_MIRROR" = "true" ]; then \
        sed -i 's/deb.debian.org/mirrors.ustc.edu.cn/g' /etc/apt/sources.list.d/debian.sources; \
    fi

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    set -eux; \
    rm -f /etc/apt/apt.conf.d/docker-clean; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        autoconf \
        automake \
        bison \
        build-essential \
        ca-certificates \
        clang \
        cmake \
        curl \
        file \
        flex \
        gawk \
        gettext \
        git \
        libaio-dev \
        libboost-all-dev \
        libcgal-dev \
        libclang-dev \
        libcurl4-openssl-dev \
        libedit-dev \
        libffi-dev \
        libgdal-dev \
        libgeos-dev \
        libgeotiff-dev \
        libhealpix-cxx-dev \
        libicu-dev \
        libjson-c-dev \
        libkrb5-dev \
        libldap2-dev \
        liblz4-dev \
        libnuma-dev \
        libossp-uuid-dev \
        libpam0g-dev \
        libpcre2-dev \
        libperl-dev \
        libprotobuf-c-dev \
        libproj-dev \
        libreadline-dev \
        libsasl2-dev \
        libselinux1-dev \
        libsepol-dev \
        libsfcgal-dev \
        libsnappy-dev \
        libsodium-dev \
        libsqlite3-dev \
        libssl-dev \
        libsystemd-dev \
        libtiff-dev \
        libtool \
        libxml2-dev \
        libxslt1-dev \
        libzstd-dev \
        llvm \
        llvm-dev \
        m4 \
        ninja-build \
        patch \
        perl \
        pkg-config \
        protobuf-c-compiler \
        python3 \
        python3-dev \
        python3-pip \
        python3-psycopg2 \
        python3-setuptools \
        tcl-dev \
        unzip \
        uuid-dev \
        default-jre-headless \
        wget \
        xz-utils \
        zlib1g-dev

ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    RUSTUP_DIST_SERVER=$RUSTUP_DIST_SERVER \
    RUSTUP_UPDATE_ROOT=$RUSTUP_UPDATE_ROOT \
    PATH=/usr/local/cargo/bin:$PATH

RUN --mount=type=cache,target=/usr/local/rustup/downloads,sharing=locked \
    set -eux; \
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --profile minimal --default-toolchain "$RUST_VERSION"; \
    rustc --version; \
    cargo --version; \
    if [ "$USE_CHINA_MIRROR" = "true" ]; then \
        # crates.io 在本环境 DNS 不稳定,国内构建改用 USTC sparse 镜像 \
        mkdir -p "$CARGO_HOME"; \
        printf '%s\n' \
            '[source.crates-io]' \
            'replace-with = "ustc"' \
            '[source.ustc]' \
            'registry = "sparse+https://mirrors.ustc.edu.cn/crates.io-index/"' \
            > "$CARGO_HOME/config.toml"; \
    fi

ARG IVORY_VERSION=5.7
ARG HPEDB_VERSION=1.0.4

ENV IVORY_MAJOR=5 \
    IVORY_VERSION=$IVORY_VERSION \
    HPEDB_VERSION=$HPEDB_VERSION \
    PG_PREFIX=/var/local/ivorysql/ivorysql-5

RUN set -eux; \
    groupadd -g 1000 ivorysql; \
    useradd -u 1000 -g ivorysql -d /var/local/ivorysql -s /bin/sh ivorysql; \
    mkdir -p /var/local/ivorysql /usr/src/ivorysql /var/lib/ivorysql /docker-entrypoint-initdb.d; \
    chown -R ivorysql:ivorysql /var/local/ivorysql /usr/src/ivorysql /var/lib/ivorysql

# HPEDB pg_upgrade ships an edb2highgo PL/SQL migrator generated with ANTLR4:
# src/bin/pg_upgrade/Makefile requires ANTLR4_JAR plus an ANTLR4_RUNTIME_DIR
# whose layout is <dir>/runtime/src (headers) and <dir>/dist/libantlr4-runtime.a
# (prebuilt static runtime), both at version 4.13.2. Install a JRE, fetch the
# tool jar and build the C++ runtime once here so the main build can pass both
# locations to make.
RUN set -eux; \
    mkdir -p /opt/antlr4; \
    curl -fsSL -o /opt/antlr4/antlr-4.13.2-complete.jar https://www.antlr.org/download/antlr-4.13.2-complete.jar; \
    curl -fsSL -o /tmp/antlr4-runtime.zip https://www.antlr.org/download/antlr4-cpp-runtime-4.13.2-source.zip; \
    unzip -q /tmp/antlr4-runtime.zip -d /opt/antlr4; \
    rm -f /tmp/antlr4-runtime.zip; \
    cmake -S /opt/antlr4 -B /opt/antlr4/build -DCMAKE_BUILD_TYPE=Release; \
    cmake --build /opt/antlr4/build --target antlr4_static -j"$BUILD_JOBS"; \
    mkdir -p /opt/antlr4/dist; \
    install -m 0644 "$(find /opt/antlr4/build -name 'libantlr4-runtime.a' | head -1)" /opt/antlr4/dist/libantlr4-runtime.a; \
    test -s /opt/antlr4/dist/libantlr4-runtime.a; \
    ls -lh /opt/antlr4/dist/libantlr4-runtime.a /opt/antlr4/antlr-4.13.2-complete.jar

# build.sh stages the caller-supplied HPEDB source archive in the build
# context as hpedb.tar. Keep the archive and extraction step explicit so the
# build remains reproducible and does not depend on a remote branch.
COPY hpedb.tar /tmp/hpedb.tar
RUN set -eux; \
    mkdir -p /usr/src/hpedb; \
    mkdir -p /tmp/hpedb-src; \
    tar --extract --file /tmp/hpedb.tar --directory /tmp/hpedb-src; \
    configure_path="$(find /tmp/hpedb-src -maxdepth 3 -type f -name configure -print -quit)"; \
    if [ -z "$configure_path" ]; then \
        echo "ERROR: configure not found in HPEDB source archive" >&2; \
        exit 1; \
    fi; \
    src_dir="$(dirname "$configure_path")"; \
    rmdir /usr/src/hpedb; \
    mv "$src_dir" /usr/src/hpedb; \
    rm -rf /tmp/hpedb.tar /tmp/hpedb-src; \
    rm -rf /usr/src/hpedb/.git; \
    cd /usr/src/hpedb; \
    cr="$(printf '\r')"; \
    find . -type f -print0 | xargs -0 grep -IlZ "$cr" | xargs -0 -r sed -i 's/\r$//'; \
    ./configure \
        --prefix="$PG_PREFIX" \
        --enable-rpath \
        --with-tcl \
        --with-python \
        --with-gssapi \
        --with-pam \
        --with-ldap \
        --with-openssl \
        --with-libedit-preferred \
        --with-uuid=e2fs \
        --with-ossp-uuid \
        --with-libxml \
        --with-libxslt \
        --with-perl \
        --with-icu \
        --without-olicense \
        --with-hg_product_name=HPEDB \
        --with-hg_major_version=V1 \
        --with-hg_extral_version=0-4-0-0000 \
        --with-hg_hgdb_version=V9.0; \
    make -j"$BUILD_JOBS" \
        ANTLR4_JAR=/opt/antlr4/antlr-4.13.2-complete.jar \
        ANTLR4_RUNTIME_DIR=/opt/antlr4; \
    make install; \
    make -C contrib -j"$BUILD_JOBS"; \
    make -C contrib install

RUN set -eux; \
    mkdir -p /opt/ivorysql/oracle /tmp/oracle-client; \
    if [ "$INSTALL_ORACLE_CLIENT" = "true" ]; then \
        case "$(dpkg --print-architecture)" in \
            amd64) oarch="linuxx64" ;; \
            arm64) oarch="linux-arm64" ;; \
            *) echo "Unsupported architecture for Oracle Instant Client: $(dpkg --print-architecture)" >&2; exit 1 ;; \
        esac; \
        base="https://download.oracle.com/otn_software/linux/instantclient"; \
        curl --fail --location --show-error --silent --retry 5 --retry-connrefused \
            "$base/instantclient-basiclite-$oarch.zip" -o /tmp/oracle-client/basic.zip; \
        curl --fail --location --show-error --silent --retry 5 --retry-connrefused \
            "$base/instantclient-sdk-$oarch.zip" -o /tmp/oracle-client/sdk.zip; \
        unzip -q /tmp/oracle-client/basic.zip -d /tmp/oracle-client/basic; \
        unzip -q /tmp/oracle-client/sdk.zip -d /tmp/oracle-client/sdk; \
        ic_dir="$(find /tmp/oracle-client/basic -mindepth 1 -maxdepth 1 -type d -name 'instantclient_*' | head -n 1)"; \
        sdk_dir="$(find /tmp/oracle-client/sdk -mindepth 1 -maxdepth 1 -type d -name 'instantclient_*' | head -n 1)"; \
        [ -n "$ic_dir" ] || { echo "Could not locate Oracle Instant Client directory" >&2; exit 1; }; \
        [ -n "$sdk_dir" ] || { echo "Could not locate Oracle Instant Client SDK directory" >&2; exit 1; }; \
        cp -a "$ic_dir"/. /opt/ivorysql/oracle/; \
        cp -a "$sdk_dir"/sdk /opt/ivorysql/oracle/; \
        ln -sf "$(basename "$(find /opt/ivorysql/oracle -maxdepth 1 -name 'libclntsh.so.*' | head -n 1)")" /opt/ivorysql/oracle/libclntsh.so; \
        ln -sf "$(basename "$(find /opt/ivorysql/oracle -maxdepth 1 -name 'libocci.so.*' | head -n 1)")" /opt/ivorysql/oracle/libocci.so; \
    else \
        echo "Skipping Oracle Instant Client (INSTALL_ORACLE_CLIENT=false)"; \
    fi; \
    rm -rf /tmp/oracle-client

# Install cargo-pgrx separately from the extension build so extension pin or
# script changes do not force cargo-pgrx to be recompiled.
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/usr/local/cargo/git,sharing=locked \
    --mount=type=cache,target=/opt/ivorysql-cargo-target,sharing=locked \
    set -eux; \
    export CARGO_TARGET_DIR=/opt/ivorysql-cargo-target; \
    for pgrx in "$PGRX_019_VERSION" "$PGRX_016_VERSION"; do \
        root="/opt/cargo-pgrx/$pgrx"; \
        if [ ! -x "$root/bin/cargo-pgrx" ]; then \
            cargo install cargo-pgrx --version "$pgrx" --locked --root "$root"; \
        fi; \
    done

COPY build-extensions.sh extensions.env /usr/local/bin/
RUN chmod +x /usr/local/bin/build-extensions.sh
# Run the extension build in phases so a late failure does not discard the
# completed earlier phases from the Docker layer cache.
RUN /usr/local/bin/build-extensions.sh core
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/usr/local/cargo/git,sharing=locked \
    --mount=type=cache,target=/opt/ivorysql-cargo-target,sharing=locked \
    /usr/local/bin/build-extensions.sh rust-core
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/usr/local/cargo/git,sharing=locked \
    --mount=type=cache,target=/opt/ivorysql-cargo-target,sharing=locked \
    /usr/local/bin/build-extensions.sh rust-search
# pgauditlogtofile's Makefile appends -lz/-llz4/-lzstd to PG_CFLAGS, which
# never reaches the shared-library link line. PGDG servers export those
# symbols because they are configured --with-lz4/--with-zstd; the HPEDB
# server is not, so the module would fail to load with undefined
# LZ4F_*/ZSTD_*/deflate symbols. Relink the module with the libraries
# explicitly. This lives outside build-extensions.sh so the expensive
# extension phases above stay cached.
RUN set -eux; \
    src=/usr/src/ivory-ext/pgauditlogtofile; \
    rm -rf "$src"; \
    git -c advice.detachedHead=false clone --depth 1 \
        --branch "v$(sed -n 's/^PGAUDITLOGTOFILE_SOURCE_VERSION=//p' /usr/local/bin/extensions.env)" \
        https://github.com/fmbiete/pgauditlogtofile.git "$src"; \
    make -C "$src" -j"${BUILD_JOBS:-2}" PG_CONFIG="$PG_PREFIX/bin/pg_config" USE_PGXS=1 \
        SHLIB_LINK="-lz -llz4 -lzstd"; \
    make -C "$src" install PG_CONFIG="$PG_PREFIX/bin/pg_config" USE_PGXS=1 \
        SHLIB_LINK="-lz -llz4 -lzstd"; \
    rm -rf "$src"
RUN /usr/local/bin/build-extensions.sh verify

# Extra components: Groonga+pgroonga, pgvectorscale and pgBackRest. Kept in a
# separate script and layer so the cached extension phases above stay valid.
COPY build-extras.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/build-extras.sh
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    set -eux; \
    rm -f /etc/apt/apt.conf.d/docker-clean; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        libbz2-dev \
        libmsgpack-dev \
        libssh2-1-dev \
        libunistring-dev \
        libxxhash-dev \
        meson
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/usr/local/cargo/git,sharing=locked \
    --mount=type=cache,target=/opt/ivorysql-cargo-target,sharing=locked \
    CARGO_TARGET_DIR=/opt/ivorysql-cargo-target \
    /usr/local/bin/build-extras.sh

# pgsodium and supabase_vault are preloaded and, by default, look for a key
# script at $SHAREDIR/extension/pgsodium_getkey. Install one so a bare
# docker run works without the HighgoBase compose overrides; the compose
# file still points both GUCs at the bind-mounted pgsodium_getkey.sh.
RUN set -eux; \
    SHAREDIR="$(/var/local/ivorysql/ivorysql-$IVORY_MAJOR/bin/pg_config --sharedir)"; \
    getkey="$SHAREDIR/extension/pgsodium_getkey"; \
    printf '%s\n' \
        '#!/bin/sh' \
        'set -eu' \
        'if [ -n "${PGSODIUM_SERVER_SECRET:-}" ]; then' \
        '    printf "%s" "$PGSODIUM_SERVER_SECRET"' \
        '    exit 0' \
        'fi' \
        'KEY_FILE="${PGDATA:-/var/local/ivorysql/ivorysql-$IVORY_MAJOR/data}/root.key"' \
        'if [ ! -f "$KEY_FILE" ]; then' \
        '    openssl rand -hex 32 | tr -d "\n" > "$KEY_FILE"' \
        '    chmod 600 "$KEY_FILE"' \
        'fi' \
        'cat "$KEY_FILE"' \
        > "$getkey"; \
    chmod 755 "$getkey"

# Keep every runtime shared library used by the PostgreSQL server, extension
# modules and extension command-line tools. The final image is the same Debian
# release, but intentionally does not contain PostgreSQL server packages.
RUN set -eux; \
    PGBIN="$PG_PREFIX/bin"; \
    PKGLIBDIR="$("$PGBIN/pg_config" --pkglibdir)"; \
    mkdir -p /opt/ivorysql/ext-libs /opt/ivorysql/ext-share; \
    export LD_LIBRARY_PATH="/opt/ivorysql/ext-libs:$PG_PREFIX/lib:/opt/ivorysql/oracle${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; \
    scan=/tmp/ivory-ext-scan; next=/tmp/ivory-ext-next; \
    : > "$scan"; \
    { \
        find "$PKGLIBDIR" -maxdepth 1 \( -type f -o -type l \) -name '*.so*'; \
        find "$PGBIN" -maxdepth 1 -type f -perm /111; \
        [ -x /usr/local/bin/pgagent ] && echo /usr/local/bin/pgagent; \
    } >> "$scan"; \
    while [ -s "$scan" ]; do \
        : > "$next"; \
        while IFS= read -r obj; do \
            [ -e "$obj" ] || continue; \
            ldd "$obj" 2>/dev/null || true; \
        done < "$scan" \
            | awk '/=> \// {print $3} /^[[:space:]]*\/.*\.so/ {print $1}' \
            | sort -u \
            | while IFS= read -r dep; do \
                case "$(basename "$dep")" in \
                    libc.so.*|libm.so.*|libpthread.so.*|libdl.so.*|librt.so.*|libresolv.so.*|libutil.so.*|ld-linux*.so.*) continue ;; \
                esac; \
                soname="$(readelf -d "$dep" 2>/dev/null | sed -n 's/.*(SONAME).*\[\(.*\)\].*/\1/p')"; \
                [ -n "$soname" ] || soname="$(basename "$dep")"; \
                if [ -e "/opt/ivorysql/ext-libs/$soname" ]; then \
                    continue; \
                fi; \
                cp -Lf "$dep" "/opt/ivorysql/ext-libs/$soname"; \
                echo "/opt/ivorysql/ext-libs/$soname"; \
            done >> "$next"; \
        mv "$next" "$scan"; \
    done; \
    rm -f "$scan"; \
    for dir in proj gdal; do \
        if [ -d "/usr/share/$dir" ]; then cp -a "/usr/share/$dir" /opt/ivorysql/ext-share/; fi; \
    done

RUN rm -rf /usr/src/hpedb /usr/local/share/doc /usr/local/share/man
RUN chown -R ivorysql:ivorysql /var/local/ivorysql/ivorysql-$IVORY_MAJOR
RUN wget -O /usr/local/bin/gosu "https://github.com/tianon/gosu/releases/download/1.11/gosu-$(dpkg --print-architecture)" \
    && chmod +x /usr/local/bin/gosu

FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

ARG HPEDB_VERSION=1.0.4
ARG IVORY_VERSION=5.7

LABEL org.opencontainers.image.title="HPEDB HighgoBase" \
      org.opencontainers.image.description="HPEDB 1.0.4 (IvorySQL 5.7 / PostgreSQL 18.7) in PostgreSQL mode with the HighgoBase source-built extension bundle" \
      org.opencontainers.image.version="$HPEDB_VERSION" \
      org.opencontainers.image.vendor="HighgoBase" \
      com.highgobase.image.variant="standalone"

RUN set -eux; \
    groupadd -g 1000 ivorysql; \
    useradd -u 1000 -g ivorysql -d /var/local/ivorysql -s /bin/sh ivorysql; \
    mkdir -p /docker-entrypoint-initdb.d

COPY --from=builder --chown=ivorysql:ivorysql /var/local/ivorysql /var/local/ivorysql/
COPY --from=builder --chown=ivorysql:ivorysql /opt/ivorysql/ext-libs /opt/ivorysql/ext-libs
COPY --from=builder --chown=ivorysql:ivorysql /opt/ivorysql/ext-share /opt/ivorysql/ext-share
COPY --from=builder --chown=ivorysql:ivorysql /opt/ivorysql/oracle /opt/ivorysql/oracle
COPY --from=builder --chown=ivorysql:ivorysql /usr/local/bin/gosu /usr/local/bin/gosu
COPY --from=builder --chown=ivorysql:ivorysql /usr/local/bin/pgagent /usr/local/bin/pgagent
COPY extensions.env /usr/local/share/hpedb-highgobase/extensions.env
COPY EXTENSIONS.md /usr/local/share/hpedb-highgobase/EXTENSIONS.md

ENV IVORY_MAJOR=5 \
    IVORY_VERSION=$IVORY_VERSION \
    HPEDB_VERSION=$HPEDB_VERSION \
    POSTGRES_INITDB_ARGS="--encoding=UTF8 --locale=C.UTF-8 --dbmode=pg" \
    IVORYSQL_NATIVE_USER=ivorysql \
    IVORYSQL_SHARED_PRELOAD_LIBRARIES="timescaledb,gb18030_2022,pg_stat_statements,pg_net,pgsodium,supabase_vault,pg_cron,pg_search,credcheck,pgaudit,pgauditlogtofile,pg_stat_kcache,pg_wait_sampling,pg_qualstats,pglogical,pg_hint_plan"

ARG USE_CHINA_MIRROR=false
RUN if [ "$USE_CHINA_MIRROR" = "true" ]; then \
        sed -i 's/deb.debian.org/mirrors.ustc.edu.cn/g' /etc/apt/sources.list.d/debian.sources; \
    fi

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates \
        libaio1 \
        libboost-date-time1.74.0 \
        libboost-filesystem1.74.0 \
        libboost-regex1.74.0 \
        libboost-system1.74.0 \
        libboost-thread1.74.0 \
        libcurl4 \
        libedit2 \
        libevent-2.1-7 \
        libgdal32 \
        libgeos-c1v5 \
        libgssapi-krb5-2 \
        libicu72 \
        libjson-c5 \
        libkrb5-3 \
        libldap-2.5-0 \
        liblz4-1 \
        libnsl2 \
        libossp-uuid16 \
        libpam0g \
        libpcre2-8-0 \
        libproj25 \
        libprotobuf-c1 \
        libreadline8 \
        libsasl2-2 \
        libselinux1 \
        libsnappy1v5 \
        libsodium23 \
        libssl3 \
        libstdc++6 \
        libuuid1 \
        libxml2 \
        libxslt1.1 \
        libzstd1 \
        openssl \
        openssh-client \
        openssh-server \
        perl \
        python3 \
        python3-psycopg2 \
        tcl \
        tcl-dev \
        tzdata

ENV PGDATA=/var/local/ivorysql/ivorysql-5/data \
    PATH=/var/local/ivorysql/ivorysql-5/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LD_LIBRARY_PATH=/opt/ivorysql/ext-libs:/opt/ivorysql/oracle \
    PROJ_DATA=/opt/ivorysql/ext-share/proj \
    PROJ_LIB=/opt/ivorysql/ext-share/proj \
    GDAL_DATA=/opt/ivorysql/ext-share/gdal

RUN mkdir -p "$PGDATA" \
    && chown -R ivorysql:ivorysql "$PGDATA" \
    && chmod 1777 "$PGDATA"
RUN mkdir -p /var/run/postgresql \
    && chown -R ivorysql:ivorysql /var/run/postgresql \
    && chmod 3777 /var/run/postgresql

VOLUME ["/var/local/ivorysql/ivorysql-5/data", "/var/local/ivorysql/data"]

COPY 5/bookworm/docker-entrypoint.sh 5/bookworm/docker-ensure-initdb.sh /usr/local/bin/
RUN ln -sT docker-ensure-initdb.sh /usr/local/bin/docker-enforce-initdb.sh \
    && chmod +x /usr/local/bin/docker-entrypoint.sh /usr/local/bin/docker-ensure-initdb.sh

ENTRYPOINT ["docker-entrypoint.sh"]

STOPSIGNAL SIGINT

EXPOSE 5432 5866 1521

CMD ["postgres"]
