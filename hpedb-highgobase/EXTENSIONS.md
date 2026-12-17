# Source-built extension versions

`hpedb-highgobase` does not install PGDG, ParadeDB or Supabase binary
packages. Every third-party extension is compiled from source. Core extensions
use the pinned tags or commits in `extensions.env` and are built by
`build-extensions.sh`. The extra components use the pins at the top of
`build-extras.sh` and are built in a separate layer.

The image runs HPEDB 1.0.4, which is based on IvorySQL 5.7 and PostgreSQL
18.7. HPEDB's bundled `contrib` modules are built from the same source tree.
HPEDB is configured with `--with-olicense`, so the licensed `hg_misc` contrib
module and the `olicchk` utility are included as well.

Build parallelism is selected automatically by `build.sh`, and the Dockerfile
uses BuildKit cache mounts for APT, rustup and Cargo artifacts. See
[BUILD.zh-CN.md](BUILD.zh-CN.md) for the complete pipeline, [README.md](README.md)
or [README.zh-CN.md](README.zh-CN.md) for image usage, and
[SUPABASE-EXTENSIONS.zh-CN.md](SUPABASE-EXTENSIONS.zh-CN.md) for Supabase
extension coverage.

## Extensions bundled with HPEDB 1.0.4

The following 60 control-backed extensions are installed from the HPEDB 1.0.4
source tree. Versions are taken from the corresponding `.control` files and are
the values exposed by `pg_available_extensions.default_version`.

| Extension | Extension version |
| --- | --- |
| `amcheck` | 1.5 |
| `autoinc` | 1.0 |
| `bloom` | 1.0 |
| `bool_plperl` | 1.0 |
| `bool_plperlu` | 1.0 |
| `btree_gin` | 1.3 |
| `btree_gist` | 1.8 |
| `citext` | 1.8 |
| `cube` | 1.5 |
| `dblink` | 1.2 |
| `dict_int` | 1.0 |
| `dict_xsyn` | 1.0 |
| `earthdistance` | 1.2 |
| `file_fdw` | 1.0 |
| `fuzzystrmatch` | 1.2 |
| `gb18030_2022` | 1.0 |
| `hg_misc` | 1.0 |
| `hstore` | 1.8 |
| `hstore_plperl` | 1.0 |
| `hstore_plperlu` | 1.0 |
| `hstore_plpython3u` | 1.0 |
| `insert_username` | 1.0 |
| `intagg` | 1.1 |
| `intarray` | 1.5 |
| `isn` | 1.3 |
| `ivorysql_ora` | 1.1 |
| `jsonb_plperl` | 1.0 |
| `jsonb_plperlu` | 1.0 |
| `jsonb_plpython3u` | 1.0 |
| `lo` | 1.2 |
| `ltree` | 1.3 |
| `ltree_plpython3u` | 1.0 |
| `moddatetime` | 1.0 |
| `ora_btree_gin` | 1.0 |
| `ora_btree_gist` | 1.0 |
| `pageinspect` | 1.13 |
| `pg_buffercache` | 1.6 |
| `pg_freespacemap` | 1.3 |
| `pg_get_functiondef` | 1.0 |
| `pg_logicalinspect` | 1.0 |
| `pg_prewarm` | 1.2 |
| `pg_stat_statements` | 1.12 |
| `pg_surgery` | 1.0 |
| `pg_trgm` | 1.6 |
| `pg_visibility` | 1.2 |
| `pg_walinspect` | 1.1 |
| `pgcrypto` | 1.4 |
| `pgrowlocks` | 1.2 |
| `pgstattuple` | 1.5 |
| `postgres_fdw` | 1.2 |
| `refint` | 1.0 |
| `seg` | 1.4 |
| `sslinfo` | 1.2 |
| `tablefunc` | 1.0 |
| `tcn` | 1.0 |
| `tsm_system_rows` | 1.0 |
| `tsm_system_time` | 1.0 |
| `unaccent` | 1.1 |
| `uuid-ossp` | 1.1 |
| `xml2` | 1.2 |

The built-in `plpgsql`, `plperl`, `plperlu`, `plpython3u`, `pltcl` and
`pltclu` procedural languages are also installed. `hg_misc` is part of that
list because HPEDB is built with `--with-olicense`; it exposes the license
views from the mounted `license.dat`.

HPEDB additionally installs these loadable modules without extension control
files: `auth_delay`, `auto_explain`, `basebackup_to_shell`, `basic_archive`,
`passwordcheck`, `pg_overexplain` and `test_decoding`. They are enabled through
server configuration rather than `CREATE EXTENSION`.

## Supabase and HighgoBase core extensions

| Extension | Source repository | Source pin | Source release | Extension version |
| --- | --- | --- | --- | --- |
| `pg_net` | `github.com/supabase/pg_net` | `v0.20.5` | 0.20.5 | 0.20.5 |
| `pgsodium` | `github.com/michelp/pgsodium` | `256934e` | 3.1.11 | 3.1.11 |
| `supabase_vault` | `github.com/supabase/vault` | `v0.3.2` | 0.3.2 | 0.3.2 |
| `pgmq` | `github.com/pgmq/pgmq` | `v1.13.2` | 1.13.2 | 1.13.2 |
| `pgjwt` | `github.com/michelp/pgjwt` | `f3d82fd` | 0.2.0 | 0.2.0 |
| `pg_hashids` | `github.com/iCyberon/pg_hashids` | `cd0e1b31` | 1.3 | 1.3 |
| `index_advisor` | `github.com/supabase/index_advisor` | `v0.2.1` | 0.2.1 | 0.2.1 |
| `pg_graphql` | `github.com/supabase/pg_graphql` | `v1.6.3` | 1.6.3 | 1.6.3 |
| `pg_jsonschema` | `github.com/supabase/pg_jsonschema` | `v0.3.4` | 0.3.4 | 0.3.4 |
| `wrappers` | `github.com/supabase/wrappers` | `v0.6.4` | 0.6.4 | 0.6.4 |
| `pg_search` | `github.com/paradedb/paradedb` | `v0.21.4` | 0.21.4 | 0.21.4 |

The Rust/pgrx extensions are built with their required pgrx versions:
`pg_graphql` and `wrappers` use pgrx 0.19.2; `pg_jsonschema`, `pg_search` and
`pgvectorscale` use pgrx 0.16.1. They are built against the image's own
HPEDB `pg_config`.
`wrappers` is compiled with the upstream release feature set
`pg18,all_fdws` (native and WASM FDWs). `pg_search` uses its upstream default
feature set (`pg18`); its optional `icu` tokenizer is not enabled because
ParadeDB builds ICU 76 from source for it, while this image uses bookworm's
ICU 72.

## Spatial, time-series and graph extensions

| Extension | Source repository | Source pin | Source release | Extension version |
| --- | --- | --- | --- | --- |
| `postgis` | `github.com/postgis/postgis` | `3.5.4` | 3.5.4 | 3.5.4 |
| `postgis_raster` | `github.com/postgis/postgis` | `3.5.4` | 3.5.4 | 3.5.4 |
| `postgis_topology` | `github.com/postgis/postgis` | `3.5.4` | 3.5.4 | 3.5.4 |
| `postgis_sfcgal` | `github.com/postgis/postgis` | `3.5.4` | 3.5.4 | 3.5.4 |
| `address_standardizer` | `github.com/postgis/address_standardizer` | `v3.7.0` | 3.7.0 | 3.7 |
| `address_standardizer_data_us` | `github.com/postgis/address_standardizer` | `v3.7.0` | 3.7.0 | 3.7 |
| `postgis_tiger_geocoder` | `github.com/postgis/postgis_tiger_geocoder` | `2025.2` | 2025.2 | 2025.2 |
| `pgrouting` | `github.com/pgRouting/pgrouting` | `v3.8.0` | 3.8.0 | 3.8.0 |
| `timescaledb` | `github.com/timescale/timescaledb` | `2.32.0` | 2.32.0 | 2.32.0 |
| `age` | `github.com/apache/age` | `PG18/v1.7.0-rc0` | 1.7.0-rc0 | 1.7.0 |
| `pg_sphere` | `github.com/postgrespro/pgsphere` | `1.5.2` | 1.5.2 | 1.5.2 |
| `pointcloud` | `github.com/pgpointcloud/pointcloud` | `v1.2.5` | 1.2.5 | 1.2.5 |

`address_standardizer` is versioned independently from PostGIS core. Its
repository currently publishes only the `v3.7.0` tag, and the extension does
not link against the PostGIS server version, so it remains at 3.7 while the
PostGIS core extensions are pinned to 3.5.4.

## Search, vector and HTTP extensions

| Extension | Source repository | Source pin | Source release | Extension version |
| --- | --- | --- | --- | --- |
| `vector` | `github.com/pgvector/pgvector` | `v0.8.7` | 0.8.7 | 0.8.7 |
| `rum` | `github.com/postgrespro/rum` | `1.3.15` | 1.3.15 | 1.3 |
| `http` | `github.com/pramsey/pgsql-http` | `v1.7.0` | 1.7.0 | 1.7 |

## Operations, auditing and planner extensions

| Extension | Source repository | Source pin | Source release | Extension version |
| --- | --- | --- | --- | --- |
| `pgtap` | `github.com/theory/pgtap` | `v1.3.4` | 1.3.4 | 1.3.4 |
| `pg_repack` | `github.com/reorg/pg_repack` | `ver_1.5.3` | 1.5.3 | 1.5.3 |
| `wal2json` | `github.com/eulerto/wal2json` | `wal2json_2_6` | 2.6 | n/a (logical decoding plugin) |
| `pglogical` | `github.com/2ndQuadrant/pglogical` | `REL2_4_8` | 2.4.8 | 2.4.8 |
| `pg_cron` | `github.com/citusdata/pg_cron` | `v1.6.7` | 1.6.7 | 1.6 |
| `pg_partman` | `github.com/pgpartman/pg_partman` | `v5.5.0` | 5.5.0 | 5.5.0 |
| `pgaudit` | `github.com/pgaudit/pgaudit` | `18.1` | 18.1 | 18.1 |
| `pgauditlogtofile` | `github.com/fmbiete/pgauditlogtofile` | `v1.8.7` | 1.8.7 | 1.8 |
| `credcheck` | `github.com/HexaCluster/credcheck` | `v6.0` | 6.0 | 6.0.0 |
| `pg_hint_plan` | `github.com/ossc-db/pg_hint_plan` | `REL18_1_8_0` | 1.8.0 | 1.8.0 |
| `pg_qualstats` | `github.com/powa-team/pg_qualstats` | `2.1.4` | 2.1.4 | 2.1.4 |
| `pg_stat_kcache` | `github.com/powa-team/pg_stat_kcache` | `REL2_3_2` | 2.3.2 | 2.3.2 |
| `pg_track_settings` | `github.com/rjuju/pg_track_settings` | `2.1.2` | 2.1.2 | 2.1.2 |
| `pg_wait_sampling` | `github.com/postgrespro/pg_wait_sampling` | `v1.1.11` | 1.1.11 | 1.1 |
| `hypopg` | `github.com/hypopg/hypopg` | `1.4.5` | 1.4.5 | 1.4.5 |
| `plpgsql_check` | `github.com/okbob/plpgsql_check` | `v2.8.3` | 2.8.3 | 2.8 |
| `plprofiler` | `github.com/bigsql/plprofiler` | `REL4_2_5` | 4.2.5 | 4.2 |
| `oracle_fdw` | `github.com/laurenz/oracle_fdw` | `ORACLE_FDW_2_9_0` | 2.9.0 | 1.2 |
| `pgagent` | `github.com/pgadmin-org/pgagent` | `pgagent-4.2.3` | 4.2.3 | 4.2 (binary + SQL extension) |

`oracle_fdw` is built only when Oracle Instant Client is downloaded. Set
`INSTALL_ORACLE_CLIENT=false` to skip both the client and `oracle_fdw`.

`pgauditlogtofile` is relinked in the Dockerfile with `-lz -llz4 -lzstd`.
Its Makefile passes those libraries through `PG_CFLAGS`, which does not reach
the shared-library link line against the HPEDB server.

## Extra components built by `build-extras.sh`

These components are built in a separate image layer so the cached extension
phases above stay valid when the list changes. Version pins live at the top of
`build-extras.sh`.

| Component | Source repository | Source pin | Source release | Extension version |
| --- | --- | --- | --- | --- |
| `groonga` (library) | `github.com/groonga/groonga` | `v16.1.5` | 16.1.5 | n/a (pgroonga dependency) |
| `pgroonga` | `github.com/pgroonga/pgroonga` | `4.0.9` | 4.0.9 | 4.0.9 |
| `pgroonga_database` | `github.com/pgroonga/pgroonga` | `4.0.9` | 4.0.9 | 4.0.9 |
| `vectorscale` (pgvectorscale) | `github.com/timescale/pgvectorscale` | `0.9.1` | 0.9.1 | 0.9.1 |
| `pgbackrest` (binary) | `github.com/pgbackrest/pgbackrest` | `release/2.59.1` | 2.59.1 | n/a (backup tool in `bin/`) |

`pgroonga` 4.0.9 builds and installs both `pgroonga.control` and
`pgroonga_database.control`; both expose extension version 4.0.9. Groonga is
built first because PGroonga 4.x requires a newer Groonga than the Debian
bookworm package. `vectorscale` is built with pgrx 0.16.1 and the
`pg18,build_parallel` feature set. The build verifies the pgBackRest binary
version directly because it is not a PostgreSQL extension.

## Source release versus extension version

Some upstream projects version their package/source release separately from the
PostgreSQL `default_version` in the extension control file. For example,
`rum` 1.3.15 installs extension version 1.3, `pg_cron` 1.6.7 installs extension
version 1.6, `pg_wait_sampling` 1.1.11 installs extension version 1.1,
`plpgsql_check` 2.8.3 installs extension version 2.8, `http` 1.7.0 installs
extension version 1.7, and `oracle_fdw` 2.9.0 installs extension version 1.2.
Both values are listed above so the installed extension can be matched against
`pg_available_extensions`.

`pg_net` is tagged `v0.20.5`, but its upstream Makefile still defaults
`EXTVERSION` to 0.20.4. The build forces `EXTVERSION=0.20.5`, so the control
file and SQL script are generated as 0.20.5.

The pgrx-based extensions (`pg_graphql`, `pg_jsonschema`, `wrappers`,
`pg_search` and `pgvectorscale`) use `@CARGO_VERSION@` in their upstream
control templates. The installed version is therefore the crate version from
each Cargo.toml, which matches the source tag listed above.

`wal2json` does not ship a PostgreSQL extension control file; it is loaded
through `wal_level=logical` as a logical decoding output plugin. `pgagent` is
installed both as a standalone scheduler binary and, through
`PG_EXTENSION=ON`, with a `pgagent.control` control file (extension version
4.2). Only `wal2json` is absent from `pg_available_extensions`.

## Excluded extension

`pg_textsearch` is intentionally excluded because it registers the same `bm25`
access method as `pg_search`. `pg_search` is the BM25 provider used by
HighgoBase. `pg_textsearch` remains hidden in the Studio extension list.
