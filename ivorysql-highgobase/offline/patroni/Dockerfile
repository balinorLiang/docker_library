# Offline Patroni layer for ivorysql-highgobase 5.6.
ARG BASE_IMAGE=ivorysql-highgobase:5.6
FROM ${BASE_IMAGE}

ARG PATRONI_VERSION=4.1.5

LABEL org.opencontainers.image.title="IvorySQL HighgoBase Patroni HA" \
      org.opencontainers.image.description="IvorySQL 5.6 (PostgreSQL 18.6) with Patroni-managed high availability (offline build)" \
      org.opencontainers.image.version="5.6" \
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

COPY patroni/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 0755 /usr/local/bin/docker-entrypoint.sh

VOLUME ["/var/local/ivorysql/ivorysql-5/data", "/var/local/ivorysql/ivorysql-5/patroni"]

EXPOSE 5432 5866 1521 8008

STOPSIGNAL SIGTERM

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

CMD []
