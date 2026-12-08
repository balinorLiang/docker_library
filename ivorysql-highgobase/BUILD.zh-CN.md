# ivorysql-highgobase 镜像构建说明

本文说明 `ivorysql-highgobase` 的 Docker 构建流程、各阶段产物，以及 Linux、WSL、Windows PowerShell 下的构建方法。

## 1. 镜像定位

`ivorysql-highgobase` 是面向 HighgoBase 单机部署的 IvorySQL 镜像，当前限定为：

- IvorySQL 5.6，对应 PostgreSQL 18.6 ABI
- Debian bookworm
- PostgreSQL 模式（`--dbmode=pg`）
- 单机运行，不包含集群或 Kubernetes 编排
- 第三方扩展全部从固定源码版本编译，不安装 PGDG、Supabase 或 ParadeDB 的二进制扩展包

`build.sh` 默认生成以下标签：

```text
ivorysql-highgobase:5.6
ivorysql-highgobase:5.6-bookworm
ivorysql-highgobase:latest
```

## 2. 构建文件及职责

| 文件 | 作用 |
| --- | --- |
| `5/bookworm/Dockerfile` | 两阶段构建：`builder` 负责编译，最终阶段只保留运行时文件 |
| `build.sh` | 构建入口，封装 `docker build`、标签、平台和镜像导出参数 |
| `build-extensions.sh` | 从源码编译核心第三方扩展并校验版本 |
| `build-extras.sh` | 单独编译 Groonga、pgroonga、pgvectorscale 和 pgBackRest 等附加组件 |
| `extensions.env` | 扩展源码版本、提交号及扩展版本固定值 |
| `EXTENSIONS.md` | 核心扩展及附加组件的源码版本与安装版本对照表 |
| `5/bookworm/docker-entrypoint.sh` | 容器启动、初始化、`shared_preload_libraries` 配置 |
| `5/bookworm/docker-ensure-initdb.sh` | 数据目录初始化保护脚本 |

## 3. 总体构建链路

```text
构建上下文 ivorysql-highgobase/
        |
        +--> builder: debian:bookworm-slim
        |      |
        |      +--> 安装编译工具、Rust 工具链
        |      +--> 下载并编译 IvorySQL 5.6 + contrib
        |      +--> 可选下载 Oracle Instant Client
        |      +--> 执行 build-extensions.sh 编译核心扩展
        |      +--> 重链接 pgauditlogtofile
        |      +--> 执行 build-extras.sh 编译 Groonga/pgroonga、pgvectorscale、pgBackRest
        |      +--> 生成 pgsodium 密钥脚本
        |      +--> 收集运行时动态库和 PROJ/GDAL 数据
        |
        +--> runtime: debian:bookworm-slim
               |
               +--> 复制 IvorySQL、扩展、运行库、Oracle Client、gosu、pgagent、pgBackRest
               +--> 安装最小运行时依赖
               +--> 配置入口脚本、数据目录、端口和默认命令
```

最终镜像不包含源码目录和编译器；除 Tcl 开发头文件外，大部分 `-dev` 开发包不会进入运行镜像。

## 4. 构建参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `IVORY_VERSION` | `5.6` | IvorySQL 源码版本；当前仅支持 5.6 |
| `USE_CHINA_MIRROR` | `false` | 为 `true` 时将 Debian APT 源替换为中科大镜像 |
| `BUILD_JOBS` | `auto` | `build.sh` 根据 Docker 的 CPU 和内存自动选择；直接 `docker build` 时为 2 |
| `CARGO_BUILD_JOBS` | `auto` | 同上，用于 Rust/Cargo 并行任务 |
| `RUST_VERSION` | `1.97.1` | 通过 rustup 安装的 Rust 版本 |
| `RUSTUP_DIST_SERVER` | `https://static.rust-lang.org` | rustup 工具链下载地址 |
| `RUSTUP_UPDATE_ROOT` | `https://static.rust-lang.org/rustup` | rustup 更新地址 |
| `PGRX_019_VERSION` | `0.19.2` | `pg_graphql`、`wrappers` 使用的 `cargo-pgrx` 版本；`build.sh` 从 `extensions.env` 读取 |
| `PGRX_016_VERSION` | `0.16.1` | `pg_jsonschema`、`pg_search`、`pgvectorscale` 使用的 `cargo-pgrx` 版本；`build.sh` 从 `extensions.env` 读取 |
| `INSTALL_ORACLE_CLIENT` | `true` | 是否下载 Oracle Instant Client 并编译 `oracle_fdw` |

注意：

- `USE_CHINA_MIRROR` 只替换 Debian APT 源，不会代理 GitHub、Oracle、crates.io 或 rustup。
- `build.sh` 会读取 Docker 守护进程的 `NCPU` 和 `MemTotal`，为 C/C++ 与 Cargo 选择较保守的并行度；显式设置 `BUILD_JOBS`、`CARGO_BUILD_JOBS` 会覆盖自动值。
- 当 `INSTALL_ORACLE_CLIENT=false` 时，镜像不包含 Oracle Instant Client 和 `oracle_fdw`，其余扩展不受影响。
- pgrx 版本由 `build.sh` 从 `extensions.env` 读取并通过 build arg 传入，不需要手工维护。

## 5. Dockerfile 构建过程

### 5.1 第一阶段：`builder`

基础镜像为 `debian:bookworm-slim`。

#### 5.1.1 准备 APT 与编译环境

Dockerfile 先按需替换 Debian APT 镜像，然后安装编译 IvorySQL 和第三方扩展所需的工具，主要包括：

- 编译工具：`build-essential`、`autoconf`、`automake`、`cmake`、`ninja-build`、`clang`、`llvm-dev`
- 解析器和构建辅助：`bison`、`flex`、`gawk`、`m4`、`pkg-config`、`libtool`
- 数据库及语言依赖：Tcl、Python、Perl、ICU、OpenSSL、LDAP、PAM、Kerberos、readline、libedit
- 空间扩展依赖：GEOS、PROJ、GDAL、GeoTIFF、SFCGAL、CGAL、protobuf-c
- 其他运行库开发包：cURL、XML、XSLT、zstd、lz4、snappy、sodium、uuid、boost 等

APT 包缓存和索引通过 BuildKit cache mount 复用，不会写入最终镜像层。附加组件阶段还会单独安装 `libbz2-dev`、`libmsgpack-dev`、`libssh2-1-dev`、`libunistring-dev`、`libxxhash-dev` 和 `meson`，供 Groonga、pgroonga 与 pgBackRest 使用。

#### 5.1.2 安装 Rust 工具链

通过 rustup 安装指定版本的 Rust，使用 `minimal` profile，仅安装编译 pgrx 扩展所需的 `rustc` 和 `cargo`。

#### 5.1.3 创建用户和目录

创建 UID/GID 均为 1000 的 `ivorysql` 用户，并准备：

- `/var/local/ivorysql`：IvorySQL 安装根目录
- `/usr/src/ivorysql`：IvorySQL 源码目录
- `/var/lib/ivorysql`
- `/docker-entrypoint-initdb.d`

#### 5.1.4 编译 IvorySQL 与 contrib

从 GitHub 下载 `IvorySQL_5.6` 标签对应的源码包，解压后配置并安装到：

```text
/var/local/ivorysql/ivorysql-5
```

配置启用了 Tcl、Python、GSSAPI、PAM、LDAP、OpenSSL、libedit、e2fs UUID、OSSP UUID、XML、XSLT、Perl 和 ICU，并启用 `--enable-rpath`。随后执行：

```text
make -j${BUILD_JOBS}
make install
make -C contrib -j${BUILD_JOBS}
make -C contrib install
```

因此 `pg_trgm`、`plpython3u`、`plperl`、`pltcl`、`gb18030_2022` 等 contrib 模块与 IvorySQL 主程序一起进入镜像。

#### 5.1.5 可选安装 Oracle Instant Client

当 `INSTALL_ORACLE_CLIENT=true` 时：

1. 根据构建架构选择 Oracle 包：`amd64` 使用 `linuxx64`，`arm64` 使用 `linux-arm64`。
2. 下载 `instantclient-basiclite` 和 `instantclient-sdk`。
3. 解压到 `/opt/ivorysql/oracle`。
4. 创建 `libclntsh.so`、`libocci.so` 链接。

若关闭该参数，会跳过下载，后续也不会编译 `oracle_fdw`。

#### 5.1.6 编译核心扩展与附加组件

核心扩展由 `build-extensions.sh` 编译，目标是刚安装好的 IvorySQL：

```text
/var/local/ivorysql/ivorysql-5/bin/pg_config
```

构建脚本首先创建一个轻量 `pg_config` 包装器。IvorySQL 的 `pg_config --version` 会返回类似 `PostgreSQL 18.6 (IvorySQL 5.6)` 的字符串，部分扩展会把 `5.6` 误认为 PostgreSQL 服务端版本。包装器只把 `--version` 规范化为 `PostgreSQL 18.6`，其余参数仍交给真实 `pg_config`。

源码获取方式有两类：

- Git 标签或分支：`git clone --depth 1 --branch <ref>`
- 固定提交号：下载 GitHub tarball，例如 `pgsodium`、`pgjwt`、`pg_hashids`

核心扩展按构建方式分为以下几类：

- **PGXS**：大多数 C/C++ 扩展，执行 `make PG_CONFIG=<wrapper> USE_PGXS=1` 和 `make install`。
- **Autoconf**：PostGIS、pointcloud 等，执行 `autogen.sh`、`configure`、`make`、`make install`。
- **CMake**：pgRouting、TimescaleDB、pgAgent。TimescaleDB 关闭回归测试、告警即错误和遥测；pgAgent 使用 `PG_EXTENSION=ON`，同时生成调度器二进制和 SQL 扩展。
- **Rust/pgrx**：`pg_graphql`、`pg_jsonschema`、`wrappers`、`pg_search`。

`pg_hashids` 固定到上游提交 `cd0e1b31d52b394a0df64079406a14a4f7387cd6`，通过 PGXS 编译自带的 `hashids.c`，不依赖 PCRE 等额外运行库，也不需要加入 `shared_preload_libraries`。

pgrx 扩展使用对应的 `cargo-pgrx` 版本：

| 扩展 | pgrx 版本 | 构建特性 |
| --- | --- | --- |
| `pg_graphql` | 0.19.2 | `pg18` |
| `wrappers` | 0.19.2 | `pg18,all_fdws` |
| `pg_jsonschema` | 0.16.1 | `pg18` |
| `pg_search` | 0.16.1 | `pg18` |
| `pgvectorscale` | 0.16.1 | `pg18,build_parallel`（附加组件阶段） |

`cargo-pgrx` 会先在一个独立 Docker 层中预安装，两个版本分别为 0.19.2 和 0.16.1。这样修改普通扩展版本或构建脚本时，不需要重新编译 `cargo-pgrx`。预安装层和扩展构建层都会挂载 Cargo registry、git 与 target 缓存。

每个 pgrx 扩展都会先执行 `cargo pgrx init --pg18 <pg_config>`，再以 release 模式安装。`pg_search` 不启用可选 ICU 分词器，避免与 bookworm 自带 ICU 72 冲突。

`build-extensions.sh` 支持 `core`、`rust-core`、`rust-search`、`verify` 和 `all` 阶段。Dockerfile 将前四个阶段拆成独立 `RUN` 层，并在阶段之间保留 Cargo 缓存，这样较晚阶段失败时不会丢弃已完成的扩展编译。`verify` 阶段执行以下校验：

- 检查每个扩展的 `.control` 文件和 `default_version` 是否与 `extensions.env` 一致
- 检查 `wal2json.so` 是否安装成功
- 仅在 Oracle SDK 存在时校验 `oracle_fdw`

只要版本或控制文件不一致，构建就会失败，而不是静默生成版本错误的镜像。

##### pgauditlogtofile 重链接

`pgauditlogtofile` 的 Makefile 把 `-lz -llz4 -lzstd` 追加到 `PG_CFLAGS`，这些参数不会进入共享库链接行。PGDG 服务端通常导出了这些符号，但 IvorySQL 服务端没有，直接安装会导致模块加载时出现未定义符号。Dockerfile 在 `verify` 前通过 `SHLIB_LINK` 指定 `-lz -llz4 -lzstd` 重新编译并安装该扩展，同时把这一步放在独立层中，避免普通扩展版本变化时重复执行。

##### 附加组件阶段

Dockerfile 随后安装 `build-extras.sh` 所需的额外依赖，并执行该脚本。附加组件版本固定写在 `build-extras.sh` 顶部，而不是 `extensions.env`：

- Groonga 16.1.5：从源码和子模块构建，作为 PGroonga 的依赖安装到 IvorySQL 前缀。
- PGroonga 4.1.0：使用 meson/ninja 构建，同时安装 `pgroonga` 和 `pgroonga_database`。
- pgvectorscale 0.9.1：使用 pgrx 0.16.1 和 `pg18,build_parallel` 构建，提供 `vectorscale` 扩展。
- pgBackRest 2.60.1：使用 meson/ninja 构建，启用 libssh2，并把可执行文件安装到 IvorySQL 的 `bin/`。

版本固定写在 `build-extras.sh` 中；直接执行该脚本时可以用同名环境变量（`GROONGA_VERSION`、`PGROONGA_VERSION`、`PGVECTORSCALE_VERSION`、`PGBACKREST_VERSION`）覆盖。当前 `build.sh` 没有为这些固定版本暴露独立的 build arg，常规构建以脚本中的默认值为准。脚本会校验 `pgroonga` 控制文件、`vectorscale` 控制文件和 pgBackRest 二进制版本。

#### 5.1.7 生成 pgsodium 默认密钥脚本

`pgsodium` 和 `supabase_vault` 会通过 `shared_preload_libraries` 预加载。为支持直接 `docker run`，构建阶段生成：

```text
<sharedir>/extension/pgsodium_getkey
```

该脚本优先读取环境变量 `PGSODIUM_SERVER_SECRET`；未设置时，在 `$PGDATA/root.key` 生成 32 字节随机十六进制密钥，并设置权限为 600。

#### 5.1.8 收集运行时动态库

最终镜像不安装 PostgreSQL 服务端包，因此构建阶段会递归扫描以下对象的动态库依赖：

- PostgreSQL 的 `pkglibdir` 下所有 `*.so*`
- PostgreSQL `bin` 目录中的可执行文件（包括 `pgagent`、`pgbackrest`）

脚本通过 `ldd` 和 `readelf` 解析依赖，排除 glibc 等基础系统库，把其余库按 SONAME 复制到：

```text
/opt/ivorysql/ext-libs
```

同时把 PROJ 和 GDAL 数据复制到 `/opt/ivorysql/ext-share`。这样运行阶段无需安装大量 `-dev` 包，也能让 PostGIS 等扩展找到所需库和数据。

#### 5.1.9 收尾

构建阶段最后删除 IvorySQL 源码和文档，修正安装目录所有者，并下载 `gosu 1.11` 用于运行阶段切换用户。

### 5.2 第二阶段：运行镜像

运行阶段重新从 `debian:bookworm-slim` 开始，只复制 `builder` 中的必要产物：

- `/var/local/ivorysql`：IvorySQL 安装目录
- `/opt/ivorysql/ext-libs`：扩展依赖库
- `/opt/ivorysql/ext-share`：PROJ/GDAL 数据
- `/opt/ivorysql/oracle`：Oracle Instant Client
- `/usr/local/bin/gosu`
- `/usr/local/bin/pgagent`
- `extensions.env`、`EXTENSIONS.md` 版本说明

随后完成以下配置：

- 创建 UID/GID 为 1000 的 `ivorysql` 用户
- 按需切换 Debian APT 镜像并安装最小运行时依赖，包括 Tcl 运行时和 `tcl-dev` 头文件
- 设置 `PGDATA=/var/local/ivorysql/ivorysql-5/data`
- 设置 `LD_LIBRARY_PATH=/opt/ivorysql/ext-libs:/opt/ivorysql/oracle`
- 设置 `PROJ_DATA`、`PROJ_LIB`、`GDAL_DATA`
- 创建数据目录和 `/var/run/postgresql`，设置正确权限
- 声明 `/var/local/ivorysql/ivorysql-5/data` 和 `/var/local/ivorysql/data` 为卷
- 安装 `docker-entrypoint.sh` 和 `docker-ensure-initdb.sh`
- 声明端口 `5432`、`5866`、`1521`
- 入口为 `docker-entrypoint.sh`，默认命令为 `postgres`，停止信号为 `SIGINT`

运行阶段通过 `POSTGRES_INITDB_ARGS` 指定 UTF-8、`C.UTF-8` 和 `--dbmode=pg`，并通过 `IVORYSQL_SHARED_PRELOAD_LIBRARIES` 预加载镜像内扩展。`--dbmode=pg` 表示初始化 PostgreSQL 模式数据库。容器首次启动且数据目录为空时，入口脚本会执行 `initdb`、合并 `shared_preload_libraries`、启动临时服务、创建默认数据库并执行 `/docker-entrypoint-initdb.d` 下的初始化文件。

## 6. 构建方法

### 6.1 前置条件

- Docker Engine 或 Docker Desktop，使用 Linux 容器模式
- 可通过 Bash 执行 `build.sh`，Windows 可使用 WSL2 或 Git Bash
- 能访问 GitHub、Debian APT 源、crates.io、`static.rust-lang.org`；启用 Oracle 时还需访问 `download.oracle.com`
- 建议准备充足磁盘和内存。首次构建会编译 IvorySQL、PostGIS、TimescaleDB、pgRouting、多个 pgrx 扩展，以及 Groonga、PGroonga、pgvectorscale 和 pgBackRest，耗时可能从几十分钟到数小时

首次构建建议至少准备 8 GB 内存和 30 GB 可用磁盘；具体取决于构建缓存、并行度和平台模拟。默认 `auto` 会约束并行度，若仍发生 OOM，可手动设置 `BUILD_JOBS=1`、`CARGO_BUILD_JOBS=1`。

### 6.2 推荐方式：使用 `build.sh`

在 Linux、macOS、WSL 或 Git Bash 中执行：

```bash
cd docker_library/ivorysql-highgobase
bash build.sh
```

构建完成后检查镜像：

```bash
docker image ls ivorysql-highgobase
```

### 6.3 `build.sh` 常用选项

| 选项 | 说明 |
| --- | --- |
| `--tag TAG` | 指定主标签，默认 `5.6`；同时生成 `TAG-bookworm` 和 `latest` |
| `--variant bookworm` | 当前仅支持 bookworm |
| `--platform VALUE` | 传递给 `docker build --platform`，例如 `linux/amd64` |
| `--no-cache` | 禁用 Dockerfile 层缓存；BuildKit cache mount 仍会复用 |
| `--save PATH` | 使用 `docker save` 导出镜像 tar |

示例：

```bash
# 使用中科大 Debian APT 镜像源
USE_CHINA_MIRROR=true bash build.sh

# 不安装 Oracle Instant Client，也不编译 oracle_fdw
INSTALL_ORACLE_CLIENT=false bash build.sh

# 覆盖自动选择的并行度
BUILD_JOBS=8 CARGO_BUILD_JOBS=4 bash build.sh

# 指定平台构建，并导出为镜像 tar
bash build.sh --platform linux/amd64 --save ./dist/

# 重新执行 Dockerfile 层（BuildKit 挂载缓存仍会复用）
bash build.sh --no-cache
```

`--save` 的路径规则：

- 以 `/` 结尾时，按目录处理，自动生成 `ivorysql-highgobase-5.6.tar`
- 已存在目录时，在其中生成 tar
- 其他路径按文件名处理

### 6.4 直接使用 `docker build`

不经过 `build.sh` 时，构建上下文必须是 `ivorysql-highgobase` 目录，因为 Dockerfile 会复制该目录下的 `build-extensions.sh`、`build-extras.sh`、`extensions.env`、`EXTENSIONS.md` 和入口脚本。

Dockerfile 使用 BuildKit 缓存挂载，直接构建时必须启用 BuildKit。Dockerfile 中并行度默认仍为 2；以下示例按 8 核、16 GB 构建资源使用 8/4，实际执行时请按机器资源调整。

Linux/macOS/WSL：

```bash
cd docker_library/ivorysql-highgobase

DOCKER_BUILDKIT=1 docker build \
  -f 5/bookworm/Dockerfile \
  --build-arg IVORY_VERSION=5.6 \
  --build-arg BUILD_JOBS=8 \
  --build-arg CARGO_BUILD_JOBS=4 \
  -t ivorysql-highgobase:5.6 \
  -t ivorysql-highgobase:5.6-bookworm \
  -t ivorysql-highgobase:latest \
  .
```

Windows PowerShell（Docker Desktop 需处于 Linux 容器模式）：

```powershell
Set-Location D:\higobase\HighgoBase\docker_library\ivorysql-highgobase
$env:DOCKER_BUILDKIT = 1

docker build `
  -f 5/bookworm/Dockerfile `
  --build-arg IVORY_VERSION=5.6 `
  --build-arg BUILD_JOBS=8 `
  --build-arg CARGO_BUILD_JOBS=4 `
  -t ivorysql-highgobase:5.6 `
  -t ivorysql-highgobase:5.6-bookworm `
  -t ivorysql-highgobase:latest `
  .
```

WSL 中从 Windows 路径进入仓库：

```bash
cd /mnt/d/higobase/HighgoBase/docker_library/ivorysql-highgobase
bash build.sh
```

### 6.5 国内网络环境

可启用 Debian APT 镜像：

```bash
USE_CHINA_MIRROR=true bash build.sh
```

若 rustup 下载不稳定，可显式指定镜像地址：

```bash
RUSTUP_DIST_SERVER=https://<rustup-dist-server> \
RUSTUP_UPDATE_ROOT=https://<rustup-update-root> \
bash build.sh
```

该参数只改变 rustup 地址。GitHub、Oracle Instant Client 和 crates.io 仍需要单独的网络条件或代理。若 Oracle 下载不可用，可执行：

```bash
INSTALL_ORACLE_CLIENT=false bash build.sh
```

此时镜像会缺少 `oracle_fdw`，但其他扩展正常可用。Oracle Instant Client 的下载和使用还需遵守 Oracle 的许可条款。

### 6.6 导出和加载镜像

构建时直接导出：

```bash
bash build.sh --save ./dist/
```

或构建后手动导出：

```bash
docker save ivorysql-highgobase:5.6 -o dist/ivorysql-highgobase-5.6.tar
```

在目标机器加载：

```bash
docker load -i dist/ivorysql-highgobase-5.6.tar
```

### 6.7 构建加速机制

当前构建流程包含以下加速措施：

- `build.sh` 自动探测 Docker 的 CPU 和内存，按 `1.5 GiB/任务` 估算 C/C++ 并行度，按 `3 GiB/任务` 估算 Cargo 并行度，并保留 2 GiB 系统余量。
- Builder 阶段为 APT 包索引与缓存、rustup 下载、Cargo registry/git 以及 Cargo target 目录启用 BuildKit cache mount。
- `cargo-pgrx` 两个版本在独立层中预安装，修改普通扩展版本时不会连带重编译 `cargo-pgrx`。
- 所有 pgrx 扩展共享 `CARGO_TARGET_DIR=/opt/ivorysql-cargo-target`，重复构建可复用 Rust 依赖编译结果。
- `build-extras.sh` 及其 APT 依赖位于核心扩展之后的独立层，附加组件变化不会使已缓存的核心扩展阶段失效。
- `pgauditlogtofile` 重链接也位于独立层，避免普通扩展版本变化时重复执行。
- 构建阶段使用 BuildKit，运行时镜像不包含这些缓存内容。

注意：`--no-cache` 只要求重新执行 Dockerfile 层，不会自动删除 BuildKit cache mount。如需彻底清理缓存，可执行：

```bash
docker builder prune --all
```

## 7. 构建结果验证

### 7.1 查看标签和元数据

```bash
docker image inspect ivorysql-highgobase:5.6 \
  --format '{{json .Config.Labels}}'
```

应能看到 `org.opencontainers.image.version=5.6` 和 `com.highgobase.image.variant=standalone`。

### 7.2 启动测试容器

```bash
docker run -d \
  --name ivorysql-build-test \
  -e POSTGRES_PASSWORD='ChangeMe_123' \
  -e POSTGRES_DB=ivorysql \
  -p 5432:5432 \
  ivorysql-highgobase:5.6
```

查看启动日志：

```bash
docker logs -f ivorysql-build-test
```

等待出现数据库已准备接受连接的日志后，验证模式和预加载库：

```bash
docker exec -it -u ivorysql ivorysql-build-test \
  psql -U ivorysql -d ivorysql -c 'SHOW ivorysql.database_mode; SHOW shared_preload_libraries;'
```

`ivorysql.database_mode` 应返回 `pg`。

### 7.3 检查扩展

```bash
docker exec -it -u ivorysql ivorysql-build-test psql -U ivorysql -d ivorysql
```

在 `psql` 中执行：

```sql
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

版本应与 `EXTENSIONS.md` 中的 `Extension version` 列一致。启用 `INSTALL_ORACLE_CLIENT=false` 时，`oracle_fdw` 不出现属于预期行为。

检查 pgBackRest 二进制版本：

```bash
docker exec -it -u ivorysql ivorysql-build-test pgbackrest version
```

清理测试容器：

```bash
docker rm -f ivorysql-build-test
```

## 8. 常见问题

| 现象 | 原因与处理 |
| --- | --- |
| `apt-get update` 失败 | 网络无法访问 Debian 源；尝试 `USE_CHINA_MIRROR=true`，或为 Docker 配置代理 |
| GitHub 下载或 clone 失败 | 检查 GitHub 连通性；扩展源码固定为具体标签或提交，不会回退到其他版本 |
| rustup 下载失败 | 检查 `RUSTUP_DIST_SERVER`、`RUSTUP_UPDATE_ROOT` 和代理设置 |
| Oracle 下载失败 | 设置 `INSTALL_ORACLE_CLIENT=false` 跳过 Oracle Client 和 `oracle_fdw` |
| 构建被 `Killed` 或 Docker 内存不足 | 将 `BUILD_JOBS`、`CARGO_BUILD_JOBS` 调低到 1，或增加 Docker 可用内存 |
| `default_version is ... expected ...` | 扩展源码标签、控制文件或 `extensions.env` 不一致；按报错检查对应版本，不要跳过校验 |
| 构建耗时很长 | 首次构建需要编译完整数据库和多套扩展；后续未失效的 Docker 层会复用缓存 |
| `--platform` 构建非常慢 | 跨架构构建可能使用 QEMU 模拟；优先在与目标架构一致的机器上构建 |
| 启动时报缺少动态库 | 构建阶段运行库收集不完整；检查构建日志中的 `ldd`/`readelf` 步骤，并确认未手工裁剪 `/opt/ivorysql/ext-libs` |
| Groonga 或 pgroonga 编译失败 | Groonga 需要递归拉取子模块；检查 GitHub 连通性以及 `libbz2-dev`、`libmsgpack-dev`、`libunistring-dev`、`libxxhash-dev` 是否安装 |
| `pgbackrest version` 与固定版本不一致 | 检查 `build-extras.sh` 顶部的 `PGBACKREST_VERSION`，并确认 meson 检测到了 libssh2 |
| `pgauditlogtofile` 加载时报未定义符号 | 说明重链接层未执行或链接库缺失；确认 Dockerfile 的 `SHLIB_LINK` 步骤执行成功 |
| `oracle_fdw` 不存在 | 通常是因为使用了 `INSTALL_ORACLE_CLIENT=false`；这是预期结果 |

## 9. 相关文档

- 仓库总览：[../README.md](../README.md)
- 镜像使用和部署：[README.md](README.md)、[README.zh-CN.md](README.zh-CN.md)
- 扩展及版本明细：[EXTENSIONS.md](EXTENSIONS.md)
- 扩展固定版本：[extensions.env](extensions.env)
- 附加组件固定版本：`build-extras.sh` 顶部
- Supabase 扩展覆盖报告：[SUPABASE-EXTENSIONS.zh-CN.md](SUPABASE-EXTENSIONS.zh-CN.md)
- HighgoBase 部署：`../../higobase/standalone-deploy-shell/deploy.sh`
