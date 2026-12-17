# Offline HPEDB 1.0.4 HighgoBase image.
#
# Phase 1 (networked host): offline/build-base.sh produces the toolchain base
# image highgobase-base:ivorysql5.6-hpedb104 and the slim runtime base image
# highgobase-runtime-base:ivorysql5.6-hpedb104 (shared with ivorysql-highgobase).
# Phase 2 (air-gapped host): this file, with --network=none, compiles HPEDB and
# every extension from offline/vendor/<name>-<version>.tar.

ARG BUILD_BASE_IMAGE=highgobase-base:ivorysql5.6-hpedb104
ARG RUNTIME_BASE_IMAGE=highgobase-runtime-base:ivorysql5.6-hpedb104

FROM ${BUILD_BASE_IMAGE} AS builder

ARG CARGO_NET_OFFLINE=true
ARG RUST_VERSION=1.97.1
ENV DEBIAN_FRONTEND=noninteractive \
    CARGO_NET_OFFLINE=$CARGO_NET_OFFLINE \
    RUSTUP_TOOLCHAIN=$RUST_VERSION \
    LINDERA_CACHE=/opt/lindera-cache \
    VENDOR_DIR=/opt/vendor \
    IVORY_MAJOR=5 \
    PG_PREFIX=/var/local/ivorysql/ivorysql-5

ARG IVORY_VERSION=5.7
ARG HPEDB_VERSION=1.0.4
ARG BUILD_JOBS=2
ARG CARGO_BUILD_JOBS=2
ARG PGRX_019_VERSION=0.19.2
ARG PGRX_016_VERSION=0.16.1
ARG INSTALL_ORACLE_CLIENT=true

RUN set -eux; \
    getent group ivorysql >/dev/null || groupadd -g 1000 ivorysql; \
    id -u ivorysql >/dev/null 2>&1 || useradd -u 1000 -g ivorysql -d /var/local/ivorysql -s /bin/sh ivorysql; \
    mkdir -p /var/local/ivorysql /usr/src/hpedb /var/lib/ivorysql /docker-entrypoint-initdb.d; \
    chown -R ivorysql:ivorysql /var/local/ivorysql /usr/src/hpedb /var/lib/ivorysql

# The ANTLR jar/runtime were downloaded while building the online base image.
RUN set -eux; \
    test -s /opt/antlr4/antlr-4.13.2-complete.jar; \
    test -s /opt/antlr4/cpp-runtime/dist/lib/libantlr4-runtime.a; \
    java -version

RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro \
    set -eux; \
    archive="$(awk -F'\t' '$1 == "hpedb" { print $2; exit }' /opt/vendor/SOURCES.tsv)"; \
    test -n "$archive"; \
    rm -rf /usr/src/hpedb /tmp/hpedb-src; \
    mkdir -p /usr/src/hpedb /tmp/hpedb-src; \
    tar --extract --file "/opt/vendor/$archive" --directory /tmp/hpedb-src; \
    configure_path="$(find /tmp/hpedb-src -maxdepth 3 -type f -name configure -print -quit)"; \
    if [ -z "$configure_path" ]; then \
        echo "ERROR: configure not found in HPEDB source archive" >&2; \
        exit 1; \
    fi; \
    src_dir="$(dirname "$configure_path")"; \
    rmdir /usr/src/hpedb; \
    mv "$src_dir" /usr/src/hpedb; \
    rm -rf /tmp/hpedb-src; \
    rm -rf /usr/src/hpedb/.git; \
    cd /usr/src/hpedb; \
    cr="$(printf '\r')"; \
    find . -type f -print0 | xargs -0 grep -IlZ "$cr" | xargs -0 -r sed -i 's/\r$//'; \
    license_dir="$PWD/dep/license/x86_64"; \
    if [ ! -f "$license_dir/lib/libolicense.a" ]; then \
        echo "ERROR: HPEDB olicense library not found in the source archive" >&2; \
        exit 1; \
    fi; \
    rm -f "$license_dir/lib/libolicense.so" "$license_dir/lib/libolicense.so.1"; \
    export LD_LIBRARY_PATH="$license_dir/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; \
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
        --with-includes="$license_dir/include" \
        --with-libraries="$license_dir/lib" \
        --with-olicense \
        --with-hg_product_name=HPEDB \
        --with-hg_major_version=V1 \
        --with-hg_extral_version=0-4-0-0000 \
        --with-hg_hgdb_version=V9.0; \
    make -j"$BUILD_JOBS" \
        ANTLR4_JAR="$ANTLR4_JAR" \
        ANTLR4_RUNTIME_DIR="$ANTLR4_RUNTIME_DIR" \
        ANTLR4_RUNTIME_LIB="$ANTLR4_RUNTIME_LIB"; \
    make install; \
    make -C contrib -j"$BUILD_JOBS"; \
    make -C contrib install; \
    mkdir -p "$PG_PREFIX/license"; \
    test -x "$PG_PREFIX/bin/olicchk"

RUN set -eux; \
    if [ "$INSTALL_ORACLE_CLIENT" = "true" ]; then \
        test -f /opt/ivorysql/oracle/sdk/include/oci.h || { \
            echo "ERROR: the base image was built without Oracle Instant Client; rebuild it with INSTALL_ORACLE_CLIENT=true or set INSTALL_ORACLE_CLIENT=false" >&2; \
            exit 1; \
        }; \
    fi

RUN set -eux; \
    for pgrx in "$PGRX_019_VERSION" "$PGRX_016_VERSION"; do \
        test -x "/opt/cargo-pgrx/$pgrx/bin/cargo-pgrx" || { \
            echo "ERROR: cargo-pgrx $pgrx is missing from the base image" >&2; \
            exit 1; \
        }; \
    done

COPY build-extensions.sh extensions.env /usr/local/bin/
RUN chmod +x /usr/local/bin/build-extensions.sh

RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro /usr/local/bin/build-extensions.sh core
RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro /usr/local/bin/build-extensions.sh rust-core
RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro /usr/local/bin/build-extensions.sh rust-search

RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro \
    set -eux; \
    src=/usr/src/ivory-ext/pgauditlogtofile; \
    rm -rf "$src"; \
    mkdir -p "$src"; \
    archive="$(awk -F'\t' '$1 == "pgauditlogtofile" { print $2; exit }' /opt/vendor/SOURCES.tsv)"; \
    test -n "$archive"; \
    tar --extract --file "/opt/vendor/$archive" --directory "$src" --strip-components 1; \
    make -C "$src" -j"${BUILD_JOBS:-2}" PG_CONFIG="$PG_PREFIX/bin/pg_config" USE_PGXS=1 \
        SHLIB_LINK="-lz -llz4 -lzstd"; \
    make -C "$src" install PG_CONFIG="$PG_PREFIX/bin/pg_config" USE_PGXS=1 \
        SHLIB_LINK="-lz -llz4 -lzstd"; \
    rm -rf "$src"

RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro /usr/local/bin/build-extensions.sh verify

COPY build-extras.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/build-extras.sh
RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro \
    CARGO_TARGET_DIR=/opt/ivorysql-cargo-target \
    /usr/local/bin/build-extras.sh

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
                if [ -e "/opt/ivorysql/ext-libs/$soname" ]; then continue; fi; \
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

FROM ${RUNTIME_BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive

LABEL org.opencontainers.image.title="HPEDB HighgoBase" \
      org.opencontainers.image.description="HPEDB 1.0.4 (IvorySQL 5.7 / PostgreSQL 18.7) in PostgreSQL mode with the HighgoBase source-built extension bundle (offline build)" \
      org.opencontainers.image.version="1.0.4" \
      org.opencontainers.image.vendor="HighgoBase" \
      com.highgobase.image.variant="standalone-offline"

RUN set -eux; \
    getent group ivorysql >/dev/null || groupadd -g 1000 ivorysql; \
    id -u ivorysql >/dev/null 2>&1 || useradd -u 1000 -g ivorysql -d /var/local/ivorysql -s /bin/sh ivorysql; \
    mkdir -p /docker-entrypoint-initdb.d

COPY --from=builder --chown=ivorysql:ivorysql /var/local/ivorysql /var/local/ivorysql/
COPY --from=builder --chown=ivorysql:ivorysql /opt/ivorysql/ext-libs /opt/ivorysql/ext-libs
COPY --from=builder --chown=ivorysql:ivorysql /opt/ivorysql/ext-share /opt/ivorysql/ext-share
COPY --from=builder --chown=ivorysql:ivorysql /opt/ivorysql/oracle /opt/ivorysql/oracle
COPY --from=builder --chown=ivorysql:ivorysql /usr/local/bin/gosu /usr/local/bin/gosu
COPY --from=builder --chown=ivorysql:ivorysql /usr/local/bin/pgagent /usr/local/bin/pgagent
COPY --from=builder /opt/wheelhouse /opt/wheelhouse
COPY extensions.env /usr/local/share/hpedb-highgobase/extensions.env
COPY EXTENSIONS.md /usr/local/share/hpedb-highgobase/EXTENSIONS.md

ENV IVORY_MAJOR=5 \
    IVORY_VERSION=5.7 \
    HPEDB_VERSION=1.0.4 \
    POSTGRES_INITDB_ARGS="--encoding=UTF8 --locale=C.UTF-8 --dbmode=pg" \
    IVORYSQL_NATIVE_USER=ivorysql \
    IVORYSQL_SHARED_PRELOAD_LIBRARIES="timescaledb,gb18030_2022,pg_stat_statements,pg_net,pgsodium,supabase_vault,pg_cron,pg_search,credcheck,pgaudit,pgauditlogtofile,pg_stat_kcache,pg_wait_sampling,pg_qualstats,pglogical,pg_hint_plan"

ENV PGDATA=/var/local/ivorysql/ivorysql-5/data \
    PATH=/var/local/ivorysql/ivorysql-5/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    LD_LIBRARY_PATH=/opt/ivorysql/ext-libs:/opt/ivorysql/oracle \
    PROJ_DATA=/opt/ivorysql/ext-share/proj \
    PROJ_LIB=/opt/ivorysql/ext-share/proj \
    GDAL_DATA=/opt/ivorysql/ext-share/gdal

RUN mkdir -p "$PGDATA" \
    && chown -R ivorysql:ivorysql "$PGDATA" \
    && chmod 1777 "$PGDATA" \
    && mkdir -p /var/local/ivorysql/ivorysql-5/license \
    && chown ivorysql:ivorysql /var/local/ivorysql/ivorysql-5/license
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
