# Supabase 扩展覆盖报告

相关文档：[镜像说明](README.zh-CN.md)、[构建说明](BUILD.zh-CN.md)、[扩展版本表](EXTENSIONS.md)、[English README](README.md)。

## 结论

- 基准清单：用户提供的 Supabase 扩展快照，按扩展名逐项统计共 64 个。
- `ivorysql-highgobase` 当前包含 63 个，未包含 1 个，覆盖率 63/64（98.4%）。
- 未包含的是 `pg_hashids`。
- 清单中与 Supabase 技术栈直接相关的扩展均已包含，包括 `pg_net`、`pg_graphql`、`pg_jsonschema`、`pgsodium`、`wrappers`、`index_advisor`、`pgjwt`、`vector` 和 `pgmq`。
- PGroonga 快照版本为 3.2.5，镜像已升级到 4.1.0，并通过同一源码包同时提供 `pgroonga` 和 `pgroonga_database`；PGroonga 4.0.4 起正式支持 PostgreSQL 18。
- `pg_hashids` 是轻量纯 C 扩展，需要在 PG18 上重新编译并验证。
- 镜像还额外包含清单中未单列的 Supabase Vault（`supabase_vault`）、BM25 搜索扩展 `pg_search` 和向量索引扩展 `vectorscale`。

## 判定口径

- 镜像基线：IvorySQL 5.6，对应 PostgreSQL 18.6 ABI。
- PostgreSQL 标准 contrib：由 `5/bookworm/Dockerfile` 中的 `make -C contrib` 和 `make -C contrib install` 构建。
- 核心第三方扩展：由 `build-extensions.sh` 从 `extensions.env` 固定的源码标签或提交编译。
- 附加组件：由 `build-extras.sh` 从脚本顶部的固定版本编译，包括 Groonga、PGroonga、pgvectorscale 和 pgBackRest。
- 构建入口：`build.sh` 自动选择 C/C++ 与 Cargo 并行度，并启用 BuildKit 缓存 APT、rustup 与 Cargo 产物。
- “镜像源码版本”指上游标签或源码发布版本；“安装版本”指扩展 control 文件中的 `default_version`，即 `pg_available_extensions.default_version` 显示的值。两者可能不同。
- 版本核对以 IvorySQL 5.6 源码中的 contrib control 文件、`extensions.env`、`build-extras.sh`、`EXTENSIONS.md` 和上游项目 control 文件为依据。

## 未包含的扩展（1 个）

| 扩展 | Supabase 快照版本 | 未包含原因 | 是否可以支持 |
| --- | --- | --- | --- |
| `pg_hashids` | 1.3.0-cd0e1b31d52b394a0df64079406a14a4f7387cd6 | 不在 `extensions.env`、`build-extensions.sh` 或 `build-extras.sh` 的固定构建集中。它是纯 C 的 PGXS 扩展，没有外部服务依赖，但上游 README 只声明测试过 PostgreSQL 9.5/9.6，当前没有 PG18 的官方兼容性声明。 | 大概率可以。需要固定源码提交、增加 PGXS 构建、针对 PG18 编译并执行回归测试。扩展 control 文件的 `default_version` 为 1.3。 |

### 能否全部支持

可以。当前只缺 `pg_hashids`：

- `pg_hashids` 没有明显的架构障碍，但必须实际验证 PG18 编译和运行行为。
- PGroonga 已包含在镜像中，版本为 4.1.0，使用独立的 `pgroonga` 索引访问方法，不与 `pg_search` 冲突，可以和 `pg_search` 共存。
- `pg_hashids` 不注册索引访问方法，也不依赖后台进程，同样不会与现有扩展冲突。
- 快照之外还有 `pg_textsearch`，镜像有意未包含它，因为它与 `pg_search` 注册相同的 `bm25` 访问方法。该扩展不在本次 64 项 Supabase 快照中。

## 已包含的扩展

以下 63 个扩展均可在镜像的 `pg_available_extensions` 中查到。除特别说明外，“更高”表示镜像中的上游源码版本高于 Supabase 快照版本。

### Supabase 技术栈相关扩展（9 个）

| 扩展 | Supabase 快照版本 | 镜像源码版本 | 安装版本 | 版本关系 |
| --- | --- | --- | --- | --- |
| `pg_net` | 0.20.3 | 0.20.5 | 0.20.5 | 更高 |
| `pgmq` | 1.5.1 | 1.13.2 | 1.13.2 | 更高 |
| `pg_jsonschema` | 0.3.3 | 0.3.4 | 0.3.4 | 更高 |
| `vector` | 0.8.2 | 0.8.7 | 0.8.7 | 更高 |
| `pg_graphql` | 1.6.1 | 1.6.3 | 1.6.3 | 更高 |
| `pgsodium` | 3.1.8 | 3.1.11 | 3.1.11 | 更高 |
| `wrappers` | 0.6.2 | 0.6.4 | 0.6.4 | 更高 |
| `index_advisor` | 0.2.0 | 0.2.1 | 0.2.1 | 更高 |
| `pgjwt` | 0.2.0（已弃用） | 0.2.0 | 0.2.0 | 相同 |

### 调度、搜索与 HTTP（6 个）

| 扩展 | Supabase 快照版本 | 镜像源码版本 | 安装版本 | 版本关系 |
| --- | --- | --- | --- | --- |
| `pg_partman` | 5.3.1 | 5.5.1 | 5.5.1 | 更高 |
| `pg_cron` | 1.6.4 | 1.6.8 | 1.6 | 源码更高；上游扩展版本号沿用 1.6 |
| `rum` | 1.3 | 1.3.15 | 1.3 | 源码更高；上游扩展版本号沿用 1.3 |
| `http` | 1.6 | 1.7.2 | 1.7 | 源码更高；上游扩展版本号为 1.7 |
| `pgroonga` | 3.2.5 | 4.1.0 | 4.1.0 | 更高；4.0.4 起支持 PostgreSQL 18 |
| `pgroonga_database` | 3.2.5 | 4.1.0 | 4.1.0 | 更高；与 `pgroonga` 同源同版本 |

### 空间与路径规划（8 个）

| 扩展 | Supabase 快照版本 | 镜像源码版本 | 安装版本 | 版本关系 |
| --- | --- | --- | --- | --- |
| `postgis` | 3.3.7 | 3.7.0 | 3.7.0 | 更高 |
| `postgis_raster` | 3.3.7 | 3.7.0 | 3.7.0 | 更高 |
| `postgis_topology` | 3.3.7 | 3.7.0 | 3.7.0 | 更高 |
| `postgis_sfcgal` | 3.3.7 | 3.7.0 | 3.7.0 | 更高 |
| `address_standardizer` | 3.3.7 | 3.7.0 | 3.7 | 更高；安装版本为上游 3.7 |
| `address_standardizer_data_us` | 3.3.7 | 3.7.0 | 3.7 | 更高；安装版本为上游 3.7 |
| `postgis_tiger_geocoder` | 3.3.7 | 2025.2 | 2025.2 | 新版采用独立的年份版本号 |
| `pgrouting` | 3.4.1 | 4.0.2 | 4.0.2 | 更高 |

### 运维、测试与规划器（5 个）

| 扩展 | Supabase 快照版本 | 镜像源码版本 | 安装版本 | 版本关系 |
| --- | --- | --- | --- | --- |
| `plpgsql_check` | 2.8 | 2.10.16 | 2.10 | 源码更高；安装版本为上游 2.10 |
| `pgaudit` | 17.1 | 18.1 | 18.1 | 更高 |
| `hypopg` | 1.4.1 | 1.4.5 | 1.4.5 | 更高 |
| `pgtap` | 1.3.3 | 1.3.4 | 1.3.4 | 更高 |
| `pg_repack` | 1.5.2 | 1.5.3 | 1.5.3 | 更高 |

### PostgreSQL 标准 contrib（35 个）

这 35 个扩展由 IvorySQL 5.6 自带的 PostgreSQL 18.6 contrib 源码构建，因此“镜像源码版本”和“安装版本”相同。

| 扩展 | Supabase 快照版本 | 镜像版本 | 版本关系 |
| --- | --- | --- | --- |
| `autoinc` | 1.0 | 1.0 | 相同 |
| `bloom` | 1.0 | 1.0 | 相同 |
| `btree_gin` | 1.3 | 1.3 | 相同 |
| `btree_gist` | 1.7 | 1.8 | 更高 |
| `citext` | 1.6 | 1.8 | 更高 |
| `cube` | 1.5 | 1.5 | 相同 |
| `dblink` | 1.2 | 1.2 | 相同 |
| `dict_int` | 1.0 | 1.0 | 相同 |
| `dict_xsyn` | 1.0 | 1.0 | 相同 |
| `earthdistance` | 1.2 | 1.2 | 相同 |
| `fuzzystrmatch` | 1.2 | 1.2 | 相同 |
| `hstore` | 1.8 | 1.8 | 相同 |
| `insert_username` | 1.0 | 1.0 | 相同 |
| `intarray` | 1.5 | 1.5 | 相同 |
| `isn` | 1.2 | 1.3 | 更高 |
| `ltree` | 1.3 | 1.3 | 相同 |
| `moddatetime` | 1.0 | 1.0 | 相同 |
| `pg_prewarm` | 1.2 | 1.2 | 相同 |
| `pg_stat_statements` | 1.11 | 1.12 | 更高 |
| `pg_trgm` | 1.6 | 1.6 | 相同 |
| `pg_walinspect` | 1.1 | 1.1 | 相同 |
| `pgcrypto` | 1.3 | 1.4 | 更高 |
| `pgrowlocks` | 1.2 | 1.2 | 相同 |
| `pgstattuple` | 1.5 | 1.5 | 相同 |
| `plpgsql` | 1.0 | 1.0 | 相同 |
| `postgres_fdw` | 1.1 | 1.2 | 更高 |
| `refint` | 1.0 | 1.0 | 相同 |
| `seg` | 1.4 | 1.4 | 相同 |
| `sslinfo` | 1.2 | 1.2 | 相同 |
| `tablefunc` | 1.0 | 1.0 | 相同 |
| `tcn` | 1.0 | 1.0 | 相同 |
| `tsm_system_rows` | 1.0 | 1.0 | 相同 |
| `tsm_system_time` | 1.0 | 1.0 | 相同 |
| `unaccent` | 1.1 | 1.1 | 相同 |
| `uuid-ossp` | 1.1 | 1.1 | 相同 |

## 镜像额外包含的扩展

以下扩展不在用户提供的 Supabase 64 项快照中，但镜像已经包含，便于判断镜像能力边界。

| 扩展 | 镜像源码版本 | 安装版本 | 说明 |
| --- | --- | --- | --- |
| `supabase_vault` | 0.3.2 | 0.3.2 | 快照只在 pgsodium 描述中提到 Supabase Vault，未单列 |
| `pg_search` | 0.21.4 | 0.21.4 | ParadeDB BM25 搜索扩展 |
| `vectorscale` | 0.9.1 | 0.9.1 | pgvectorscale DiskANN 向量索引扩展 |
| `timescaledb` | 2.32.0 | 2.32.0 | 时序数据库扩展 |
| `age` | 1.8.0-rc0 | 1.8.0 | Apache AGE 图数据库扩展 |
| `pg_sphere` | 1.5.2 | 1.5.2 | 球面几何类型与函数 |
| `pointcloud` | 1.2.5 | 1.2.5 | 点云数据类型 |
| `oracle_fdw` | 2.9.0 | 1.2 | Oracle 外部数据包装器；构建时需要 Oracle Instant Client |
| `pgagent` | 4.2.3 | 4.2 | 调度器二进制及 SQL 扩展 |
| `pglogical` | 2.4.8 | 2.4.8 | 逻辑复制扩展 |
| `credcheck` | 6.0 | 6.0.0 | 密码和凭据策略检查 |
| `pg_hint_plan` | 1.8.1 | 1.8.1 | 执行计划提示 |
| `pg_qualstats` | 2.1.4 | 2.1.4 | 谓词统计 |
| `pg_stat_kcache` | 2.3.2 | 2.3.2 | 内核级统计 |
| `pg_track_settings` | 2.1.2 | 2.1.2 | 参数变更跟踪 |
| `pg_wait_sampling` | 1.1.11 | 1.1 | 等待事件采样 |
| `plprofiler` | 4.2.5 | 4.2 | PL/pgSQL 性能分析 |
| `pgauditlogtofile` | 1.8.7 | 1.8 | pgaudit 日志落盘 |
| `wal2json` | 2.7 | 不适用 | 逻辑解码输出插件，不通过 `CREATE EXTENSION` 安装 |
| `plperl`、`plperlu`、`plpython3u`、`pltcl`、`pltclu` | IvorySQL 5.6 | 1.0 | 过程语言扩展 |

## 版本说明

- `pg_cron` 1.6.8、`rum` 1.3.15、`http` 1.7.2 和 `plpgsql_check` 2.10.16 是镜像中的源码发布版本；它们在 control 文件中分别声明 `1.6`、`1.3`、`1.7` 和 `2.10`，这是上游的版本号设计，不代表镜像版本低于 Supabase 快照。
- `pg_net` 上游 Makefile 默认生成 0.20.4，但镜像构建显式传入 `EXTVERSION=0.20.5`，因此安装版本是 0.20.5。
- `pg_graphql`、`pg_jsonschema`、`wrappers`、`pg_search` 和 `vectorscale` 的安装版本来自各自 Cargo.toml 中的 crate 版本，与源码标签一致。
- `pgroonga` 和 `pgroonga_database` 由 PGroonga 4.1.0 同一次构建安装，两个 control 文件均声明 `default_version` 为 4.1.0。
- `postgis_tiger_geocoder` 使用独立的年份版本号 2025.2，与 PostGIS 的 3.7.0 不是同一条版本序列。

## 补装建议

如果要求与 Supabase 快照做到“扩展名 100% 覆盖”，当前只剩 `pg_hashids` 一项：

1. 在 `extensions.env` 中固定 `PG_HASHIDS_REF=cd0e1b31d52b394a0df64079406a14a4f7387cd6`。
2. 在 `build-extensions.sh` 中增加 PGXS 构建步骤，安装 `pg_hashids`，预期扩展版本为 1.3。
3. 重新构建镜像，并在 PG18 上执行 `CREATE EXTENSION`、基本函数调用和回归测试。
4. 不要把 `pg_textsearch` 和 `pg_search` 同时加入镜像；两者都注册 `bm25` 访问方法，会发生冲突。

## 验证方法

在运行中的镜像内查询未包含的 1 个扩展，正常情况下应返回 0 行：

```sql
SELECT name, default_version, installed_version
FROM pg_available_extensions
WHERE name IN ('pg_hashids')
ORDER BY name;
```

查询已包含扩展的版本：

```sql
SELECT name, default_version, installed_version
FROM pg_available_extensions
WHERE name IN (
  'pg_net', 'pgmq', 'pg_jsonschema', 'vector', 'pg_graphql',
  'pgsodium', 'wrappers', 'index_advisor', 'pgjwt',
  'postgis', 'pgrouting', 'pg_cron', 'plpgsql_check',
  'pgroonga', 'pgroonga_database', 'vectorscale'
)
ORDER BY name;
```

检查 pgBackRest 二进制版本：

```bash
docker exec -it -u ivorysql ivorysql-build-test pgbackrest version
```

## 依据

- `extensions.env`：核心第三方扩展的源码版本固定。
- `build-extras.sh`：Groonga、PGroonga、pgvectorscale 和 pgBackRest 的版本固定与构建流程。
- `EXTENSIONS.md`：源码仓库、源码版本和安装版本的对照表。
- `build.sh`：构建入口，负责自动并行度、BuildKit 构建和镜像参数传递。
- `build-extensions.sh`：核心扩展的克隆、编译和 `check_control` 校验流程。
- `5/bookworm/Dockerfile`：IvorySQL 5.6 源码构建及 `make -C contrib install`。
- IvorySQL `IvorySQL_5.6` 源码中的 contrib `.control` 文件：用于核对标准 contrib 的实际 `default_version`。
- PGroonga 4.0.4 发布说明（正式加入 PostgreSQL 18 支持）：https://github.com/pgroonga/pgroonga/releases/tag/4.0.4
- PGroonga 4.1.0 源码标签（当前镜像固定版本，包含 `pgroonga` 和 `pgroonga_database`）：https://github.com/pgroonga/pgroonga/tree/4.1.0
- `pg_hashids` 快照提交 `cd0e1b31d52b394a0df64079406a14a4f7387cd6` 的 control 文件声明 `default_version = '1.3'`。

本报告依据源码固定版本、构建脚本和上游 control 文件整理，未在运行中的镜像上逐项执行 `CREATE EXTENSION`。`pg_hashids` 的 PostgreSQL 18 兼容性仍需实际编译和回归测试确认。
