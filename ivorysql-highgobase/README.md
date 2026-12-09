# ivorysql-highgobase

Standalone IvorySQL 5.6 image for HighgoBase. The image keeps the upstream
`docker_library/5` build files untouched and adds the HighgoBase compatibility
layer in this directory only.

This variant is intentionally limited to:

- IvorySQL 5.6 (PostgreSQL 18.6 ABI)
- Debian bookworm
- Standalone deployment (no cluster or Kubernetes variant)
- Source-built third-party extensions only

Chinese documentation: [README.zh-CN.md](README.zh-CN.md).

## Build

```bash
cd docker_library/ivorysql-highgobase
bash build.sh
```

The build produces these local tags:

```text
ivorysql-highgobase:5.6
ivorysql-highgobase:5.6-bookworm
ivorysql-highgobase:latest
```

The first build compiles IvorySQL, PostgreSQL contrib, the source-backed
extension set, Rust/pgrx extensions, PostGIS, pgRouting, TimescaleDB, AGE,
pgAgent, plus Groonga, pgroonga, pgvectorscale and pgBackRest from
`build-extras.sh`. It is network-intensive and can take a long time. BuildKit
cache mounts are used for APT, rustup and Cargo artifacts. C/C++ and Cargo
parallelism default to an automatically selected value based on the Docker
daemon's CPU and memory limits; override them on constrained or larger
builders.

For the complete layer-by-layer build pipeline, automatic parallelism rules,
BuildKit cache mounts, direct `docker build` commands and troubleshooting, see
[BUILD.zh-CN.md](BUILD.zh-CN.md). Supabase extension coverage is documented in
[SUPABASE-EXTENSIONS.zh-CN.md](SUPABASE-EXTENSIONS.zh-CN.md).

Useful build options:

```bash
# Use the USTC Debian mirror.
USE_CHINA_MIRROR=true bash build.sh

# Skip Oracle Instant Client and therefore oracle_fdw.
INSTALL_ORACLE_CLIENT=false bash build.sh

# Override the automatically selected parallelism.
BUILD_JOBS=8 CARGO_BUILD_JOBS=4 bash build.sh

# Build for a specific platform and save a deployable image tar.
bash build.sh --platform linux/amd64 --save ../../higobase/standalone-deploy-shell/images/
```

`oracle_fdw` needs the Oracle Instant Client SDK at build time and the client
libraries at runtime. The image downloads both from Oracle by default. The
download is now required when `INSTALL_ORACLE_CLIENT=true`; if Oracle is not
reachable, disable it explicitly and `oracle_fdw` will be omitted from the
image.

## Database roles

The image follows the HGDB two-role initialization model. It keeps the native
IvorySQL superuser `ivorysql` and also creates the HighgoBase platform
superuser `postgres`. Both roles have `LOGIN` and `SUPERUSER` privileges and
coexist in the same cluster.

- `IVORYSQL_USER` selects the native superuser; this image defaults it through `IVORYSQL_NATIVE_USER=ivorysql`
- `POSTGRES_USER` selects the platform compatibility superuser and defaults to `postgres`
- Both roles use the same password by default; set `IVORYSQL_PASSWORD` and `POSTGRES_PASSWORD` separately if required
- The Linux process user remains `ivorysql`; `postgres` is a database role, not another OS account

`POSTGRES_USER` no longer replaces the native bootstrap user. Setting
`POSTGRES_USER=ivorysql` is not required and does not disable the native role.
If a legacy deployment still sets it to `ivorysql`, the entrypoint keeps that
native role and also creates the `postgres` compatibility role.

Verify the roles after the first initialization:

```sql
SELECT rolname, rolsuper, rolcanlogin
FROM pg_roles
WHERE rolname IN ('ivorysql', 'postgres')
ORDER BY rolname;
```

An existing data directory is not re-initialized. Add a missing role once after
upgrading the image:

```sql
CREATE ROLE postgres LOGIN SUPERUSER PASSWORD 'same-as-IVORYSQL_PASSWORD';
```

## Source pins and extension versions

All third-party extensions are compiled from source. The build does not
install `postgresql-18-*` PGDG packages, Supabase `.deb` files or ParadeDB
`.deb` files.

- Machine-readable pins: `extensions.env`; extra component pins live at the top of `build-extras.sh`
- Human-readable version table: [EXTENSIONS.md](EXTENSIONS.md)
- Build implementation: `build-extensions.sh` (core extensions) and `build-extras.sh` (Groonga, pgroonga, pgvectorscale, pgBackRest)

Notable source pins include PostGIS 3.7.0, pgRouting 4.0.2, TimescaleDB 2.32.0,
Apache AGE 1.8.0-rc0 (`PG18` branch tag), pg_search 0.21.4, pg_graphql 1.6.3,
wrappers 0.6.4, pgmq 1.13.2, pg_hashids (commit `cd0e1b31`) and pg_cron 1.6.8
(extension version 1.6); extra components include Groonga 16.1.5, PGroonga
4.1.0, pgvectorscale 0.9.1 and pgBackRest 2.60.1. `EXTENSIONS.md` lists the
source release and the installed PostgreSQL extension version for every plugin.

The Rust extensions use the same features as the upstream release artifacts:
`wrappers` is built with `all_fdws` (native and WASM FDWs); `pg_search` keeps
its upstream default feature set, so the optional ICU tokenizer is not built.

`pg_textsearch` is intentionally excluded because it registers the same `bm25`
access method as `pg_search`.

## Deploy with standalone-deploy-shell

```bash
cd ../../higobase/standalone-deploy-shell
mkdir -p images
docker save ivorysql-highgobase:5.6 -o images/ivorysql-highgobase-5.6.tar
./deploy.sh --db ivorysql
```

`deploy.sh` loads all `images/*.tar` files before starting the stack. The
HighgoBase compose file uses `ivorysql-highgobase:5.6` by default; override it
with `IVORYSQL_IMAGE` in `docker/.env` when needed.

## Included extensions

The image bundles the source-built PostgreSQL 18 extension set used by
HighgoBase:

- Supabase: `pg_graphql`, `pg_net`, `pgsodium`, `supabase_vault`,
  `pg_jsonschema`, `wrappers`, `index_advisor`, `pgjwt`, `pg_hashids`
- Queue and scheduling: `pgmq`, `pg_cron`, `pg_partman`; `pgagent` binary and
  SQL extension
- Search and vectors: `pg_search`, `vector`, `vectorscale` (pgvectorscale
  DiskANN), `pgroonga` and `pgroonga_database` (multilingual full-text
  search), `pg_trgm`, `rum`
- Spatial and analytics: `postgis`, `address_standardizer`,
  `address_standardizer_data_us`, `postgis_raster`, `postgis_topology`,
  `postgis_sfcgal`, `postgis_tiger_geocoder`, `pgrouting`, `timescaledb`,
  `age`, `pg_sphere`, `pointcloud`
- Language runtimes: `plperl`, `plperlu`, `plpython3u`, `pltcl`, `pltclu`,
  `gb18030_2022`
- Operations: `pgaudit`, `pgauditlogtofile`, `credcheck`, `pg_hint_plan`,
  `pg_stat_kcache`, `pg_wait_sampling`, `pg_qualstats`, `pg_track_settings`,
  `pglogical`, `pg_repack`, `hypopg`, `plpgsql_check`, `pgtap`, `oracle_fdw`,
  `http`, plus the `wal2json` logical decoding output plugin

The image also ships operational tooling: `pgbackrest` (built from source
against the IvorySQL libpq; the Debian package is too old for PostgreSQL 18),
`sshd`/`ssh` (openssh-server/openssh-client) and the Tcl runtime plus
`tcl-dev` headers.

Extensions that do not have a working PostgreSQL 18 build or are HGDB-only
remain hidden by the Studio extension list in HighgoBase.

## Verify

```sql
SHOW shared_preload_libraries;
SHOW ivorysql.database_mode;

SELECT name, default_version, installed_version
FROM pg_available_extensions
WHERE name IN (
  'pgmq', 'pg_cron', 'pg_net', 'pgsodium', 'supabase_vault',
  'pg_graphql', 'pg_jsonschema', 'wrappers', 'pg_hashids',
  'pg_search', 'vector', 'timescaledb', 'postgis',
  'address_standardizer', 'pg_partman', 'pg_repack', 'oracle_fdw',
  'pgroonga', 'pgroonga_database', 'vectorscale'
)
ORDER BY name;
```

`SHOW ivorysql.database_mode` should return `pg`.
