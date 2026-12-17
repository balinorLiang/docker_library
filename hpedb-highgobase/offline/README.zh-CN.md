# hpedb-highgobase 无网络构建目录

本目录用于“内网预制基础镜像 + 完全断网编译镜像”。目标机不需要访问 Git
服务器、apt、crates.io 或 PyPI；最终编译命令强制使用 `--network=none`。

## 1. 目录与物料

```text
offline/
├── prepare-sources.sh          # 内网侧：从内网 Git 生成 vendor/
├── build-base.sh               # 联网侧：构建 base 工具链镜像 + 精简 runtime 镜像
├── build.sh                    # 断网侧：编译 standalone + patroni
├── export-bundle.sh            # 内网侧：打包源码和基础镜像，便于搬运
├── verify.sh                   # 结构校验，不执行完整编译
├── sources.conf                # 源 profile（internal/external）与基础 URL
├── sources.tsv                 # 插件仓库 + 分支/tag 清单
├── base/Dockerfile.toolchain   # 唯一联网 Dockerfile（toolchain + runtime 两个 target）
├── crates.tsv                  # 需要预取的 Rust 工作区与 features
├── prefetch-crates.sh          # 在 base 镜像里执行 cargo fetch（不编译）
├── 5/bookworm/Dockerfile       # 断网主镜像（编译数据库和插件）
├── patroni/Dockerfile          # 断网 Patroni 层（只从 wheelhouse 安装）
└── vendor/
    ├── <extension>-<version>.tar
    ├── SOURCES.tsv
    └── wheels/                 # 可选：Patroni wheel（默认由 base 镜像提供）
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

## 2. 阶段一：联网构建机（第一步，只下载，不编译）

```bash
cd hpedb-highgobase

# 唯一的联网步骤：apt/Rust/ANTLR/Oracle/gosu/cargo-pgrx + Cargo crates + wheel
# 默认已使用中科大 crates 稀疏镜像源，避免 static.crates.io DNS 解析失败
./offline/build-base.sh

# 如需替换为内网自建 crates 稀疏镜像源（或传空值回退 crates.io）：
CARGO_MIRROR=sparse+http://<内网镜像地址>/ ./offline/build-base.sh

# 可选：把 base 镜像打包成迁移文件
./offline/export-bundle.sh
```

产物：

- `highgobase-base:ivorysql5.6-hpedb104`：联网编译底座，包含 Debian 构建依赖、
  Rust 1.97.1、cargo-pgrx 0.19.2/0.16.1、ANTLR 4.13.2、Oracle Instant Client、
  gosu、全部 Rust 扩展的 Cargo 缓存、Patroni wheelhouse（`/opt/wheelhouse`）。
- `highgobase-runtime-base:ivorysql5.6-hpedb104`：精简运行时底座，仅包含运行库、
  Python/pip、ivorysql 用户和 gosu，供最终业务镜像使用。

说明：`cargo fetch` 需要各 Rust 仓库的 Cargo.lock，所以 base 构建会在 Docker
里临时浅克隆 `sources.tsv` 中列出的 5 个 Rust 仓库（pg_graphql、
pg_jsonschema、wrappers、pg_search、pgvectorscale），解析完即删除；
**不会**写入 `offline/vendor/`，联网机也不需要预先下载任何项目源码。
`GIT_BASE_URL` 默认 `https://github.com`，可用环境变量覆盖。

## 3. 阶段二：无网络机器

把整个 `hpedb-highgobase/` 目录和 base 镜像带到目标机。base 镜像可以用
`docker save/load` 或内网 registry 迁移。内网机可以访问 `192.168.95.7`，
但不能访问公网。

```bash
# 如果使用迁移包
tar -xzf hpedb-highgobase-offline-src.tar.gz
docker load -i images/hpedb-highgobase-base-image.tar

cd hpedb-highgobase

# 1) 从内网 Git 下载全部源码到 offline/vendor/
#    HPEDB 主源码按 sources.tsv 的 hpedb 行获取，必要时用 HPEDB_REPO/HPEDB_REF 覆盖
./offline/prepare-sources.sh

# 2) 编译（强制 --network=none，只用 vendor 和 base 镜像）
./offline/build.sh
```

`prepare-sources.sh` 默认 `CLEAN_VENDOR=true`，会先清空 vendor 再全量下载。
Patroni wheel 已随 base 镜像分发，默认不再构建（需要时用
`BUILD_WHEELS=true ./offline/prepare-sources.sh`）。

核心命令等价于：

```bash
docker buildx build --network=none --load \
  -f offline/5/bookworm/Dockerfile \
  --build-arg BUILD_BASE_IMAGE=highgobase-base:ivorysql5.6-hpedb104 \
  --build-arg RUNTIME_BASE_IMAGE=highgobase-runtime-base:ivorysql5.6-hpedb104 \
  -t hpedb-highgobase:1.0.4 .

docker buildx build --network=none --load \
  -f offline/patroni/Dockerfile \
  --build-arg BASE_IMAGE=hpedb-highgobase:1.0.4 \
  -t hpedb-highgobase-ha:1.0.4 .
```

Patroni 层使用 `pip --no-index --find-links=/opt/wheelhouse`，wheel 已烘焙进
base 镜像，不会访问 PyPI。断网阶段才真正编译 HPEDB 和全部插件。

## 4. 常用维护命令

```bash
# 源码已下载，只重建 Patroni wheelhouse（访问内网 PyPI 镜像）
WHEELS_ONLY=true ./offline/prepare-sources.sh

# 源码 tar 已在，只重建 SOURCES.tsv（不下载、不重新计算版本）
REBUILD_MANIFEST=true ./offline/prepare-sources.sh

# 保留已有 vendor，只补充/更新源码
CLEAN_VENDOR=false ./offline/prepare-sources.sh

设置 `BUILD_WHEELS=true` 时，脚本会在缺少 `wheel` 包时自动执行
`pip install --user wheel`，然后构建 Patroni 的离线 wheel。

## 5. 验证
```bash
# 结构检查：base 镜像、手动 prepare、vendor 约束、buildx --check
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
- base 镜像按 `INSTALL_ORACLE_CLIENT=true` 构建。若不需要 `oracle_fdw`，在
  `build-base.sh` 和 `build.sh` 前同时 `export INSTALL_ORACLE_CLIENT=false`。
- Rust、cargo-pgrx、`extensions.env` 的 pin 必须与联网阶段一致，否则 Cargo 可能
  解析不到缓存中的版本。
- Groonga 的 tarball 已包含子模块，不能换成普通浅克隆；其 CMake 在配置阶段
  还会下载 simdjson/openzl/llama.cpp 等可选依赖，base 镜像已通过
  `prefetch-groonga-vendor.sh` 预置到 `/opt/groonga-vendor`，构建时自动复制到
  源码的 `vendor/` 目录。升级 Groonga 版本时需同步更新该脚本中的版本与 SHA256。
- `cargo fetch` 只下载 crate 源码；`pg_search` 的 `lindera` 词典（中日韩）在
  编译期由 build.rs 下载，base 镜像已按 `LINDERA_VERSION` 预下载到
  `/opt/lindera-cache` 并设置 `LINDERA_CACHE`。升级插件或 lindera 版本时需
  同步更新该版本号与词典 MD5，并完整跑一次 `./offline/build.sh` 验证。
- base 工具链镜像包含 apt 构建依赖、Rust 和 Cargo 缓存（已清理 apt 包缓存、
  pgrx 编译中间产物和重复 Rust 工具链），建议预留 30 GB 以上磁盘；最终业务
  镜像基于独立的精简 runtime 镜像构建，不再携带编译工具链和 Cargo 缓存。
  若目标机缺少 `highgobase-runtime-base:ivorysql5.6-hpedb104`，`build.sh` 会自动回退
  使用 base 镜像。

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
