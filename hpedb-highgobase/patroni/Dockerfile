# Patroni-based HA layer for hpedb-highgobase 1.0.4 (PostgreSQL 18.7 ABI).
#
# Build the standalone image first:
#   cd .. && bash build.sh
#
# Then build this HA image from this directory:
#   DOCKER_BUILDKIT=1 docker build -t hpedb-highgobase-ha:1.0.4 .
#
# BASE_IMAGE can point at a locally built or registry-published
# hpedb-highgobase:1.0.4 image.

ARG BASE_IMAGE=hpedb-highgobase:1.0.4
FROM ${BASE_IMAGE}

# Patroni 4.1.5 includes the PostgreSQL 18 compatibility fixes required by
# HPEDB 1.0.4 (IvorySQL 5.7 / PostgreSQL 18.7).
ARG PATRONI_VERSION=4.1.5
ARG USE_CHINA_MIRROR=false

LABEL org.opencontainers.image.title="HPEDB HighgoBase Patroni HA" \
      org.opencontainers.image.description="HPEDB 1.0.4 (IvorySQL 5.7 / PostgreSQL 18.7) with Patroni-managed high availability" \
      org.opencontainers.image.version="1.0.4" \
      org.opencontainers.image.vendor="HighgoBase" \
      com.highgobase.image.variant="ha-patroni" \
      com.highgobase.patroni.version="${PATRONI_VERSION}"

ENV DEBIAN_FRONTEND=noninteractive \
    IVORY_HOME=/var/local/ivorysql/ivorysql-5 \
    PGDATA=/var/local/ivorysql/ivorysql-5/data \
    PATRONICONF=/var/local/ivorysql/ivorysql-5/patroni \
    PATRONI_VERSION=${PATRONI_VERSION}

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    set -eux; \
    if [ "$USE_CHINA_MIRROR" = "true" ] && [ -f /etc/apt/sources.list.d/debian.sources ]; then \
        sed -i 's/deb.debian.org/mirrors.ustc.edu.cn/g' /etc/apt/sources.list.d/debian.sources; \
    fi; \
    rm -f /etc/apt/apt.conf.d/docker-clean; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        python3-dnspython \
        python3-pip \
        python3-psutil \
        python3-psycopg2 \
        python3-setuptools \
        python3-wheel \
        python3-yaml; \
    rm -rf /var/lib/apt/lists/*

# python-etcd 0.4.x uses urllib3 1.x response APIs, so keep urllib3 below 2.
# dnspython is required by its import path but is not declared on every
# python-etcd wheel.
RUN PIP_BREAK_SYSTEM_PACKAGES=1 python3 -m pip install --no-cache-dir \
        "urllib3<2" \
        "patroni[etcd3]==${PATRONI_VERSION}" \
    && patroni --version \
    && python3 -c 'import etcd, patroni; print("Patroni etcd3 client OK")'

RUN mkdir -p "$PGDATA" "$PATRONICONF" \
    && chown -R ivorysql:ivorysql "$PGDATA" "$PATRONICONF" \
    && chmod 0700 "$PGDATA" \
    && chmod 0750 "$PATRONICONF"

# HPEDB's pg_ctl requires options to precede the subcommand, but Patroni
# invokes "pg_ctl promote -D <datadir> -W", so automatic failover can never
# promote a replica (PostgreSQL stays in recovery and the whole cluster is
# read-only). Keep the real binary as pg_ctl.real and install a normalizing
# shim in its place; the shim reorders argv to
# "pg_ctl -D <datadir> -W promote". IvorySQL/PostgreSQL pg_ctl accepts both
# forms and does not need this shim.
RUN set -eux; \
    mv "$IVORY_HOME/bin/pg_ctl" "$IVORY_HOME/bin/pg_ctl.real"; \
    chown ivorysql:ivorysql "$IVORY_HOME/bin/pg_ctl.real"
COPY pg_ctl-shim.sh "$IVORY_HOME/bin/pg_ctl"
RUN chmod 0755 "$IVORY_HOME/bin/pg_ctl" \
    && chown ivorysql:ivorysql "$IVORY_HOME/bin/pg_ctl"

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 0755 /usr/local/bin/docker-entrypoint.sh

VOLUME ["/var/local/ivorysql/ivorysql-5/data", "/var/local/ivorysql/ivorysql-5/patroni"]

EXPOSE 5432 5866 1521 8008

STOPSIGNAL SIGTERM

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

# The standalone base image sets CMD ["postgres"]; clear it so the entrypoint
# starts Patroni instead of bypassing it.
CMD []
