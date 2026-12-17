# Offline IvorySQL 5.6 HighgoBase image.
#
# Phase 1 (networked host): offline/build-base.sh produces the toolchain base
# image highgobase-base:ivorysql5.6-hpedb104 and the slim runtime base image
# highgobase-runtime-base:ivorysql5.6-hpedb104 (shared with hpedb-highgobase).
# Phase 2 (air-gapped host): this file, with --network=none, compiles IvorySQL
# and every extension from offline/vendor/<name>-<version>.tar.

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

ARG IVORY_VERSION=5.6
ARG BUILD_JOBS=2
ARG CARGO_BUILD_JOBS=2
ARG PGRX_019_VERSION=0.19.2
ARG PGRX_016_VERSION=0.16.1
ARG INSTALL_ORACLE_CLIENT=true

RUN set -eux; \
    getent group ivorysql >/dev/null || groupadd -g 1000 ivorysql; \
    id -u ivorysql >/dev/null 2>&1 || useradd -u 1000 -g ivorysql -d /var/local/ivorysql -s /bin/sh ivorysql; \
    mkdir -p /var/local/ivorysql /usr/src/ivorysql /var/lib/ivorysql /docker-entrypoint-initdb.d; \
    chown -R ivorysql:ivorysql /var/local/ivorysql /usr/src/ivorysql /var/lib/ivorysql

RUN --mount=type=bind,source=offline/vendor,target=/opt/vendor,ro \
    set -eux; \
    archive="$(awk -F'\t' '$1 == "ivorysql" { print $2; exit }' /opt/vendor/SOURCES.tsv)"; \
    test -n "$archive"; \
    rm -rf /usr/src/ivorysql; \
    mkdir -p /usr/src/ivorysql; \
    tar --extract --file "/opt/vendor/$archive" --directory /usr/src/ivorysql --strip-components 1; \
    cd /usr/src/ivorysql; \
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
        --with-icu; \
    make -j"$BUILD_JOBS"; \
    make install; \
    make -C contrib -j"$BUILD_JOBS"; \
    make -C contrib install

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

# pgauditlogtofile needs an explicit relink; source comes from the vendor tar.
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

RUN rm -rf /usr/src/ivorysql /usr/local/share/doc /usr/local/share/man
RUN chown -R ivorysql:ivorysql /var/local/ivorysql/ivorysql-$IVORY_MAJOR

FROM ${RUNTIME_BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive

LABEL org.opencontainers.image.title="IvorySQL HighgoBase" \
      org.opencontainers.image.description="IvorySQL 5.6 in PostgreSQL mode with the HighgoBase source-built extension bundle (offline build)" \
      org.opencontainers.image.version="5.6" \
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
COPY extensions.env /usr/local/share/ivorysql-highgobase/extensions.env
COPY EXTENSIONS.md /usr/local/share/ivorysql-highgobase/EXTENSIONS.md

ENV IVORY_MAJOR=5 \
    IVORY_VERSION=5.6 \
    POSTGRES_INITDB_ARGS="--encoding=UTF8 --locale=C.UTF-8 --dbmode=pg" \
    IVORYSQL_NATIVE_USER=ivorysql \
    IVORYSQL_SHARED_PRELOAD_LIBRARIES="timescaledb,gb18030_2022,pg_stat_statements,pg_net,pgsodium,supabase_vault,pg_cron,pg_search,credcheck,pgaudit,pgauditlogtofile,pg_wait_sampling,pg_hint_plan"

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
