# Offline Patroni layer for hpedb-highgobase 1.0.4.
ARG BASE_IMAGE=hpedb-highgobase:1.0.4
FROM ${BASE_IMAGE}

ARG PATRONI_VERSION=4.1.5

LABEL org.opencontainers.image.title="HPEDB HighgoBase Patroni HA" \
      org.opencontainers.image.description="HPEDB 1.0.4 (IvorySQL 5.7 / PostgreSQL 18.7) with Patroni-managed high availability (offline build)" \
      org.opencontainers.image.version="1.0.4" \
      org.opencontainers.image.vendor="HighgoBase" \
      com.highgobase.image.variant="ha-patroni-offline" \
      com.highgobase.patroni.version="${PATRONI_VERSION}"

ENV DEBIAN_FRONTEND=noninteractive \
    IVORY_HOME=/var/local/ivorysql/ivorysql-5 \
    PGDATA=/var/local/ivorysql/ivorysql-5/data \
    PATRONICONF=/var/local/ivorysql/ivorysql-5/patroni \
    PATRONI_VERSION=${PATRONI_VERSION}

# The wheelhouse is baked into the base image by offline/build-base.sh.
RUN set -eux; \
    PIP_BREAK_SYSTEM_PACKAGES=1 python3 -m pip install \
        --no-index --find-links=/opt/wheelhouse --no-cache-dir \
        "urllib3<2" "patroni[etcd3]==${PATRONI_VERSION}"; \
    patroni --version; \
    python3 -c 'import etcd, patroni; print("Patroni etcd3 client OK")'

RUN mkdir -p "$PGDATA" "$PATRONICONF" \
    && chown -R ivorysql:ivorysql "$PGDATA" "$PATRONICONF" \
    && chmod 0700 "$PGDATA" \
    && chmod 0750 "$PATRONICONF"

# HPEDB's pg_ctl requires options before the subcommand; Patroni calls
# "pg_ctl promote -D ...", so install the normalizing shim.
RUN set -eux; \
    mv "$IVORY_HOME/bin/pg_ctl" "$IVORY_HOME/bin/pg_ctl.real"; \
    chown ivorysql:ivorysql "$IVORY_HOME/bin/pg_ctl.real"
COPY patroni/pg_ctl-shim.sh "$IVORY_HOME/bin/pg_ctl"
RUN chmod 0755 "$IVORY_HOME/bin/pg_ctl" \
    && chown ivorysql:ivorysql "$IVORY_HOME/bin/pg_ctl"

COPY patroni/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 0755 /usr/local/bin/docker-entrypoint.sh

VOLUME ["/var/local/ivorysql/ivorysql-5/data", "/var/local/ivorysql/ivorysql-5/patroni"]

EXPOSE 5432 5866 1521 8008

STOPSIGNAL SIGTERM

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

CMD []
