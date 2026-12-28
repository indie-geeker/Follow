# Follow

Follow 是家庭音乐服务的单仓库，包含 .NET API、Vue 管理后台和 Flutter 客户端。完整的本地运行说明见 [`follow-server/README.md`](follow-server/README.md)，服务器部署（含本地 `linux/amd64` 镜像打包、Ubuntu 24 + 宝塔面板反代及重新部署步骤）见 [`docs/deployment.md`](docs/deployment.md)。

## 曲库部署方式

- MinIO 托管使用默认的 `docker-compose.yml`。
- 本地目录托管使用 `docker compose -f docker-compose.local.yml up -d --build`。
- 只读曲库在本地目录托管配置后追加 `-f docker-compose.direct.yml`，并在 `.env` 设置 `FOLLOW_MUSIC_LIBRARY_PATH`。使用发布镜像时，将基础配置换为 `docker-compose.release.local.yml`。

本地开发版本固定为 Flutter 3.47.9（Dart 3.13.7）、.NET SDK 10.0.405、Node 24.24.0 和 pnpm 12.31.0。仓库根目录 `mise.toml` 管理 .NET、Node 和 pnpm，`global.json` 固定 .NET SDK；Flutter 由 `follow/.fvmrc` 管理。在 `follow/` 中使用 `fvm flutter` 和 `fvm dart`，在 `follow-admin/` 中使用 `pnpm install`、`pnpm dev`。

音乐初始化与浏览器上传都先进入分析和人工复核，不会在分析阶段自动创建正式曲目。API 镜像固定使用官方 `fpcalc 1.6.1` 发布包，并按 amd64/arm64 分别校验 SHA-256；`/health/ready` 检查 PostgreSQL、对象存储，以及托管模式的指纹工具或只读曲库模式的音乐目录。

托管模式从服务器目录导入时需显式叠加 `docker-compose.import.yml`，并把已经存在的宿主机目录只读挂载到 `/imports/library`。生产组合文件 `docker-compose.prod.yml` 复用同一只读约束；不要把真实路径或凭据提交到版本库。

无需源目录挂载时，可在管理后台“导入任务 → 上传电脑文件夹”使用分片上传和断点续传。刷新后重新选择原文件夹即可继续，完整文件在服务器分析并进入人工复核；浏览器上传默认独立开启，单批最大 100GiB。配置及协议见 [后端说明](follow-server/README.md#浏览器文件夹上传与续传)。
