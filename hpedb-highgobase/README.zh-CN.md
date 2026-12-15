# hpedb-highgobase

用于 HighgoBase 的独立 HPEDB 1.0.4 镜像。HPEDB 1.0.4 基于 IvorySQL 5.7，内核为 PostgreSQL 18.7。镜像从 HPEDB 1.0.4 源码包 `hpedb.tar` 构建，并保持上游 `docker_library/5` 构建文件不变。

该变体有意限定为：

- HPEDB 1.0.4（IvorySQL 5.7 / PostgreSQL 18.7 ABI）
- Debian bookworm
- 单机基础镜像；`patroni/` 另提供可选的 Patroni 高可用层
- 仅使用源码构建的第三方扩展
- 与 `ivorysql-highgobase` 相同的第三方扩展及版本固定

## 构建

```bash
cd docker_library/hpedb-highgobase
bash build.sh
```

> 内网/断网构建请使用 `offline/`：先手动执行 `offline/prepare-sources.sh` 生成
> `offline/vendor/`，再执行 `offline/build-base.sh` 构建基础镜像（只下载依赖），最后在断网机上
> 执行 `offline/build.sh`。详见 [offline/README.zh-CN.md](offline/README.zh-CN.md)。

默认按顺序查找仓库目录、当前目录、`/d/IvorySQL`、`/mnt/d/IvorySQL`、`$HOME/IvorySQL`、`/data/IvorySQL`、`/opt/IvorySQL` 和 `/tmp` 下的 `hpedb.tar` 并校验 SHA-256；其他路径可用 `HPEDB_TAR` 或 `--source-tar` 指定。

构建会生成本地标签：

```text
hpedb-highgobase:1.0.4
hpedb-highgobase:1.0.4-bookworm
hpedb-highgobase:latest
```

首次构建会编译 HPEDB、PostgreSQL contrib、基于源码的扩展集、Rust/pgrx 扩展、PostGIS、pgRouting、TimescaleDB、AGE、pgAgent，以及 `build-extras.sh` 中的 Groonga、pgroonga、pgvectorscale 和 pgBackRest。该过程网络开销大，耗时可能很长。构建使用 BuildKit 缓存 APT、rustup 和 Cargo 产物。C/C++ 与 Cargo 的并行度默认根据 Docker 守护进程的 CPU 和内存自动选择，也可以在受限或更大的构建机上显式覆盖。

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

# 使用其他 HPEDB 源码包。
bash build.sh --source-tar /path/to/hpedb.tar
```

`oracle_fdw` 在构建时需要 Oracle Instant Client SDK，运行时需要客户端库。镜像默认从 Oracle 下载这两部分。当 `INSTALL_ORACLE_CLIENT=true` 时，该下载是必需步骤；如果无法访问 Oracle，请显式禁用，镜像中将不包含 `oracle_fdw`。

## 数据库角色

镜像沿用 HighgoBase 的双角色初始化模式：先保留 HPEDB/IvorySQL 原生超级用户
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

已有的数据目录不会重新执行 `initdb`。旧 HPEDB 镜像可能只初始化了 `postgres`
或 `highgo`，升级后需要先补建原生角色 `ivorysql`：

```sql
CREATE ROLE ivorysql LOGIN SUPERUSER PASSWORD '与 postgres 用户密码相同';
```

如果数据目录中已经有 `ivorysql`，则只需补建平台角色：

```sql
CREATE ROLE postgres LOGIN SUPERUSER PASSWORD '与原生超级用户密码相同';
```

## Patroni 高可用镜像

`patroni/` 在单机镜像之上叠加 Patroni 4.1.5，配置生成与启动逻辑与 `ivorysql-highgobase/patroni` 完全一致。

```bash
cd docker_library/hpedb-highgobase
bash build.sh
cd patroni
DOCKER_BUILDKIT=1 docker build -t hpedb-highgobase-ha:1.0.4 .
```

该镜像默认基于 `hpedb-highgobase:1.0.4`；如需指向本地或仓库中的其他同版本镜像，可传入 `--build-arg BASE_IMAGE=<镜像>`。

| 环境变量 | 说明 |
| --- | --- |
| `IVORYSQL_PASSWORD`（或 `PATRONI_SUPERUSER_PASSWORD`） | 必填。超级用户密码，同时用于生成 `patroni.yml` 中的副本和 rewind 凭据 |
| `ETCD_HOSTS`（或 `PATRONI_ETCD3_HOSTS`） | etcd3 DCS 地址；使用 Kubernetes DCS 时改为 `PATRONI_KUBERNETES_LABELS` |
| `PATRONI_SCOPE` | 集群名，默认 `ivorysql` |
| `PATRONI_NAME` | 节点名，默认取容器 `HOSTNAME` |
| `IVORYSQL_DB_MODE` | `pg`（默认）或 `oracle` |
| `PATRONI_RESTAPI_LISTEN` | REST API 监听地址，默认 `0.0.0.0:8008` |

启动时会在 `/var/local/ivorysql/ivorysql-5/patroni/patroni.yml` 生成配置，既支持 etcd3，也支持 Kubernetes DCS。镜像暴露 `5432`、`5866`、`1521` 和 `8008`。

```bash
docker run -d --name hpedb-ha \
  -e IVORYSQL_PASSWORD='ChangeMe_123' \
  -e ETCD_HOSTS='etcd:2379' \
  -e PATRONI_NAME=hpedb-node1 \
  -p 5432:5432 -p 8008:8008 \
  hpedb-highgobase-ha:1.0.4
```

`patroni.yml` 中 `shared_preload_libraries` 的默认值与单机镜像一致；可用 `IVORYSQL_SHARED_PRELOAD_LIBRARIES` 覆盖。

## 源码版本固定与扩展版本

所有第三方扩展均从源码编译。构建过程不会安装 `postgresql-18-*` PGDG 包、Supabase `.deb` 文件或 ParadeDB `.deb` 文件。

HPEDB 使用 `--with-olicense`，链接源码包内自带的许可库（`dep/license/x86_64`），因此镜像同时包含 `hg_misc` contrib 模块和 `olicchk` 工具。许可库以静态方式链接，运行时不依赖额外的动态库。

HPEDB 启动时读取 `<prefix>/license/olicense.dat`，没有有效许可文件就无法初始化或启动。按文档约定把许可文件只读外挂为 `license.dat`，入口脚本会自动复制成 HPEDB 需要的文件名：

```bash
docker run -d --name hpedb \
  -v /path/to/license.dat:/var/local/ivorysql/ivorysql-5/license/license.dat:ro \
  hpedb-highgobase:1.0.4
```

也可以直接挂载 `...:/var/local/ivorysql/ivorysql-5/license/olicense.dat:ro`，此时复制步骤为空操作。

`olicchk -f /path/to/license.dat` 可打印许可文件中的授权信息，`olicchk --version` 输出 `olicchk DB V1.0.0`。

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
docker save hpedb-highgobase:1.0.4 -o images/hpedb-highgobase-1.0.4.tar
./deploy.sh --db ivorysql
```

`deploy.sh` 会在启动整套服务前加载所有 `images/*.tar` 文件。若要通过现有 HighgoBase compose 使用本镜像，可在 `docker/.env` 中通过 `IVORYSQL_IMAGE=hpedb-highgobase:1.0.4` 覆盖默认镜像。

## 包含的扩展

镜像包含 HighgoBase 使用的、源码构建的 PostgreSQL 18 扩展集：

- Supabase：`pg_graphql`、`pg_net`、`pgsodium`、`supabase_vault`、`pg_jsonschema`、`wrappers`、`index_advisor`、`pgjwt`、`pg_hashids`
- 队列与调度：`pgmq`、`pg_cron`、`pg_partman`；`pgagent` 二进制及 SQL 扩展
- 搜索与向量：`pg_search`、`vector`、`vectorscale`（pgvectorscale DiskANN）、`pgroonga`、`pgroonga_database`、`pg_trgm`、`rum`
- 空间与分析：`postgis`、`address_standardizer`、`address_standardizer_data_us`、`postgis_raster`、`postgis_topology`、`postgis_sfcgal`、`postgis_tiger_geocoder`、`pgrouting`、`timescaledb`、`age`、`pg_sphere`、`pointcloud`
- HPEDB 内置扩展：`ivorysql_ora`、`ora_btree_gin`、`ora_btree_gist`、`gb18030_2022`、`plpgsql`，以及完整的 HPEDB contrib 集
- 语言运行时：`plperl`、`plperlu`、`plpython3u`、`pltcl`、`pltclu`
- 运维：`pgaudit`、`pgauditlogtofile`、`credcheck`、`pg_hint_plan`、`pg_stat_kcache`、`pg_wait_sampling`、`pg_qualstats`、`pg_track_settings`、`pglogical`、`pg_repack`、`hypopg`、`plpgsql_check`、`pgtap`、`oracle_fdw`、`http`，以及 `wal2json` 逻辑解码输出插件

[EXTENSIONS.md](EXTENSIONS.md) 是完整清单：列出 59 个 HPEDB 自带且有 control 文件的扩展、无 control 文件的可加载模块，以及所有第三方扩展的源码固定版本和安装版本。

镜像还包含运维工具：`pgbackrest`（基于 HPEDB libpq 从源码构建；Debian 包对 PostgreSQL 18 过旧）、`sshd`/`ssh`（openssh-server/openssh-client），以及 Tcl 运行时和 `tcl-dev` 头文件。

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
