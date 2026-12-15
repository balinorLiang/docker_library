# hpedb-highgobase 无网络构建目录

本目录用于“内网预制基础镜像 + 完全断网编译镜像”。目标机不需要访问 Git
服务器、apt、crates.io 或 PyPI；最终编译命令强制使用 `--network=none`。

## 1. 目录与物料

```text
offline/
├── prepare-sources.sh          # 内网侧：从内网 Git 生成 vendor/
├── build-base.sh               # 内网侧：构建工具链/预热/运行基础镜像
├── build.sh                    # 断网侧：编译 standalone + patroni
├── export-bundle.sh            # 内网侧：打包源码和基础镜像，便于搬运
├── verify.sh                   # 结构校验，不执行完整编译
├── sources.conf                # 源 profile（internal/external）与基础 URL
├── sources.tsv                 # 插件仓库 + 分支/tag 清单
├── base/Dockerfile.toolchain   # 编译工具链（apt/Rust/ANTLR/Oracle/gosu）
├── base/Dockerfile.runtime     # 运行库 + Patroni 依赖 + ivorysql 用户
├── 5/bookworm/Dockerfile       # 断网主镜像（编译数据库和插件）
├── patroni/Dockerfile          # 断网 Patroni 层（只从 wheelhouse 安装）
└── vendor/
    ├── <extension>-<version>.tar
    ├── SOURCES.tsv
    └── wheels/                 # Patroni 及依赖的离线 wheel
```

源码 tarball 统一命名为：

```text
<extension>-<version>.tar
```

例如 `pgvector-0.8.7.tar`、`hpedb-1.0.4.tar`。
扩展 tarball 顶层是 `<extension>-<version>/`，离线构建用
`tar --strip-components=1` 解包。HPEDB 主源码包保持原样，离线 Dockerfile 通过
`find ... -name configure` 定位源码目录。`SOURCES.tsv` 为四列：

```text
<extension>\t<tarball 文件名>\t<sha256>\t<version>
```

`build-extensions.sh` / `build-extras.sh` 在 `VENDOR_DIR` 非空时只读取该清单和
本地 tarball，不再执行 `git clone` 或 `curl`。

`prepare-sources.sh` 只能手动执行，`build.sh`、`build-base.sh` 和任何 Dockerfile
都不会调用它。所有源码下载都集中在这一次手动执行中。

### 源切换（internal / external）

`offline/sources.conf` 定义两套基础 URL：

```sh
SOURCE_PROFILE=internal          # 默认，使用 INTERNAL_GIT_BASE_URL
INTERNAL_GIT_BASE_URL=http://192.168.95.7
EXTERNAL_GIT_BASE_URL=https://github.com
```

`sources.tsv` 中的 `<group>/<project>` 会拼接到当前 profile 的基础 URL 上。
内网不是“完全无网”：它可以访问 `192.168.95.7` 代码服务器，只是不能访问公网；
最终镜像构建仍然强制 `--network=none`。

```bash
# 内网（默认）
./offline/prepare-sources.sh

# 外网 GitHub，仅用于验证仓库/ref 和完整构建流程
./offline/prepare-sources.sh --profile external
SOURCE_PROFILE=external ./offline/prepare-sources.sh

# 在线 build.sh 也读取同一个 sources.conf
SOURCE_PROFILE=external bash build.sh
```

也可以直接设置 `GIT_BASE_URL`（优先级最高），或用 `--settings` 指向另一份
profile 配置文件。分支/tag 在 `sources.tsv` 的 `ref` 列；
主库可用 `HPEDB_REPO`/`HPEDB_REF` 覆盖 `hpedb` 行。

## 2. 阶段一：内网构建机（可访问 192.168.95.7）

```bash
cd hpedb-highgobase

# HPEDB 主源码默认按 offline/sources.tsv 的 hpedb 行从内网 Git 获取。
# 若内网分组/分支不同，覆盖它（或直接修改 sources.tsv）：
# export HPEDB_REPO=IvorySQL/hpedb
# export HPEDB_REF=v1.0.4

# 先检查所有仓库和 ref 是否可达（只读，不下载）
./offline/prepare-sources.sh --check

# 1) 从内网 Git 生成扩展 tarball、SOURCES.tsv 和 Patroni wheelhouse
./offline/prepare-sources.sh

# 2) 构建工具链、预热 builder 和运行基础镜像（源码全部来自 vendor）
./offline/build-base.sh

# 3) 可选：把源码和基础镜像打成一个迁移包
./offline/export-bundle.sh
```

内网阶段会访问：内网 Git、Debian apt 镜像、crates 镜像、PyPI 镜像、
Oracle Instant Client 镜像。产物：

- `hpedb-highgobase-toolchain:1.0.4`
  Debian 构建依赖、Rust 1.97.1、cargo-pgrx 0.19.2/0.16.1、ANTLR 4.13.2、
  Oracle Instant Client、gosu。只安装环境，不下载项目源码。
- `hpedb-highgobase-build-base:1.0.4`
  基于 toolchain，用 `offline/vendor` 在线预热一次编译，把 Cargo
  registry/git/target、pgrx home 等缓存写入镜像层，供断网阶段复用。
- `hpedb-highgobase-runtime-base:1.0.4`
  运行库、Python/Patroni 依赖、`ivorysql` 用户和 gosu，不含编译工具链。
- `offline/vendor/`：全部源码 tarball、`SOURCES.tsv`、`wheels/`。

说明：预热阶段直接复用 `offline/5/bookworm/Dockerfile` 的 `builder` 阶段，并设置
`CARGO_NET_OFFLINE=false` 让 Cargo 在联网阶段填充缓存；断网阶段使用默认的
`CARGO_NET_OFFLINE=true`。HPEDB 主源码只从 `offline/vendor/hpedb-1.0.4.tar`
读取，不再临时生成 `hpedb.tar`。

## 3. 阶段二：无网络机器

把整个 `hpedb-highgobase/` 目录（必须包含 `offline/vendor/`）和两个基础镜像
带到目标机。基础镜像可以用 `docker save/load` 或内网 registry 迁移。

```bash
# 如果使用迁移包
tar -xzf hpedb-highgobase-offline-src.tar.gz
docker load -i images/hpedb-highgobase-base-images.tar

cd hpedb-highgobase
./offline/build.sh
```

核心命令等价于：

```bash
docker buildx build --network=none --load \
  -f offline/5/bookworm/Dockerfile \
  --build-arg BUILD_BASE_IMAGE=hpedb-highgobase-build-base:1.0.4 \
  --build-arg RUNTIME_BASE_IMAGE=hpedb-highgobase-runtime-base:1.0.4 \
  -t hpedb-highgobase:1.0.4 .

docker buildx build --network=none --load \
  -f offline/patroni/Dockerfile \
  --build-arg BASE_IMAGE=hpedb-highgobase:1.0.4 \
  -t hpedb-highgobase-ha:1.0.4 .
```

Patroni 层使用 `pip --no-index --find-links=/opt/wheels`，不会访问 PyPI。

## 4. 常用维护命令

```bash
# 源码已下载，只重建 Patroni wheelhouse（访问内网 PyPI 镜像）
WHEELS_ONLY=true ./offline/prepare-sources.sh

# 源码 tar 已在，只重建 SOURCES.tsv（不下载、不重新计算版本）
REBUILD_MANIFEST=true ./offline/prepare-sources.sh

# 保留已有 vendor，只补充/更新源码
CLEAN_VENDOR=false ./offline/prepare-sources.sh

# 只构建工具链镜像（不读取 vendor，便于先在联网环境预热）
TOOLCHAIN_ONLY=true ./offline/build-base.sh
```

脚本会在缺少 `wheel` 包时自动执行 `pip install --user wheel`，然后构建
`python-etcd`、`ydiff` 等纯 Python 包的 wheel。

## 5. 验证
```bash
# 结构检查：toolchain 镜像、手动 prepare、vendor 约束、buildx --check
./offline/verify.sh

# 真正的断网验证：内部强制 --network=none
./offline/build.sh

docker run --rm --entrypoint /bin/bash hpedb-highgobase:1.0.4 \
  -c 'postgres --version; pgbackrest version'
docker run --rm --entrypoint /bin/bash hpedb-highgobase-ha:1.0.4 \
  -c 'patroni --version'
```

任何遗漏的下载都会在 `--network=none` 构建中直接失败。

## 6. 注意事项

- `offline/vendor/` 必须位于 Docker build context 内；不要把它加入
  `.dockerignore`。当前方式是 `RUN --mount=type=bind,source=offline/vendor`，
  每次构建都会传输数 GB 上下文。
- HPEDB 源码包必须包含 `dep/license/x86_64/lib/libolicense.a`；缺失时会在
  configure 前报错。HPEDB 是商业产品，`hpedb-1.0.4.tar` 及 license 文件不要
  对外分发。
- 基础镜像按 `INSTALL_ORACLE_CLIENT=true` 预热。若不需要 `oracle_fdw`，在
  `build-base.sh` 和 `build.sh` 前同时 `export INSTALL_ORACLE_CLIENT=false`。
- Rust、cargo-pgrx、`extensions.env` 的 pin 必须与预热时一致，否则 Cargo 可能
  解析不到缓存中的版本。
- Groonga 的 tarball 已包含子模块，不能换成普通浅克隆。
- `wrappers` 等 build.rs 的外部依赖由基础镜像中的 Cargo/target 缓存覆盖；
  `--network=none` 构建成功即证明物料完整。
- 基础镜像较大（包含 apt 构建依赖、Rust 和 Cargo 缓存），建议预留 30 GB 以上
  磁盘，并用移动硬盘或内网 registry 迁移。

## 7. 内网 Git 源

插件仓库统一使用：

```text
http://192.168.95.7/<group_name>/<project_name>.git
```

- `offline/sources.conf` 选择 profile：`internal` 用 `http://192.168.95.7`，
  `external` 用 `https://github.com`；`--profile` 或 `GIT_BASE_URL` 可临时覆盖。
- 默认按上游 `owner/repo` 映射为 `http://192.168.95.7/owner/repo.git`；若内网分组
  规则不同，需要调整 `repo_url()` 的映射。
- `build-extensions.sh` / `build-extras.sh` 会把
  `https://github.com/<group>/<project>.git` 重写为上述内网地址；
  `pgsodium`、`pgjwt`、`pg_hashids` 通过内网仓库 + 固定 commit SHA 获取。
- `prepare-sources.sh` 直接从内网仓库生成 `offline/vendor/`，不再从 GitHub 下载。
- HPEDB 可用 `HPEDB_REPO=<group>/<project>` 和 `HPEDB_REF` 覆盖
  `sources.tsv` 的 `hpedb` 行；若只能拿到源码包，把该行改成 `kind=tar` 并
  设置 `HPEDB_TAR`。
- `GIT_BASE_URL` 只解决源码仓库；apt、crates.io、PyPI、Oracle Instant Client、
  `gosu` 仍需内网镜像或预置基础镜像。
