#!/usr/bin/env bash
set -Eeuo pipefail

IVORY_HOME="${IVORY_HOME:-/var/local/ivorysql/ivorysql-5}"
PGDATA="${PATRONI_POSTGRESQL_DATA_DIR:-${PGDATA:-${IVORY_HOME}/data}}"
PATRONICONF="${PATRONICONF:-${IVORY_HOME}/patroni}"
PATRONI_CONFIG_FILE="${PATRONI_CONFIG_FILE:-${PATRONICONF}/patroni.yml}"
IVORYSQL_OS_USER="${IVORYSQL_OS_USER:-ivorysql}"
POST_BOOTSTRAP_SCRIPT="${POST_BOOTSTRAP_SCRIPT:-/tmp/ivorysql-ha-post-bootstrap.sh}"

IVORYSQL_NATIVE_USER="${IVORYSQL_NATIVE_USER:-ivorysql}"
IVORYSQL_USER="${PATRONI_SUPERUSER_USERNAME:-${IVORYSQL_SUPERUSER:-${IVORYSQL_USER:-${IVORYSQL_NATIVE_USER}}}}"
IVORYSQL_DB="${IVORYSQL_DB:-${IVORYSQL_DATABASE:-${POSTGRES_DB:-${IVORYSQL_USER}}}}"
POSTGRES_USER="${POSTGRES_USER:-postgres}"
export IVORYSQL_NATIVE_USER IVORYSQL_USER IVORYSQL_DB POSTGRES_USER

log() {
	printf '[ivorysql-ha] %s\n' "$*"
}

die() {
	printf '[ivorysql-ha] ERROR: %s\n' "$*" >&2
	exit 1
}

# Quote a scalar for Patroni's YAML configuration using single quotes.
yaml_squote() {
	local value="${1-}"
	value="${value//\'/\'\'}"
	printf "'%s'" "${value}"
}

# HPEDB opens <prefix>/license/olicense.dat and rejects symlinks, while the
# documented mount point is <prefix>/license/license.dat. When only license.dat
# is mounted, copy it to the name HPEDB expects. Mounting olicense.dat directly
# keeps this a no-op.
docker_prepare_license() {
	local licdir="${IVORY_HOME}/license"
	if [ ! -d "$licdir" ]; then
		return 0
	fi
	if [ -f "$licdir/olicense.dat" ] && [ ! -L "$licdir/olicense.dat" ]; then
		return 0
	fi
	if [ -f "$licdir/license.dat" ]; then
		rm -f "$licdir/olicense.dat"
		if ! cp "$licdir/license.dat" "$licdir/olicense.dat" 2>/dev/null; then
			printf >&2 'warning: could not copy %s/license.dat to olicense.dat\n' "$licdir"
		fi
	fi
}

prepare_directories() {
	local config_dir
	config_dir="$(dirname "${PATRONI_CONFIG_FILE}")"
	mkdir -p "${PGDATA}" "${PATRONICONF}" "${config_dir}"
	if [ "$(id -u)" = "0" ]; then
		find "${PGDATA}" "${PATRONICONF}" \
			\! -user "${IVORYSQL_OS_USER}" \
			-exec chown "${IVORYSQL_OS_USER}:${IVORYSQL_OS_USER}" {} + 2>/dev/null || true
	fi
	chmod 0700 "${PGDATA}" 2>/dev/null || true
	chmod 0750 "${PATRONICONF}" 2>/dev/null || true
}

# Patroni appends its connection string to post_bootstrap. Keeping the helper
# on disk avoids fragile shell/SQL quoting in the generated YAML.
write_post_bootstrap_script() {
	local old_umask
	old_umask="$(umask)"
	umask 077
	cat > "${POST_BOOTSTRAP_SCRIPT}" <<'EOF'
#!/bin/sh
set -eu

conninfo="${1:-}"
if [ -z "${conninfo}" ]; then
	echo "missing Patroni connection string" >&2
	exit 1
fi

ensure_role() {
	role="$1"
	password="$2"
	if [ -z "${role}" ] || [ "${role}" = "${IVORYSQL_USER:-}" ]; then
		return 0
	fi
	if [ -z "${password}" ]; then
		echo "missing password for compatibility role ${role}" >&2
		exit 1
	fi
	echo "ensuring HighgoBase role ${role}"
	psql -X "${conninfo}" -v ON_ERROR_STOP=1 \
		--set role="${role}" --set password="${password}" <<'EOSQL'
SELECT format('CREATE ROLE %I LOGIN SUPERUSER PASSWORD %L', :'role', :'password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'role');
\gexec
SELECT format('ALTER ROLE %I WITH LOGIN SUPERUSER PASSWORD %L', :'role', :'password');
\gexec
EOSQL
}

ensure_role "${IVORYSQL_NATIVE_USER}" "${IVORYSQL_PASSWORD:-${POSTGRES_PASSWORD:-}}"
compat_role="${POSTGRES_USER:-postgres}"
if [ "${compat_role}" = "${IVORYSQL_USER:-}" ]; then
	compat_role='postgres'
fi
ensure_role "${compat_role}" "${POSTGRES_PASSWORD:-${IVORYSQL_PASSWORD:-}}"

db="${IVORYSQL_DB:-}"
case "${db}" in
	''|postgres|template0|template1)
		exit 0
		;;
esac

existing="$(psql -X "${conninfo}" -v ON_ERROR_STOP=1 -v db="${db}" -tAc "SELECT 1 FROM pg_database WHERE datname = :'db'")"
if [ "${existing}" = "1" ]; then
	exit 0
fi

psql -X "${conninfo}" -v ON_ERROR_STOP=1 -v db="${db}" -v owner="${IVORYSQL_USER:-ivorysql}" \
	-c 'CREATE DATABASE :"db" OWNER :"owner"'
EOF
	chmod 0700 "${POST_BOOTSTRAP_SCRIPT}"
	umask "${old_umask}"
}

prepare_kubernetes_env() {
	if [ -n "${PATRONI_KUBERNETES_LABELS:-}" ] \
		&& [ -z "${PATRONI_KUBERNETES_NAMESPACE:-}" ] \
		&& [ -r /var/run/secrets/kubernetes.io/serviceaccount/namespace ]; then
		PATRONI_KUBERNETES_NAMESPACE="$(cat /var/run/secrets/kubernetes.io/serviceaccount/namespace)"
		export PATRONI_KUBERNETES_NAMESPACE
	fi
}

if [ "$(id -u)" = "0" ]; then
	prepare_directories
	command -v gosu >/dev/null 2>&1 || die "gosu is required to drop privileges to ${IVORYSQL_OS_USER}"
	exec gosu "${IVORYSQL_OS_USER}" "$0" "$@"
fi

prepare_directories

write_patroni_config() {
	local password="${PATRONI_SUPERUSER_PASSWORD:-${IVORYSQL_PASSWORD:-${POSTGRES_PASSWORD:-}}}"
	if [ -z "${password}" ]; then
		die "IVORYSQL_PASSWORD (or PATRONI_SUPERUSER_PASSWORD) is required to generate patroni.yml"
	fi

	local scope="${PATRONI_SCOPE:-ivorysql}"
	local name="${PATRONI_NAME:-${PATRONI_SERVICE_NAME:-${HOSTNAME:-ivorysql}}}"
	local host="${IVORYSQL_HOST:-${name}}"
	local auth="${IVORYSQL_HOST_AUTH_METHOD:-${POSTGRES_HOST_AUTH_METHOD:-md5}}"
	local db_mode="${IVORYSQL_DB_MODE:-${IVORYSQL_COMPATIBLE_MODE:-pg}}"
	local superuser="${IVORYSQL_USER}"
	local maintenance_db="${PATRONI_POSTGRESQL_DATABASE:-postgres}"
	local replicator="${PATRONI_REPLICATION_USERNAME:-${PATRONI_REPLICATOR_USERNAME:-replicator}}"
	local replicator_password="${PATRONI_REPLICATION_PASSWORD:-${PATRONI_REPLICATOR_PASSWORD:-${password}}}"
	local rewind="${PATRONI_REWIND_USERNAME:-rewind_user}"
	local rewind_password="${PATRONI_REWIND_PASSWORD:-${password}}"
	local etcd_hosts="${ETCD_HOSTS:-${PATRONI_ETCD3_HOSTS:-${PATRONI_ETCD3_HOST:-}}}"
	local restapi_listen="${PATRONI_RESTAPI_LISTEN:-0.0.0.0:8008}"
	local restapi_connect="${PATRONI_RESTAPI_CONNECT_ADDRESS:-${host}:8008}"
	local pg_listen="${PATRONI_POSTGRESQL_LISTEN:-0.0.0.0:5432}"
	local pg_connect="${PATRONI_POSTGRESQL_CONNECT_ADDRESS:-${host}:5432}"
	local bin_dir="${PATRONI_POSTGRESQL_BIN_DIR:-${IVORY_HOME}/bin}"
	local pgpass="${PATRONI_POSTGRESQL_PGPASS:-/tmp/.pgpass}"
	local locale="${IVORYSQL_LOCALE:-C.UTF-8}"
	local preload="${IVORYSQL_SHARED_PRELOAD_LIBRARIES:-timescaledb,gb18030_2022,pg_stat_statements,pg_net,pgsodium,supabase_vault,pg_cron,pg_search,credcheck,pgaudit,pgauditlogtofile,pg_stat_kcache,pg_wait_sampling,pg_qualstats,pglogical,pg_hint_plan}"
	local password_encryption='scram-sha-256'
	local log_level="${PATRONI_LOG_LEVEL:-INFO}"
	local traceback_level="${PATRONI_TRACEBACK_LEVEL:-ERROR}"
	local has_kubernetes=false

	case "${auth}" in
		trust|md5|scram-sha-256) ;;
		*) die "unsupported IVORYSQL_HOST_AUTH_METHOD: ${auth}" ;;
	esac

	case "${db_mode}" in
		pg|oracle) ;;
		*) die "unsupported IVORYSQL_DB_MODE: ${db_mode}" ;;
	esac

	if [ "${db_mode}" = "oracle" ]; then
		preload="liboracle_parser,ivorysql_ora,${preload}"
	fi

	if [ ! -f "${PGDATA}/PG_VERSION" ] && [ "${maintenance_db}" != "postgres" ]; then
		log "Using postgres for initial bootstrap; PATRONI_POSTGRESQL_DATABASE applies to an existing data directory"
		maintenance_db='postgres'
	fi

	if [ "${auth}" = "md5" ]; then
		password_encryption='md5'
	fi

	if [ -n "${PATRONI_KUBERNETES_LABELS:-}" ]; then
		has_kubernetes=true
	fi

	if [ -n "${PATRONI_KUBERNETES_NAMESPACE:-}" ] && [ "${has_kubernetes}" != "true" ]; then
		die "PATRONI_KUBERNETES_LABELS is required when PATRONI_KUBERNETES_NAMESPACE is set"
	fi

	if [ -n "${KUBERNETES_SERVICE_HOST:-}" ] \
		&& [ "${has_kubernetes}" != "true" ] \
		&& [ -z "${etcd_hosts}" ]; then
		die "PATRONI_KUBERNETES_LABELS is required for in-cluster Kubernetes DCS; alternatively set ETCD_HOSTS"
	fi

	if [ -z "${etcd_hosts}" ] && [ "${has_kubernetes}" != "true" ]; then
		die "ETCD_HOSTS is required, or configure Kubernetes DCS through PATRONI_KUBERNETES_LABELS"
	fi

	log "Generating ${PATRONI_CONFIG_FILE}"
	{
		cat <<EOF
scope: $(yaml_squote "${scope}")
name: $(yaml_squote "${name}")
namespace: $(yaml_squote "${PATRONI_NAMESPACE:-/service/}")
restapi:
  listen: $(yaml_squote "${restapi_listen}")
  connect_address: $(yaml_squote "${restapi_connect}")
EOF

		if [ -n "${etcd_hosts}" ]; then
			cat <<EOF
etcd3:
  hosts: $(yaml_squote "${etcd_hosts}")
EOF
		fi

		cat <<EOF
bootstrap:
  dcs:
    ttl: 30
    loop_wait: 10
    retry_timeout: 10
    maximum_lag_on_failover: 1048576
    primary_start_timeout: 300
    synchronous_mode: false
    postgresql:
      use_pg_rewind: true
      parameters:
        wal_level: replica
        hot_standby: 'on'
        wal_keep_size: 100
        max_wal_senders: 10
        max_replication_slots: 10
        wal_log_hints: 'on'
        archive_mode: 'off'
        archive_timeout: 1800s
        logging_collector: 'on'
  post_bootstrap: $(yaml_squote "${POST_BOOTSTRAP_SCRIPT}")
  initdb:
    - encoding: 'UTF8'
    - locale: $(yaml_squote "${locale}")
    - auth: $(yaml_squote "${auth}")
    - dbmode: $(yaml_squote "${db_mode}")

postgresql:
  database: $(yaml_squote "${maintenance_db}")
  listen: $(yaml_squote "${pg_listen}")
  connect_address: $(yaml_squote "${pg_connect}")
  bin_dir: $(yaml_squote "${bin_dir}")
  data_dir: $(yaml_squote "${PGDATA}")
  config_dir: $(yaml_squote "${PGDATA}")
  pgpass: $(yaml_squote "${pgpass}")
  authentication:
    replication:
      username: $(yaml_squote "${replicator}")
      password: $(yaml_squote "${replicator_password}")
    rewind:
      username: $(yaml_squote "${rewind}")
      password: $(yaml_squote "${rewind_password}")
    superuser:
      username: $(yaml_squote "${superuser}")
      password: $(yaml_squote "${password}")
  parameters:
    ssl: 'off'
    logging_collector: 'on'
    log_directory: 'log'
    ivorysql.listen_addresses: '*'
    password_encryption: $(yaml_squote "${password_encryption}")
    shared_preload_libraries: $(yaml_squote "${preload}")
  pg_hba:
    - local   all             all                                     peer
    - host    all             all             0.0.0.0/0               ${auth}
    - host    all             all             ::/0                    ${auth}
    - local   replication     all                                     peer
    - host    replication     all             0.0.0.0/0               ${auth}
    - host    replication     all             ::/0                    ${auth}

tags:
  nofailover: false
  noloadbalance: false
  clonefrom: false
  nosync: false

log:
  level: $(yaml_squote "${log_level}")
  traceback_level: $(yaml_squote "${traceback_level}")
  dir: $(yaml_squote "${PATRONICONF}")
EOF
	} > "${PATRONI_CONFIG_FILE}"
	chmod 0600 "${PATRONI_CONFIG_FILE}" 2>/dev/null || true
}

prepare_kubernetes_env
write_post_bootstrap_script
docker_prepare_license

if [ -f "${PATRONI_CONFIG_FILE}" ]; then
	log "Using existing ${PATRONI_CONFIG_FILE}"
else
	write_patroni_config
fi

if [ "${PATRONI_VALIDATE_CONFIG:-false}" = "true" ]; then
	patroni --validate-config "${PATRONI_CONFIG_FILE}"
fi

if [ "$#" -gt 0 ]; then
	exec "$@"
fi

log "Starting Patroni"
exec patroni "${PATRONI_CONFIG_FILE}"
