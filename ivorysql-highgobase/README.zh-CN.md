# ivorysql-highgobase

用于 HighgoBase 的独立 IvorySQL 5.6 镜像。该镜像保持上游 `docker_library/5` 构建文件不变，仅在本目录内增加 HighgoBase 兼容层。

该变体有意限定为：

- IvorySQL 5.6（PostgreSQL 18.6 ABI）
- Debian bookworm
- 单机部署（无集群或 Kubernetes 变体）
- 仅使用源码构建的第三方扩展

## 构建

```bash
cd docker_library/ivorysql-highgobase
bash build.sh
```

> 内网/断网构建请使用 `offline/`：先手动执行 `offline/prepare-sources.sh` 生成
> `offline/vendor/`，再执行 `offline/build-base.sh` 构建基础镜像（只下载依赖），最后在断网机上
> 执行 `offline/build.sh`。详见 [offline/README.zh-CN.md](offline/README.zh-CN.md)。

构建会生成本地标签：

```text
ivorysql-highgobase:5.6
ivorysql-highgobase:5.6-bookworm
ivorysql-highgobase:latest
```

首次构建会编译 IvorySQL、PostgreSQL contrib、基于源码的扩展集、Rust/pgrx 扩展、PostGIS、pgRouting、TimescaleDB、AGE、pgAgent，以及 `build-extras.sh` 中的 Groonga、pgroonga、pgvectorscale 和 pgBackRest。该过程网络开销大，耗时可能很长。构建使用 BuildKit 缓存 APT、rustup 和 Cargo 产物。C/C++ 与 Cargo 的并行度默认根据 Docker 守护进程的 CPU 和内存自动选择，也可以在受限或更大的构建机上显式覆盖。

完整的逐层构建流程、BuildKit 缓存和并行度说明见 [BUILD.zh-CN.md](BUILD.zh-CN.md)。英文说明见 [README.md](README.md)。

常用构建选项：

```bash
# 使用中科大 Debian 镜像源。
USE_CHINA_MIRROR=true bash build.sh

# 跳过 Oracle Instant Client，因此不构建 oracle_fdw。
INSTALL_ORACLE_CLIENT=false bash build.sh

# 覆盖自动选择的并行度。
BUILD_JOBS=8 CARGO_BUILD_JOBS=4 bash build.sh

# 为指定平台构建，并保存可部署的镜像 tar。
bash build.sh --platform linux/amd64 --save ../../higobase/standalone-deploy-shell/images/
```

`oracle_fdw` 在构建时需要 Oracle Instant Client SDK，运行时需要客户端库。镜像默认从 Oracle 下载这两部分。当 `INSTALL_ORACLE_CLIENT=true` 时，该下载是必需步骤；如果无法访问 Oracle，请显式禁用，镜像中将不包含 `oracle_fdw`。

## 数据库角色

镜像沿用 HGDB 的双角色初始化模式：先保留 IvorySQL 原生超级用户
`ivorysql`，再创建 HighgoBase 平台使用的兼容超级用户 `postgres`。两个角色
都允许登录并具有超级用户权限，可以在同一个集群中同时使用。

- `IVORYSQL_USER` 控制原生超级用户，默认值由 `IVORYSQL_NATIVE_USER` 提供，本镜像为 `ivorysql`
- `POSTGRES_USER` 控制平台兼容超级用户，默认值为 `postgres`
- 两个角色默认使用同一密码；如需分离密码，可分别设置 `IVORYSQL_PASSWORD` 和 `POSTGRES_PASSWORD`
- 容器运行 PostgreSQL 进程的 Linux 用户仍是 `ivorysql`；`postgres` 是数据库角色，不是额外的 OS 用户

不要用 `POSTGRES_USER=ivorysql` 来代替原生用户。新逻辑不会再把 `POSTGRES_USER`
映射为初始化用户，`ivorysql` 和 `postgres` 会并存。
即使旧部署仍设置 `POSTGRES_USER=ivorysql`，入口脚本也会保留原生 `ivorysql`，
并补建 `postgres` 兼容角色。

首次初始化后可以这样验证：

```sql
SELECT rolname, rolsuper, rolcanlogin
FROM pg_roles
WHERE rolname IN ('ivorysql', 'postgres')
ORDER BY rolname;
```

已有的数据目录不会重新执行 `initdb`，因此升级镜像后需要一次性创建缺少的角色：

```sql
CREATE ROLE postgres LOGIN SUPERUSER PASSWORD '与 IVORYSQL_PASSWORD 相同';
```

## 源码版本固定与扩展版本

所有第三方扩展均从源码编译。构建过程不会安装 `postgresql-18-*` PGDG 包、Supabase `.deb` 文件或 ParadeDB `.deb` 文件。

- 机器可读的固定版本：`extensions.env`；附加组件固定版本位于 `build-extras.sh` 顶部
- 便于阅读的版本表：[EXTENSIONS.md](EXTENSIONS.md)
- 构建实现：`build-extensions.sh`（核心扩展）与 `build-extras.sh`（Groonga、pgroonga、pgvectorscale、pgBackRest）

Supabase 扩展清单的逐项覆盖情况与版本对照见 [SUPABASE-EXTENSIONS.zh-CN.md](SUPABASE-EXTENSIONS.zh-CN.md)。

主要源码版本固定包括 PostGIS 3.7.0、pgRouting 4.0.2、TimescaleDB 2.32.0、Apache AGE 1.8.0-rc0（`PG18` 分支标签）、pg_search 0.21.4、pg_graphql 1.6.3、wrappers 0.6.4、pgmq 1.13.2、pg_hashids（固定提交 `cd0e1b31`）和 pg_cron 1.6.8（扩展版本 1.6）；附加组件包括 Groonga 16.1.5、PGroonga 4.1.0、pgvectorscale 0.9.1 和 pgBackRest 2.60.1。`EXTENSIONS.md` 列出了每个插件的源码发布版本和安装后的 PostgreSQL 扩展版本。

Rust 扩展使用与上游发布产物相同的特性：`wrappers` 使用 `all_fdws` 构建（原生和 WASM FDW）；`pg_search` 保留上游默认特性集，因此不构建可选的 ICU 分词器。

`pg_textsearch` 被有意排除，因为它与 `pg_search` 注册相同的 `bm25` 访问方法。

## 使用 standalone-deploy-shell 部署

```bash
cd ../../higobase/standalone-deploy-shell
mkdir -p images
docker save ivorysql-highgobase:5.6 -o images/ivorysql-highgobase-5.6.tar
./deploy.sh --db ivorysql
```

`deploy.sh` 会在启动整套服务前加载所有 `images/*.tar` 文件。HighgoBase 的 compose 文件默认使用 `ivorysql-highgobase:5.6`；如有需要，可在 `docker/.env` 中通过 `IVORYSQL_IMAGE` 覆盖。

## 包含的扩展

镜像包含 HighgoBase 使用的、源码构建的 PostgreSQL 18 扩展集：

- Supabase：`pg_graphql`、`pg_net`、`pgsodium`、`supabase_vault`、`pg_jsonschema`、`wrappers`、`index_advisor`、`pgjwt`、`pg_hashids`
- 队列与调度：`pgmq`、`pg_cron`、`pg_partman`；`pgagent` 二进制及 SQL 扩展
- 搜索与向量：`pg_search`、`vector`、`vectorscale`（pgvectorscale DiskANN）、`pgroonga`、`pgroonga_database`、`pg_trgm`、`rum`
- 空间与分析：`postgis`、`address_standardizer`、`address_standardizer_data_us`、`postgis_raster`、`postgis_topology`、`postgis_sfcgal`、`postgis_tiger_geocoder`、`pgrouting`、`timescaledb`、`age`
- 语言运行时：`plperl`、`plperlu`、`plpython3u`、`pltcl`、`pltclu`、`gb18030_2022`
- 运维：`pgaudit`、`pgauditlogtofile`、`credcheck`、`pg_hint_plan`、`pg_wait_sampling`、`pg_track_settings`、`pg_repack`、`hypopg`、`plpgsql_check`、`pgtap`、`oracle_fdw`、`http`，以及 `wal2json` 逻辑解码输出插件

镜像还包含运维工具：`pgbackrest`（基于 IvorySQL libpq 从源码构建；Debian 包对 PostgreSQL 18 过旧）、`sshd`/`ssh`（openssh-server/openssh-client），以及 Tcl 运行时和 `tcl-dev` 头文件。

没有可用的 PostgreSQL 18 构建，或仅适用于 HGDB 的扩展，仍会在 HighgoBase 的 Studio 扩展列表中隐藏。

## 验证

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

`SHOW ivorysql.database_mode` 应返回 `pg`。
