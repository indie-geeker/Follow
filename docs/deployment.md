# Follow 服务器部署、Nginx 反代、更新与回滚操作指南

本文档覆盖 Follow 家庭音乐服务（**PostgreSQL 18 + MinIO + .NET 10 API + Vue 3 管理后台**，无 Redis）在生产服务器上的完整部署与运维流程，包括：

- 本地跨架构打包构建 `linux/amd64` 镜像（离线归档包或私有镜像仓库）
- Ubuntu 24.04 (`x86_64`) 服务器与宝塔面板环境准备
- 宝塔面板 Nginx 与原生 Ubuntu Nginx 的 HTTPS 反向代理配置及避坑说明
- 存储规划、首次启动、全链路验收、日常版本更新、异常回滚与故障排查
- 服务器源码直建方案、本地预览验收及 Flutter Release 客户端打包

> 仓库内另有一份侧重本机源码 Compose 网络边界与安全验收清单的文档：[follow-server/docs/deployment-guide.md](../follow-server/docs/deployment-guide.md)。

---

## 一、架构与网络边界

```text
家庭浏览器 / Follow 客户端
         │ HTTPS (443)
   宿主机反向代理（宝塔 Nginx / 原生 Nginx）
         │ HTTP (127.0.0.1:3000)
   admin 容器 Nginx（内部监听 80）
     ├── /api/* & /health  ──▶ api:5000 (Docker 内网 web, non-root)
     │                            └──▶ postgres:5432 / minio:9000 (Docker 内网 data)
     └── 其他路径           ──▶ 管理后台 Vue SPA 静态资源
```

### 端口与访问边界

| 服务 | 宿主机绑定 | 对外暴露 | 说明 |
|---|---|---|---|
| 宿主机 Nginx | `0.0.0.0:80` / `0.0.0.0:443` | **是** | 唯一公网/局域网入口，负责 TLS 终结与反向代理 |
| `admin`（容器 Nginx） | `127.0.0.1:3000` | **否** | 同源托管 SPA，并将 `/api/*` 与 `/health` 代理至内部 `api:5000` |
| `api`（.NET 10） | `127.0.0.1:5050` | **否** | 仅用于服务器本机诊断（如 `/health/ready`）与本地开发 |
| `postgres`（PostgreSQL 18） | 无宿主机端口 | **否** | 仅 `data` 内网可见，通过 `docker compose exec` 维护 |
| `minio`（对象存储） | 无宿主机端口 | **否** | 仅 `data` 内网可见；不暴露 `9000/9001`，媒体经受控 API 代理 |

### 必须遵守的安全前提

- **必须启用 HTTPS**：
  - 管理后台使用 `HttpOnly + Secure + SameSite=Strict` Cookie 认证；非 HTTPS 域名会被浏览器拒收 Cookie。
  - 管理后台“上传电脑文件夹”依赖浏览器 Web Crypto 计算分片 SHA-256，远程域名必须为 HTTPS（安全上下文）。
  - Flutter Profile / Release 客户端强制校验 HTTPS origin。
- **端口最小暴露**：防火墙与云安全组只开放 `80`/`443`（以及 SSH / 宝塔面板自身管理端口），**严禁开放 `3000`、`5050`、`5432`、`9000`、`9001`**，也不要将 Compose 中的 `127.0.0.1` 改为 `0.0.0.0`。
- **真实客户端 IP 透传**：[docker-compose.release.yml](../docker-compose.release.yml) 默认通过 `ForwardedHeaders__KnownNetworks__0=172.16.0.0/12` 信任 Docker 内网，配合宿主机 Nginx 的 `proxy_set_header X-Forwarded-For $remote_addr;`（单层反代防伪造），可确保登录/刷新限流与设备会话记录真实客户端 IP。

---

## 二、环境准备

### 1. 本地构建机（推荐使用方案一）

适合开发机为 macOS（Apple Silicon `arm64`）或本机网络环境更好、不希望在生产服务器安装编译工具或存放源码的场景：

- 安装 Docker Desktop（macOS / Windows）或 Docker Engine + `docker-buildx-plugin`（Linux）
- 确认 `docker buildx` 可构建 `linux/amd64` 镜像（Docker Desktop 内置 QEMU 跨架构支持；Linux 可运行 `docker buildx ls` 确认）
- 本地网络需能正常访问 Docker Hub、Microsoft Artifact Registry (`mcr.microsoft.com`)、GitHub（拉取 `fpcalc 1.6.1` 与 MinIO 官方源码归档）、NuGet、npm 及 Alpine/Ubuntu 软件源

### 2. Ubuntu 24.04 (`x86_64`) 服务器准备

- **配置建议**：建议至少 **2 vCPU / 4 GB 内存**；系统盘或数据盘按曲库体积预留充足空间（MinIO 存储音频/封面/歌词，另需为数据库备份和上传暂存留出余量）。
- **安装 Docker Engine 与 Docker Compose v2**（二选一）：
  - **方式 A（宝塔面板安装）**：登录宝塔面板 → 左侧菜单「Docker」→ 按提示一键安装 Docker 与 Docker Compose。
  - **方式 B（Ubuntu 命令行官方源安装）**：
    ```bash
    sudo apt-get update
    sudo apt-get install -y ca-certificates curl gnupg
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    sudo chmod a+r /etc/apt/keyrings/docker.gpg

    echo \
      "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
      $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
      sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

    sudo apt-get update
    sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    sudo systemctl enable --now docker
    ```
  - **验证安装**：
    ```bash
    docker --version
    docker compose version
    ```
- **安装 Nginx**：
  - 使用宝塔面板：在「软件商店」安装 Nginx（建议 1.24+）。
  - 纯 Ubuntu 不装宝塔：执行 `sudo apt-get install -y nginx certbot python3-certbot-nginx`。
- **域名解析**：将生产域名（例如 `music.yourdomain.com`）的 `A` 记录解析到服务器公网 IP。

---

## 三、方案一（推荐）：本地打包构建 `linux/amd64` 镜像

仓库内置了一键跨架构构建脚本 [scripts/build-release-images.sh](../scripts/build-release-images.sh)，默认目标平台为 `linux/amd64`。

### 构建脚本参数说明

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--mode <full\|update>` | `update` | `full` 构建 `api + admin + minio`（首次部署）；`update` 仅构建 `api + admin`（日常更新） |
| `--tag <tag>` | `vYYYYMMDD-HHMM` | 镜像版本号（建议显式指定，便于与 `.env` 的 `FOLLOW_IMAGE_TAG` 严格对应） |
| `--platform <platform>` | `linux/amd64` | 目标 CPU 架构 |
| `--output <dir>` | `tmp/release` | 离线 `.tar.gz` 压缩包输出目录 |
| `--registry <prefix>` | 空（离线导出） | 私有镜像仓库前缀（如 `registry.example.com/your-ns/`）；设置后自动推送并跳过导出压缩包 |
| `--include-postgres` | 关闭 | 额外拉取 `linux/amd64` 固定摘要的 `postgres:18` 并打包为 `follow-postgres:18`（适合无法直连 Docker Hub 的服务器） |

> **可选：打包前本地配置门禁校验**（需本机已安装 `jq` 与 `rg`）：
> ```bash
> bash scripts/verify-docker-config.sh
> ```

### 方式 A：离线导出压缩包（无需镜像仓库）

```bash
# 显式定义本次发布标签，避免后续手动核对时间后缀
export TAG="v$(date +%Y%m%d-%H%M)"
echo "Release TAG: $TAG"

# 首次部署：构建 api + admin + minio，导出到 tmp/release/follow-full-${TAG}.tar.gz
bash scripts/build-release-images.sh --mode full --tag "$TAG"

# 若服务器无法直连 Docker Hub 拉取 postgres:18，请改用以下命令一并打包 PostgreSQL 镜像：
# bash scripts/build-release-images.sh --mode full --tag "$TAG" --include-postgres
```

### 方式 B：推送至私有镜像仓库（阿里云 ACR / GHCR / Harbor 等）

```bash
export TAG="v$(date +%Y%m%d-%H%M)"
docker login registry.example.com

# 首次部署推送 api + admin + minio
bash scripts/build-release-images.sh \
  --mode full \
  --tag "$TAG" \
  --registry registry.example.com/your-ns/

# 若服务器也无法从 Docker Hub 拉取 postgres:18，可追加 --include-postgres：
# 此时脚本会推送 registry.example.com/your-ns/follow-postgres:18
```

> **构建耗时提示**：
> - MinIO 官方社区镜像已停止公开拉取，项目通过 [docker/minio/Dockerfile](../docker/minio/Dockerfile) 从固定版本源码（`RELEASE.2025-10-15T17-29-55Z`，SHA-256 校验）编译；
> - API 镜像在 [follow-server/Dockerfile](../follow-server/Dockerfile) 中固定校验并安装 `fpcalc 1.6.1` 与 `ffmpeg=7:6.1.1-3ubuntu5`；
> - 首次 `--mode full` 构建耗时较长（尤其是跨架构编译），后续日常使用 `--mode update` 不会重编 MinIO，速度显著提升。

---

## 四、首次部署到 Ubuntu 24 / 宝塔服务器

### 1. 创建运行目录并上传文件

服务器无需拉取 Git 源码，仅需运行目录 `/opt/follow`：

```bash
ssh root@<服务器IP> "mkdir -p /opt/follow/.local-backups && chmod 700 /opt/follow/.local-backups"

# 离线压缩包模式：上传纯运行版 Compose 文件和镜像包
scp docker-compose.release.yml "tmp/release/follow-full-${TAG}.tar.gz" root@<服务器IP>:/opt/follow/

# （可选）若需要挂载服务器本地音乐目录用于“初始化音乐库”，一并上传：
# scp docker-compose.import.yml root@<服务器IP>:/opt/follow/
```

*(若使用私有镜像仓库模式，仅需上传 `docker-compose.release.yml`，无需上传 `.tar.gz`。)*

### 2. 导入镜像（或登录仓库）

登录服务器进入 `/opt/follow`：

```bash
ssh root@<服务器IP>
cd /opt/follow
```

- **离线压缩包模式**：
  ```bash
  docker load -i "follow-full-<TAG>.tar.gz"
  rm -f "follow-full-<TAG>.tar.gz"

  # 核对已导入的镜像标签
  docker images | grep follow-
  ```
- **私有镜像仓库模式**：
  ```bash
  docker login registry.example.com
  ```

### 3. 生成密钥并配置 `/opt/follow/.env`

先在服务器生成随机强密码和 JWT 密钥（仅含字母数字，避免 `$` 符号在 Docker Compose 中触发变量插值）：

```bash
echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)"
echo "JWT_SECRET=$(openssl rand -hex 32)"
echo "ADMIN_PASSWORD=$(openssl rand -hex 16)"
echo "MINIO_ROOT_PASSWORD=$(openssl rand -hex 24)"
echo "FOLLOW_INSTANCE_ID=$(uuidgen | tr '[:upper:]' '[:lower:]')"
```

写入 `/opt/follow/.env`（注意替换 `<TAG>`、域名与上面生成的强密钥）：

```bash
cat > /opt/follow/.env << 'EOF'
# 与本次构建的 TAG 保持一致
FOLLOW_IMAGE_TAG=v20261208-0000

# 离线 docker load 模式（默认）
FOLLOW_IMAGE_PREFIX=
FOLLOW_IMAGE_PULL_POLICY=never
# 若使用私有镜像仓库，改为下面两行（前缀必须以 / 结尾）：
# FOLLOW_IMAGE_PREFIX=registry.example.com/your-ns/
# FOLLOW_IMAGE_PULL_POLICY=missing

# 若打包时使用了 --include-postgres：
#   - 离线模式：取消下面两行注释
# FOLLOW_POSTGRES_IMAGE=follow-postgres:18
# FOLLOW_POSTGRES_PULL_POLICY=never
#   - 私有镜像仓库模式：使用带仓库前缀的镜像名，且拉取策略设为 missing
# FOLLOW_POSTGRES_IMAGE=registry.example.com/your-ns/follow-postgres:18
# FOLLOW_POSTGRES_PULL_POLICY=missing

POSTGRES_USER=follow
POSTGRES_DB=follow
POSTGRES_PASSWORD=请替换为随机强密码

# 至少 32 字节的高熵随机值
JWT_SECRET=请替换为至少32字节随机密钥

# 服务器稳定公开身份与发现元数据（必填；FOLLOW_INSTANCE_ID 须为持久化 UUID，升级/恢复期间不可修改）
FOLLOW_INSTANCE_ID=请替换为uuidgen生成的UUID
FOLLOW_INSTANCE_NAME=Family Music
FOLLOW_PRIVACY_POLICY_URL=https://music.yourdomain.com/privacy
FOLLOW_TERMS_URL=https://music.yourdomain.com/terms
FOLLOW_SUPPORT_URL=https://music.yourdomain.com/support

# 后端启动时自动初始化/同步的管理员账号（密码 6~128 字符，不含空白与控制字符）
ADMIN_USERNAME=admin
ADMIN_EMAIL=admin@yourdomain.com
ADMIN_PASSWORD=请替换为管理员强密码

MINIO_ROOT_USER=follow
MINIO_ROOT_PASSWORD=请替换为随机强密码

# Docker 内网可信反代网段（宿主机 Nginx -> admin 容器 -> api）
FOLLOW_TRUSTED_PROXY_NETWORK=172.16.0.0/12

# 可选：仅当同时叠加 docker-compose.import.yml 挂载服务器本地音乐目录时启用（目录须已存在）
# FOLLOW_IMPORT_SOURCE_PATH=/data/music-library
EOF
chmod 600 /opt/follow/.env
```

> **配置注意事项**：
> - `ADMIN_PASSWORD` 是后端启动时的权威值：每次 API 启动都会将环境管理员的数据库密码同步为 `.env` 中的值。
> - 任何时候修改 `.env` 后，必须使用 `docker compose -f docker-compose.release.yml up -d` 重建对应容器才会生效；仅执行 `docker compose restart` **不会**重新加载新环境变量。
> - 如果密码中确需包含 `$` 字符，在 `.env` 中必须转义为 `$$`。

### 4. （可选）大容量数据盘存储与本地音乐目录挂载

默认情况下，[docker-compose.release.yml](../docker-compose.release.yml) 使用 Docker 命名卷 `postgres_data`（挂载到容器 `/var/lib/postgresql`，注意 PostgreSQL 18 路径不再是旧版的 `/var/lib/postgresql/data`）和 `minio_data`（挂载到容器 `/data`），存储在 `/var/lib/docker/volumes/`。

- **情况 A：将 MinIO 对象存储放到大容量数据盘（如 `/data/follow/minio`）**
  建议新建独立覆盖文件 `/opt/follow/docker-compose.storage.yml`（避免直接改 `docker-compose.release.yml` 导致日后更新被覆盖）：
  ```bash
  mkdir -p /data/follow/minio
  cat > /opt/follow/docker-compose.storage.yml << 'EOF'
  services:
    minio:
      volumes:
        - /data/follow/minio:/data
  EOF
  ```
  后续所有 `docker compose` 命令追加 `-f docker-compose.storage.yml`（或在首次启动前直接修改 Docker Daemon 的 `data-root` 到数据盘）。

- **情况 B：挂载服务器已有音乐文件夹供“初始化音乐库”扫描**
  使用仓库自带的 [docker-compose.import.yml](../docker-compose.import.yml)，在 `.env` 中配置已存在的宿主机绝对路径 `FOLLOW_IMPORT_SOURCE_PATH`，并在所有 `docker compose` 命令中追加 `-f docker-compose.import.yml`。
  > 源目录会以**只读**模式挂载到 API 容器 `/imports/library`（`create_host_path: false`）。该目录是待扫描的原始曲库，**绝不能**指向 MinIO 的 `/data` 存储目录。无需挂载本地目录时，可直接通过管理后台“导入任务 → 上传电脑文件夹”完成分片断点续传导入（单批上限 100 GiB、单文件上限 2 GiB）。

### 5. 按顺序启动服务并本机验收

```bash
cd /opt/follow

# 校验环境变量与 Compose 合并配置（若有额外覆盖文件请一并加 -f）
docker compose -f docker-compose.release.yml config --quiet

# 若使用私有镜像仓库，先拉取镜像：
# docker compose -f docker-compose.release.yml pull

# 1) 启动 PostgreSQL 与 MinIO，等待两者变为 healthy
docker compose -f docker-compose.release.yml up -d postgres minio
docker compose -f docker-compose.release.yml ps

# 2) 启动 API（自动执行 EF Core 迁移、初始化 MinIO 存储桶与管理员账号、校验 fpcalc 1.6.1）
docker compose -f docker-compose.release.yml up -d api
docker compose -f docker-compose.release.yml logs --tail=100 api

# 3) 确认 api 状态为 healthy 后，再启动管理后台 admin
docker compose -f docker-compose.release.yml up -d admin
docker compose -f docker-compose.release.yml ps

# 4) 服务器本机健康验证
curl --fail http://127.0.0.1:5050/health/ready
echo ""
curl --fail http://127.0.0.1:3000/health
echo ""
curl --fail --head http://127.0.0.1:3000/
```

正常输出特征：
- `http://127.0.0.1:5050/health/ready` 返回 HTTP `200` 及 JSON `{"status":"ready","fingerprintVersion":"1.6.1",...}`；
- `http://127.0.0.1:3000/health` 返回 HTTP `200` 及 `{"status":"healthy",...}`；
- `http://127.0.0.1:3000/` 返回 HTTP `200`（管理后台首页）。

---

## 五、配置 Nginx 反向代理与 HTTPS

### 5.1 宝塔面板 Nginx 配置（推荐步骤与避坑指南）

1. **放行端口**：在云服务器安全组与宝塔「安全」中只放行 `80`、`443`（以及 SSH / 宝塔面板端口），**不要放行 `3000`、`5050`、`5432`、`9000`、`9001`**。
2. **创建纯静态站点**：打开宝塔「网站 → 添加站点」，填写域名（如 `music.yourdomain.com`），PHP 版本选择 **纯静态**，无需创建数据库或 FTP。
3. **申请并开启 SSL**：点击站点「设置 → SSL → Let's Encrypt」，申请免费证书并打开右上角 **强制 HTTPS**。
4. **修改站点配置文件（⚠️ 关键避坑项）**：
   > **不要**使用宝塔「设置 → 反向代理」图形界面生成配置（其默认缓存和匹配规则容易导致音频流、封面图片和上传接口异常）；如之前添加过请先删除，再直接编辑「设置 → 配置文件」。

   打开站点「设置 → 配置文件」，检查并完成以下两步：
   - **第一步：必须删除或注释宝塔默认自带的两段静态资源正则**（否则宝塔会直接去本地 `/www/wwwroot/...` 找文件，导致 `/api/tracks/cover/*.jpg` 和前端 `/assets/*.js`、`/assets/*.css` 全部 404）：
     ```nginx
     # 必须删除或注释宝塔默认生成的以下两段规则：
     # location ~ .*\.(gif|jpg|jpeg|png|bmp|swf)$
     # {
     #     expires      30d;
     #     error_log /dev/null;
     #     access_log /dev/null;
     # }
     #
     # location ~ .*\.(js|css)?$
     # {
     #     expires      12h;
     #     error_log /dev/null;
     #     access_log /dev/null;
     # }
     ```
   - **第二步：在 `server { ... }` 块内添加主反向代理配置**：
     ```nginx
     # 与 admin 容器及后端单次上传限额（500 MiB）保持一致
     # 浏览器文件夹上传按 8 MiB 分片传输，支持单批 100 GiB / 单文件 2 GiB，无需扩大此值
     client_max_body_size 500M;

     location / {
         proxy_pass http://127.0.0.1:3000;
         proxy_http_version 1.1;
         proxy_set_header Connection "";
         proxy_set_header Host $host;
         proxy_set_header X-Real-IP $remote_addr;
         # 单层反代使用 $remote_addr，防止客户端伪造 X-Forwarded-For 绕过限流
         proxy_set_header X-Forwarded-For $remote_addr;
         proxy_set_header X-Forwarded-Proto $scheme;

         # 大音频/分片上传流式透传，避免宿主机 Nginx 落盘缓冲导致超时或占用临时磁盘
         proxy_request_buffering off;
         # 音频流 Range 206 实时透传，关闭缓冲与临时文件，保证拖动进度不卡顿
         proxy_buffering off;
         proxy_max_temp_file_size 0;

         proxy_connect_timeout 60s;
         proxy_read_timeout 660s;
         proxy_send_timeout 660s;
     }
     ```
   - 点击 **保存**（宝塔会自动检查配置语法并重载 Nginx；也可在终端执行 `nginx -t && nginx -s reload` 复核）。
5. **宝塔 WAF / 免费防火墙避坑**：若开启了宝塔 Nginx 防火墙，浏览器文件夹上传的原始二进制分片请求（`PUT /api/admin/music-imports/folder-uploads/.../parts/...`）或大音频上传可能被误拦截（返回 `403` / `444`）。如遇此类拦截，请在 WAF 设置中将 `/api/admin/music-imports/` 与 `/api/tracks/upload` 加入白名单。

### 5.2 纯 Ubuntu 原生 Nginx + Certbot 配置（未安装宝塔）

1. 先创建站点配置 `/etc/nginx/sites-available/follow.conf`：
   ```nginx
   server {
       listen 80;
       listen [::]:80;
       server_name music.yourdomain.com;

       location / {
           return 301 https://$host$request_uri;
       }
   }

   server {
       listen 443 ssl http2;
       listen [::]:443 ssl http2;
       server_name music.yourdomain.com;

       ssl_certificate     /etc/letsencrypt/live/music.yourdomain.com/fullchain.pem;
       ssl_certificate_key /etc/letsencrypt/live/music.yourdomain.com/privkey.pem;
       ssl_protocols       TLSv1.2 TLSv1.3;
       ssl_session_timeout 1d;
       ssl_session_cache   shared:SSL:10m;

       # 可选：确认 HTTPS 长期稳定后开启 HSTS
       add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;

       client_max_body_size 500M;

       location / {
           proxy_pass http://127.0.0.1:3000;
           proxy_http_version 1.1;
           proxy_set_header Connection "";
           proxy_set_header Host $host;
           proxy_set_header X-Real-IP $remote_addr;
           proxy_set_header X-Forwarded-For $remote_addr;
           proxy_set_header X-Forwarded-Proto $scheme;

           proxy_request_buffering off;
           proxy_buffering off;
           proxy_max_temp_file_size 0;

           proxy_connect_timeout 60s;
           proxy_read_timeout 660s;
           proxy_send_timeout 660s;
       }
   }
   ```
2. 申请证书并启用站点：
   ```bash
   # 若尚未申请证书，先用 standalone 或 webroot 方式签发（签发前确保 80 端口可达）
   sudo certbot certonly --nginx -d music.yourdomain.com

   sudo ln -sf /etc/nginx/sites-available/follow.conf /etc/nginx/sites-enabled/follow.conf
   sudo nginx -t
   sudo systemctl reload nginx

   # 验证 Certbot 自动续期定时器
   sudo systemctl status certbot.timer
   ```

### 5.3 进阶网络注意事项

- **自定义 Docker 网段**：如果服务器在 `/etc/docker/daemon.json` 中自定义了 Docker 地址池（非 `172.16.0.0/12`，如 `10.x.x.x` 或 `192.168.x.x`），请查看实际 `web` 网络子网并更新 `.env` 中的 `FOLLOW_TRUSTED_PROXY_NETWORK`：
  ```bash
  docker network inspect follow_web --format '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
  ```
- **前置有 CDN / Cloudflare / 云负载均衡（SLB）**：不要将 `0.0.0.0/0` 写入 `FOLLOW_TRUSTED_PROXY_NETWORK`，也不要直接信任未校验的客户端 `X-Forwarded-For`。应在宿主机 Nginx 配置 `set_real_ip_from <CDN或SLB网段>;` 与 `real_ip_header X-Forwarded-For;`（或 `CF-Connecting-IP`），由 Nginx 还原真实 `$remote_addr` 后再按上述规则转发。

### 5.4 上线后全链路验收

1. **公网接口存活检查**：
   ```bash
   curl --fail https://music.yourdomain.com/health
   curl --fail --head https://music.yourdomain.com/
   ```
2. **浏览器功能验收**：
   - 访问 `https://music.yourdomain.com`，使用 `.env` 中配置的管理员账号登录；确认 DevTools 的 Local Storage / Session Storage 中**不保存**任何 token（认证走 `HttpOnly` Cookie）。
   - 上传一首音频（或通过“导入任务 → 上传电脑文件夹”完成上传并人工复核入库）。
   - 播放音频并拖动进度条，在浏览器 Network 面板确认 `/api/tracks/{id}/stream` 返回 `206 Partial Content`、`Accept-Ranges: bytes` 与 `Content-Range`。
   - 从外部设备确认 `3000`、`5050`、`5432`、`9000`、`9001` 端口均无法直连。

---

## 六、版本更新与平滑升级

> **安全铁律**：严禁在生产环境执行 `docker compose down -v`！`-v` 会直接删除 PostgreSQL 与 MinIO 数据卷，导致所有数据库记录与曲库文件永久丢失。

### 场景 A：日常业务版本更新（最常见，仅更新 `api` + `admin`）

日常业务更新不会重建 `postgres` 与 `minio`，业务数据完全保留。

#### 1. 本地构建新版本镜像

```bash
export TAG="v$(date +%Y%m%d-%H%M)"
echo "New TAG: $TAG"

# 方式 A：离线导出仅包含 api + admin 的轻量升级包
bash scripts/build-release-images.sh --mode update --tag "$TAG"
scp "tmp/release/follow-update-${TAG}.tar.gz" root@<服务器IP>:/opt/follow/

# 方式 B：推送到私有镜像仓库（若采用仓库模式则用此命令代替上面两行）
# bash scripts/build-release-images.sh --mode update --tag "$TAG" --registry registry.example.com/your-ns/
```

> **提示**：若本次代码更新同步修改了仓库根目录的 `docker-compose.release.yml`（例如新增环境变量或健康检查参数），请一并上传并在服务器覆盖前做好备份：
> ```bash
> ssh root@<服务器IP> "cp /opt/follow/docker-compose.release.yml /opt/follow/docker-compose.release.yml.bak"
> scp docker-compose.release.yml root@<服务器IP>:/opt/follow/
> ```

#### 2. 服务器更新前备份数据库并准备新镜像

```bash
ssh root@<服务器IP>
cd /opt/follow

# 1) 更新前强制备份 PostgreSQL（建议每次更新都执行并核验非空）
BACKUP=".local-backups/follow-$(date +%Y%m%d-%H%M%S).dump"
docker compose -f docker-compose.release.yml exec -T postgres sh -lc \
  'exec pg_dump --format=custom --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
  > "$BACKUP"
chmod 600 "$BACKUP"
ls -lh "$BACKUP"

# 2) 导入离线升级包（若使用私有镜像仓库，改为在下一步改完 TAG 后执行 pull）
docker load -i "follow-update-<TAG>.tar.gz"
rm -f "follow-update-<TAG>.tar.gz"
```

#### 3. 切换版本号并按顺序平滑重启

```bash
cd /opt/follow

# 更新 .env 中的 FOLLOW_IMAGE_TAG
sed -i 's/^FOLLOW_IMAGE_TAG=.*/FOLLOW_IMAGE_TAG=<TAG>/' .env
grep '^FOLLOW_IMAGE_TAG=' .env

# 校验配置
docker compose -f docker-compose.release.yml config --quiet

# （仅私有镜像仓库模式执行）拉取新镜像
# docker compose -f docker-compose.release.yml pull api admin

# 1) 先更新 API（自动执行 EF Core 迁移并等待 /health/ready 通过）
docker compose -f docker-compose.release.yml up -d --no-deps api
docker compose -f docker-compose.release.yml logs --tail=100 api

# 2) 确认 api 状态为 healthy 后更新 admin（容器内 Nginx 会自动动态解析新 api 地址）
docker compose -f docker-compose.release.yml up -d --no-deps admin
docker compose -f docker-compose.release.yml ps
docker compose -f docker-compose.release.yml images

# 3) 更新后验收
curl --fail http://127.0.0.1:5050/health/ready
echo ""
curl --fail https://music.yourdomain.com/health
echo ""
```

*(若同时使用了 `-f docker-compose.import.yml` 或 `-f docker-compose.storage.yml`，请在所有 `docker compose` 命令中保持一致的 `-f` 参数列表。)*

### 场景 B：基础设施镜像升级（MinIO / PostgreSQL 变更）

若新版本更新了 `docker/minio/Dockerfile` 中的 MinIO 版本或 `postgres:18` 摘要：
1. 本地打包改为 `--mode full`（需要离线更新 Postgres 时再加 `--include-postgres`）；
2. 同步上传最新的 `docker-compose.release.yml`；
3. 更新前**同时备份 PostgreSQL dump 与 MinIO 数据卷/目录**，再按顺序重启 `postgres` / `minio` -> `api` -> `admin`。

### 场景 C：从含 Redis 的历史版本首次升级

若服务器早先运行过包含 `redis` 服务的旧版 Compose，升级到当前无 Redis 架构时需执行一次清理孤儿容器：

```bash
docker compose -f docker-compose.release.yml up -d --remove-orphans
```

### 清理过期历史镜像

确认新版本稳定运行后，可清理更早的旧镜像以释放磁盘空间（**建议始终保留最近 1~2 个稳定版本**用于秒级回滚）：

```bash
docker images | grep follow-
# 按需删除确认不再需要的旧标签：
# docker rmi follow-api:<旧TAG> follow-admin:<旧TAG>
```

---

## 七、异常回滚步骤

若更新后出现数据库迁移失败、API 健康检查不通过或核心功能异常：

```bash
cd /opt/follow

# 1) 立即停止对外入口与 API（保留数据卷和完整日志）
docker compose -f docker-compose.release.yml stop admin api

# 2) 若新版本包含不兼容的数据库迁移，先恢复更新前备份：
docker compose -f docker-compose.release.yml exec -T postgres sh -lc \
  'exec pg_restore --clean --if-exists --no-owner --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
  < .local-backups/<更新前备份文件名>.dump

# 3) 若曾覆盖 docker-compose.release.yml，按需恢复备份文件：
# cp docker-compose.release.yml.bak docker-compose.release.yml

# 4) 将 FOLLOW_IMAGE_TAG 改回上一稳定版本并重启
sed -i 's/^FOLLOW_IMAGE_TAG=.*/FOLLOW_IMAGE_TAG=<上一个稳定TAG>/' .env
docker compose -f docker-compose.release.yml up -d api
docker compose -f docker-compose.release.yml logs --tail=100 api
docker compose -f docker-compose.release.yml up -d admin

# 5) 回滚后验收
curl --fail http://127.0.0.1:5050/health/ready
echo ""
curl --fail https://music.yourdomain.com/health
```

---

## 八、方案二：服务器直接从源码构建

若希望直接在服务器拉取 Git 仓库并在本机编译镜像（需服务器网络可稳定访问 GitHub/NuGet/npm/MCR 且内存与磁盘充足），可使用仓库根目录的 [docker-compose.yml](../docker-compose.yml)（或内置只读目录挂载的 [docker-compose.prod.yml](../docker-compose.prod.yml)）：

```bash
# 首次部署
cp .env.example .env && chmod 600 .env
# 编辑 .env 替换所有占位密码与密钥后执行：
docker compose config --quiet
bash scripts/verify-docker-config.sh
docker compose build api admin minio
docker compose up -d postgres minio
docker compose up -d api
docker compose up -d admin

# 日常源码更新（更新前同样请先备份 PostgreSQL）
git pull --ff-only origin main
docker compose config --quiet
docker compose build api admin
docker compose up -d --no-deps api
docker compose up -d --no-deps admin
```

宿主机 Nginx 反向代理配置与第五节完全相同。若使用源码直建的 `docker-compose.yml`，且需要在生产反代下保留真实客户端 IP，请额外配置 `ForwardedHeaders__KnownNetworks__0=172.16.0.0/12`（通过覆盖 Compose 文件传入，切勿直接修改被 Git 追踪的默认配置文件）。详细边界与验收项参见 [follow-server/docs/deployment-guide.md](../follow-server/docs/deployment-guide.md)。

---

## 九、日常运维、定时备份与故障排查

### 1. 常用运维命令

```bash
cd /opt/follow

# 查看所有容器运行与健康状态
docker compose -f docker-compose.release.yml ps

# 查看实时日志
docker compose -f docker-compose.release.yml logs -f --tail=200 api
docker compose -f docker-compose.release.yml logs -f --tail=100 admin
docker compose -f docker-compose.release.yml logs -f --tail=100 minio

# 查看磁盘与 Docker 卷占用
df -h
docker system df -v
```

### 2. 定期自动备份（宝塔「计划任务」或 Cron）

可在宝塔面板「计划任务 → 添加任务 → Shell 脚本」（建议每天凌晨执行）填入以下脚本，自动备份数据库并保留最近 14 天：

```bash
#!/usr/bin/env bash
set -euo pipefail

cd /opt/follow
mkdir -p .local-backups
chmod 700 .local-backups

BACKUP=".local-backups/follow-$(date +%Y%m%d-%H%M%S).dump"
docker compose -f docker-compose.release.yml exec -T postgres sh -lc \
  'exec pg_dump --format=custom --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
  > "$BACKUP"
chmod 600 "$BACKUP"

# 自动清理 14 天前的旧备份
find .local-backups -name 'follow-*.dump' -type f -mtime +14 -delete
```

> **重要**：请定期将 `.local-backups`、加密后的 `.env` 以及 MinIO 数据卷/目录同步至异地存储，且**数据库备份与 MinIO 备份应尽量取自同一时间点**，避免元数据与对象文件不一致。

### 3. 常见故障排查速查表

| 现象 | 常见原因 | 排查与解决方法 |
|---|---|---|
| 管理后台登录成功，刷新页面立刻退回登录页 | 未通过 HTTPS 访问，浏览器拒收 `Secure` Cookie | 确认已开启 SSL 与强制 HTTPS，并通过 `https://` 域名访问 |
| 封面图 404 或前端页面白屏（JS/CSS 404） | 宝塔站点配置文件中未删除默认的静态资源正则 | 删除/注释 `.gif\|.jpg\|...` 和 `.js\|.css` 两段 `location` 规则并重载 Nginx |
| 音频无法拖动进度条或加载缓慢 | 宿主机 Nginx 开启了缓冲或代理缓存 | 确认配置了 `proxy_buffering off;`、`proxy_max_temp_file_size 0;` 且未开启宝塔缓存 |
| 上传单曲返回 `413` 或 `504` 超时 | 宿主机 Nginx 限制了请求体体积或读取超时 | 确认配置 `client_max_body_size 500M;`、`proxy_request_buffering off;`、`proxy_read_timeout 660s;` |
| 文件夹上传中途报 `403` / `444` | 宝塔 WAF 误拦截二进制分片 `PUT` 请求 | 查看宝塔 WAF 日志，将 `/api/admin/music-imports/` 与 `/api/tracks/upload` 加入白名单 |
| 文件夹上传提示浏览器不支持校验 / Web Crypto 报错 | 当前页面非安全上下文（非 HTTPS 且非 `localhost`） | 必须通过 HTTPS 域名打开管理后台 |
| `api` 容器持续 `unhealthy` 或 `/health/ready` 返回 `503` | `JWT_SECRET` 不足 32 字节、数据库连接失败、MinIO 未就绪、`ADMIN_PASSWORD` 不合规或 `fpcalc 1.6.1` 异常 | 执行 `docker compose -f docker-compose.release.yml logs --tail=200 api` 定位具体报错 |
| 修改 `.env`（如管理员密码）后未生效 | 使用了 `docker compose restart` 而非 `up -d` | 执行 `docker compose -f docker-compose.release.yml up -d --no-deps api` 重建容器 |
| 多名家庭成员频繁触发 `429` 限流 | `FOLLOW_TRUSTED_PROXY_NETWORK` 未覆盖实际 Docker `web` 子网或 Nginx 未透传 `X-Forwarded-For` | 核对 `docker network inspect follow_web` 子网与 Nginx `X-Forwarded-For` 配置 |

---

## 十、本地运行验收与 Flutter Release 客户端打包

### 1. 本机完整 Docker 栈预览

在开发机仓库根目录配置 `.env` 后：

```bash
# 如需清理历史 Follow 容器后全新重建（不删除业务数据卷）
docker compose down --remove-orphans
docker compose build api admin minio
docker compose up -d
```

- 管理后台本地地址：`http://127.0.0.1:3000`（建议使用 Chrome / Edge 访问：认证 Cookie 带 `Secure` 标记，Chromium 将 `127.0.0.1` / `localhost` 视为安全上下文，而部分浏览器在非 HTTPS 下会拒收 `Secure` Cookie）。
- API 就绪探针：`http://127.0.0.1:5050/health/ready`。

### 2. Flutter Release 客户端打包

Release 客户端登录页的“服务器地址”支持设置和保存 HTTPS Origin，例如 `https://music.yourdomain.com`。地址不能包含凭据、路径、查询参数或片段。切换服务器会清除本机的登录状态。打包时可用 `--dart-define=API_URL=...` 设置首次启动的默认地址，之后更换地址无需重新打包。

```bash
cd follow

# Android APK（直接安装分发）
fvm flutter build apk --release --dart-define=API_URL=https://music.yourdomain.com

# Android App Bundle（应用商店分发）
fvm flutter build appbundle --release --dart-define=API_URL=https://music.yourdomain.com

# macOS / iOS / Windows（按目标平台在对应系统构建，iOS/macOS 真机分发需在 Xcode 完成签名）
# fvm flutter build macos --release --dart-define=API_URL=https://music.yourdomain.com
# fvm flutter build ipa --release --dart-define=API_URL=https://music.yourdomain.com
# fvm flutter build windows --release --dart-define=API_URL=https://music.yourdomain.com
```

## 存储与曲库模式

| 曲库模式 | 源码构建 | 已发布镜像 |
| --- | --- | --- |
| MinIO 托管 | `docker-compose.yml` | `docker-compose.release.yml` |
| 本地目录托管 | `docker-compose.local.yml` | `docker-compose.release.local.yml` |
| 只读曲库 | 本地托管配置加 `docker-compose.direct.yml` | 发布镜像本地托管配置加同一个直读覆盖文件 |

本地目录托管将音频、封面和歌词保存到 `follow_storage` 卷，使用 PostgreSQL 存储曲库索引。直读模式同样使用该卷保存封面等托管资源。首次启动前在 `.env` 配置已有的宿主机音乐目录 `FOLLOW_MUSIC_LIBRARY_PATH`，并赋予 API 容器用户读取文件及遍历目录的权限。

约 30 GB 的家庭曲库建议在 `.env` 设置 `FOLLOW_LIBRARY_COMPUTE_SHA256=true`（容器内对应 `Library__ComputeSha256OnScan=true`）。启用后的第一次同步会读取已有文件以补算哈希，后续增量同步只读取新增或有变化的文件。SHA-256 用于识别字节完全相同的移动文件。若需改标签并移动文件，先在原路径改标签并同步，再移动并同步，便可按更新后的哈希保留原曲目 ID。

增量同步保留后台手工编辑的标题、艺术家和专辑，以及手工上传的封面。“强制以文件标签覆盖”会重新读取全部文件，覆盖这些内容并解除相应曲目的手工锁定。

- **封面**：后来放入或替换的 `cover.jpg` 等目录封面会在下一次增量同步时生效，无需全量扫描。
- **专辑归组**：文件带有专辑艺术家（Album Artist）标签时以标签为准。缺少该标签时，同一目录内的同名专辑会合并为一张，不会因客串歌手而拆分；没有主要艺术家的合辑归入「群星」。混放多张专辑的目录只合并主要艺术家相同的曲目。
- **改标签后的空条目**：曲目全部移走的旧专辑和旧艺术家会自动删除；填写过简介等资料的艺术家会保留。
- **忽略的文件**：同步记录会按原因列出未收录的文件，APE、WMA、DSF 等暂不支持的音频、CUE 整轨和符号链接会单独提示并给出路径。

音乐目录变为空目录时（外置硬盘断开后常见），无论曲库大小，同步都会停止且不标记缺失，`/health/ready` 返回 503，客户端提示音乐硬盘未连接。此外，默认有效曲目至少 20 首且本次将新增缺失的比例达到 30% 时，直读扫描会停止并保存熔断记录。可用 `FOLLOW_LIBRARY_MISSING_MIN_TRACKS` 和 `FOLLOW_LIBRARY_MISSING_PERCENT` 调整阈值。同步记录会显示受影响的曲目数量和示例路径，核实挂载及删除范围后，可从同步页显式确认本次缺失标记。

Follow 采用**仅限邀请注册（Invitation-Only）**模型，无公开注册入口；管理员通过管理后台创建一次性邀请链接或二维码供家庭成员加入。部署环境管理员的密码通过部署配置更新并在重启时同步。

```bash
docker compose -f docker-compose.local.yml -f docker-compose.direct.yml up -d --build
```

管理后台的「曲库同步」可触发增量扫描或重新读取全部标签。每次提交会返回任务 ID，页面可用同一个链接查询排队、运行和最终结果。服务重启后继续处理排队任务，已开始但被意外中断的任务会记录为失败。源文件在容器内以只读方式挂载。只有已成功扫描的目录才会判定文件缺失，无法读取的文件或目录保留原有曲目状态。可用 `FOLLOW_LIBRARY_STARTUP_SCAN` 控制启动扫描，用 `FOLLOW_LIBRARY_SCAN_INTERVAL_MINUTES` 控制周期扫描，设为 0 时关闭周期扫描。

部署时选定曲库模式。替换存储配置前需备份数据库及媒体，并迁移已有对象键对应的文件。更换配置本身不会搬运媒体。

### 旁车歌词与 LRCLIB

把 `.lrc` 放在同名音频文件旁。直读曲目从源目录读取歌词，服务器目录导入和浏览器文件夹上传会保存歌词副本。支持 UTF-8、带 BOM 的 UTF-16 和 GB18030。手工上传或明确采用的替换版本优先于目录里的歌词。

如需在后台搜索和补全缺失歌词，将 `FOLLOW_LRCLIB_ENABLED=true` 加入 Compose 环境文件。周期自动补全可另行开启 `FOLLOW_LRCLIB_AUTO_FETCH=true`。启用后服务器将曲名、艺术家、专辑及必要的时长发送到 LRCLIB。

### 按需转码

API 镜像内的 FFmpeg 支持原始音质直通，以及 AAC 256、192、128 kbps 三档。首次播放会生成可寻址的 M4A 缓存。服务端默认最多同时处理 2 路转码（单任务默认限制 2 线程，断开后保留 15 秒宽限期避免 `HEAD` 探测或拖动进度反复重启转码），磁盘缓存默认上限为 4 GiB（叠加 `docker-compose.macmini.yml` 时默认收敛为 2 GiB）。可在 Compose 环境文件中使用 `FOLLOW_TRANSCODING_ENABLED=false` 关闭。通过 `Transcoding__CacheDirectory` 可指定 API 容器内的独立可写目录。

在线播放音质不是「原始」时，客户端会在歌曲开始约 2 秒后请服务器提前转码队列中的后两首（`POST /api/tracks/prepare`），切歌时通常无需再等待转码。该操作只占用服务器 CPU，不消耗客户端流量，与「预加载下一首」开关无关。提前转码同一时间只处理一首，仅在没有人等待转码时启动；转码名额不足时会让给正在等待的听众，稍后重新转码。结果写入同一磁盘缓存，播放后保留，空间不足时优先删除最久未使用的文件。

Flutter 的设置分别保存在线播放与下载音质。已下载文件按其实际格式播放。

### 缓存容量与歌曲预缓存

管理后台「音频缓存」可以调整转码缓存容量，并让服务器提前转码指定歌曲，保存后立即生效，无需重启：

- **缓存容量**：后台保存的数值优先于 `Transcoding__MaxCacheBytes`，选择「部署默认」即恢复使用部署配置。最小 512 MB，不能超过缓存磁盘可提供的空间；改小时会立即删除多出的缓存文件，原始音乐不受影响。
- **预缓存歌曲**：可上传歌单（TXT、CSV、TSV、M3U/M3U8，最多 5000 首）、搜索添加，或自动预缓存所有用户收藏的歌曲。歌单先与曲库匹配，确认后才加入。
- **预缓存音质**：默认 192 kbps，可多选。只对客户端选择了相同在线播放音质的听众有效；「原始」音质直接播放原文件，不使用缓存。

预缓存最多占用容量的 80%，其余留给随机点播；放不下的歌曲会标为「容量不足」，不会互相挤占。清理时优先删除不在预缓存中的文件。转码逐首进行，仅在没有人等待转码时启动，并会让给正在等待的听众。缓存磁盘剩余不足 1 GB 时自动暂停。服务器每 30 分钟复查一次，被替换的音频会自动重新转码。

不同部署模式的处理方式：

| 模式 | 读取原文件 | 注意事项 |
|---|---|---|
| MinIO 托管 | 转码前临时复制到缓存磁盘，完成后删除 | 缓存磁盘需额外容纳一首原文件；MinIO 不可用时暂停，恢复后自动继续 |
| 本地文件夹托管 | 直接读取 `Storage:LocalRoot`，不产生副本 | 缓存与音乐同盘时会占用音乐的可用空间，可用 `Transcoding__CacheDirectory` 改到其他磁盘 |
| 直读音乐目录 | 直接读取只读挂载，缓存写在目录之外 | 硬盘断开时暂停且不会把歌曲记为失败，重新连接后自动继续；歌单支持目录内的相对路径 |

---

## 十一、Mac mini（Apple Silicon 8G/256G）本地直读 + 云服务器域名中转部署指南

适用于在家庭 **Mac mini M2（8 GB 内存 / 256 GB SSD）** 上直接读取本地音乐目录（零冗余拷贝），并通过一台公网云服务器域名中转 HTTPS 流量以供外网随时听歌的场景。

### 1. 网络拓扑

```text
外网手机 / 桌面 Follow 客户端 / 浏览器管理后台
                 │ HTTPS (443)
   云服务器 Nginx（TLS 终结 + 反向代理 + 真实 IP 透传）
                 │ FRP TCP 隧道 / WireGuard / Tailscale
   Mac mini 宿主机 127.0.0.1:3000（admin 容器 Nginx）
                 │ Docker 内网 web
   api:5000（.NET 10 + FFmpeg 按需转码，arm64 原生运行）
                 │ 只读挂载 /music（本机或外接硬盘音乐目录）
   postgres:5432（仅元数据索引，内存受限 512 MB）
```

### 2. Mac mini 本机准备与启动

1. **容器运行时建议**：在 8 GB 内存的 Mac mini 上，强烈推荐使用 **OrbStack**（常驻内存显著低于 Docker Desktop，且挂载 macOS 目录的扫描速度更快）；若使用 Docker Desktop，请在设置中启用 **VirtioFS** 并将虚拟机内存上限设为 **2.5~3 GB**。
2. **系统电源与目录权限（关键）**：
   - 在「系统设置 → 节能」开启 **显示器关闭后防止自动休眠** 与 **断电后自动启动**。
   - API 容器以非 root 用户 **`UID 1654` (`$APP_UID`)** 运行。macOS 默认的 `~/Music` 权限为 `0700`、AirDrop/浏览器下载文件常为 `0600`，会导致容器扫描不到或报 `Permission denied`。**建议将音乐放在独立目录**（如 `/Users/你的用户名/FollowMusic` 或外接 SSD，并在外接卷「显示简介」中勾选「忽略此宗卷上的所有权」），并在首次启动或新增一批文件后确保其他用户可读/可遍历：
     ```bash
     chmod -R a+rX "/Users/你的用户名/FollowMusic"
     ```
   - 若将音乐放在 `~/Music`、`~/Desktop`、`~/Documents` 或外接移动硬盘，请在 macOS「系统设置 → 隐私与安全性」中确保 OrbStack / Docker Desktop 已被授予对应的文件夹或**可移动宗卷 / 完全磁盘访问**权限。
3. **准备 `.env`**：复制 `.env.example` 为 `.env`（`chmod 600 .env`），填写强密码、`JWT_SECRET`、`ADMIN_*`、**5 个必填实例发现变量**以及你的音乐目录路径（`FOLLOW_INSTANCE_ID` 可在终端执行 `uuidgen | tr '[:upper:]' '[:lower:]'` 生成后长期保留）：
   ```dotenv
   FOLLOW_INSTANCE_ID=请替换为uuidgen生成的UUID
   FOLLOW_INSTANCE_NAME=Family Music
   FOLLOW_PRIVACY_POLICY_URL=https://music.yourdomain.com/privacy
   FOLLOW_TERMS_URL=https://music.yourdomain.com/terms
   FOLLOW_SUPPORT_URL=https://music.yourdomain.com/support

   FOLLOW_MUSIC_LIBRARY_PATH=/Users/你的用户名/FollowMusic
   FOLLOW_LIBRARY_COMPUTE_SHA256=true
   ```
   - 直读模式现已支持 **`.mp3`、`.flac`、`.wav`、`.aac`、`.ogg`、`.m4a`、`.opus`、`.aiff`/`.aif`**，会自动忽略 macOS 生成的 `._*` AppleDouble 资源分叉、`.DS_Store`、`__MACOSX` 等隐藏元数据。
   - 若音频文件无内嵌封面，同步时会自动回退读取同目录的 `cover` / `folder` / `front` / `album`（`.jpg`/`.jpeg`/`.png`/`.webp`）；同名 `.lrc` 旁车歌词已兼容 macOS APFS 的中文/日文 NFD 文件名。
4. **原生 `arm64` 构建并启动**（叠加 [docker-compose.macmini.yml](../docker-compose.macmini.yml) 自动启用容器内存上限、`.NET GC 60%` 堆硬限制为 FFmpeg 留出原生内存空间、数据库连接池上限 `35`、日志轮转、PostgreSQL 低内存参数、2 GiB 转码缓存上限、双网段可信反代与外网友好限流）：
   ```bash
   docker compose \
     -f docker-compose.local.yml \
     -f docker-compose.direct.yml \
     -f docker-compose.macmini.yml \
     up -d --build
   ```
   - 可在 `.env` 中加入以下一行，之后直接使用 `docker compose up -d --build`、`docker compose logs api` 等命令即可，不必每次重复三个 `-f` 参数。本章后续命令均以此为前提：
     ```dotenv
     COMPOSE_FILE=docker-compose.local.yml:docker-compose.direct.yml:docker-compose.macmini.yml
     ```
   - 三个容器总内存上限约 **1.64 GB**（`api 1g` + `postgres 512m` + `admin 128m`），且日志限制单文件 10 MB × 3 份，防止挤占 256 GB 硬盘。
   - **本机预览浏览器注意**：管理后台认证 Cookie 带 `Secure` 标记。本机通过 `http://127.0.0.1:3000` 访问时请使用 **Chrome / Edge**；macOS **Safari** 以及局域网非 HTTPS IP（如 `http://192.168.x.x:3000`）会拒收 `Secure` Cookie，外网及 Safari 请务必通过云服务器的 **HTTPS 域名**访问。
   - `docker-compose.macmini.yml` 默认同时信任 `172.16.0.0/12` 与 `192.168.0.0/16`（覆盖标准 Docker、OrbStack 及 Docker Desktop for Mac 在 `follow_local` 与 `follow_web` 双网段的反代跳点）。若你的自定义网段不在此范围内，可通过 `docker network inspect follow_web follow_local --format '{{.Name}}: {{range .IPAM.Config}}{{.Subnet}}{{end}}'` 查看，并在 `.env` 中通过 `FOLLOW_TRUSTED_PROXY_NETWORK` / `FOLLOW_TRUSTED_PROXY_NETWORK_EXTRA`（也支持逗号分隔多个 CIDR）配置。

### 3. 外接硬盘与断电重启

音乐放在外接硬盘时，Mac mini 重启后硬盘可能晚于 Docker 挂载。此时 API 容器会因找不到音乐目录而启动失败，且 Docker 不会重试。仓库提供了一个守护任务，每分钟检查一次，硬盘就绪后自动启动 API：

```bash
scripts/macmini/install-library-watcher.sh
```

- 硬盘重新连接后，如果容器仍读不到音乐，守护任务会重启 API（间隔至少 10 分钟，最多 3 次）。硬盘在线时手动停止的 API 不会被重新启动。
- 日志位于 `~/Library/Logs/follow-library-watcher.log`。更新代码后重新执行上面的命令即可更新，加 `--uninstall` 可移除。项目目录移动后也需要重新安装。
- **自动登录**：OrbStack、Docker Desktop 和守护任务都在用户登录后才运行。要在断电恢复后无人值守启动，需在「系统设置 → 用户与群组」开启自动登录，并让 OrbStack / Docker Desktop 随登录启动。开启 FileVault 时无法自动登录，重启后需要手动输入一次密码，请自行权衡安全与便利。
- 硬盘离线期间，曲目、收藏和播放列表都会保留，已下载到客户端的歌曲仍可播放。请勿在此时确认缺失标记。
- 如果你确实清空了音乐目录，`docker compose up -d` 会因 API 未就绪而不启动管理后台。可执行 `docker compose up -d --no-deps admin` 启动后台，再到「曲库同步」确认缺失。

### 4. 备份与恢复

音乐文件由你自行备份。Follow 自身的数据分为两部分，缺一不可：PostgreSQL（账号、收藏、播放列表、手工编辑）和 `follow_storage` 卷（封面与歌词）。在项目目录执行：

```bash
#!/usr/bin/env bash
set -euo pipefail
umask 077
mkdir -p .local-backups
STAMP=$(date +%Y%m%d-%H%M%S)

docker compose exec -T postgres sh -c \
  'exec pg_dump --format=custom --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
  > ".local-backups/follow-$STAMP.dump"
docker compose run --rm --no-deps -T --entrypoint tar api \
  -C /var/lib/follow/storage -czf - . > ".local-backups/storage-$STAMP.tar.gz"

# 核验备份可以读取
docker compose exec -T postgres pg_restore --list < ".local-backups/follow-$STAMP.dump" > /dev/null
tar -tzf ".local-backups/storage-$STAMP.tar.gz" > /dev/null
ls -lh .local-backups/*"$STAMP"*
```

请把 `.local-backups` 和加密后的 `.env` 复制到另一块硬盘或其他设备。Time Machine 只会备份这些导出的文件，不能代替上述步骤，因为直接复制运行中的数据库文件可能无法恢复。每次更新 Follow 前都应先备份。

恢复会**覆盖当前数据**，请先确认文件名。在新机器上需先准备好 `.env` 并执行 `docker compose up -d postgres`：

```bash
#!/usr/bin/env bash
set -euo pipefail
STAMP=替换为备份时间，例如20261222-030000

docker compose stop api admin
docker compose exec -T postgres sh -c \
  'exec pg_restore --clean --if-exists --no-owner --exit-on-error --single-transaction --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
  < ".local-backups/follow-$STAMP.dump"
docker compose run --rm --no-deps -T --entrypoint tar api \
  -C /var/lib/follow/storage -xzf - < ".local-backups/storage-$STAMP.tar.gz"
docker compose up -d
```

### 5. 云服务器隧道与 Nginx 反向代理

推荐使用 **FRP（TCP 模式）** 或 **Tailscale / WireGuard** 将云服务器与 Mac mini 的 `127.0.0.1:3000` 打通（**不建议**在 FRP 中再套一层 HTTP 代理，以免出现多层 `X-Forwarded-For` 导致真实客户端 IP 识别失效）：

- **示例：Mac mini 侧 `frpc.toml`（TCP 隧道映射到云服务器本机 `127.0.0.1:13000`）**：
  ```toml
  serverAddr = "你的云服务器IP"
  serverPort = 7000
  auth.token = "替换为高强度随机令牌"

  [[proxies]]
  name = "follow-web"
  type = "tcp"
  localIP = "127.0.0.1"
  localPort = 3000
  remotePort = 13000
  ```
  *(注意：云服务器 `frps.toml` 建议配置 `proxyBindAddr = "127.0.0.1"`，且云安全组**不要**对外放行 `13000` 端口，仅在本机供 Nginx 反向代理使用。若改用 WireGuard / Tailscale 组网，因 `docker-compose.local.yml` 默认将 `admin` 仅绑定在 `127.0.0.1:3000`，可在 Mac mini 上用 `tailscale serve` 或仅绑定到隧道网卡 IP，切勿绑定 `0.0.0.0`。)*

- **云服务器 Nginx（以 `127.0.0.1:13000` 为上游，WireGuard/Tailscale 则改为 Mac mini 的内网隧道 IP:3000）**：
  ```nginx
  # 可选：在 http { ... } 块定义封面缓存区，大幅减少跨网回源封面流量
  # proxy_cache_path /var/cache/nginx/follow_covers levels=1:2 keys_zone=follow_covers:10m max_size=512m inactive=7d use_temp_path=off;

  server {
      listen 443 ssl http2;
      server_name music.yourdomain.com;

      ssl_certificate     /etc/letsencrypt/live/music.yourdomain.com/fullchain.pem;
      ssl_certificate_key /etc/letsencrypt/live/music.yourdomain.com/privkey.pem;

      client_max_body_size 500M;

      # 封面图片：允许客户端与可选云端缓存，减少 Mac mini 上行回源
      location ^~ /api/tracks/cover/ {
          proxy_pass http://127.0.0.1:13000;
          proxy_http_version 1.1;
          proxy_set_header Connection "";
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $remote_addr;
          proxy_set_header X-Forwarded-Proto $scheme;
          # 若已在 http 块启用 proxy_cache_path，可取消以下两行注释：
          # proxy_cache follow_covers;
          # proxy_cache_valid 200 24h;
      }

      # 其余 API、音频流与管理后台 SPA：严禁代理缓冲，确保 Range 206 拖动流畅
      location / {
          proxy_pass http://127.0.0.1:13000;
          proxy_http_version 1.1;
          proxy_set_header Connection "";
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $remote_addr;
          proxy_set_header X-Forwarded-Proto $scheme;

          proxy_request_buffering off;
          proxy_buffering off;
          proxy_max_temp_file_size 0;

          proxy_connect_timeout 60s;
          proxy_read_timeout 660s;
          proxy_send_timeout 660s;
      }
  }
  ```

### 6. 外网听歌省流建议

- **开启客户端按需转码**：在 Flutter 客户端「设置 → 音质」中，将在线播放音质设为 **192 kbps（标准/高）** 或 **128 kbps（省流）**。相比直接传输 30~50 MB 的无损 FLAC，流量消耗降低约 **80%~88%**，在 2~5 Mbps 带宽的轻量云服务器上也能快速起播、拖动不卡顿。管理后台试听播放器也支持一键切换「原始 / 192k」并自动在 Safari 等不支持 OGG/Opus 的浏览器中回退转码流。
- **验证真实 IP、在线会话与音频拖动**：上线后通过 `https://music.yourdomain.com` 登录管理后台，点击右上角管理员菜单的「**在线会话**」应显示你的外网真实 IP 而非 `172.x.x.x`（并支持单设备下线、全设备下线与「修改密码」）；播放歌曲拖动进度条时 Network 面板应返回 `206 Partial Content`。
- **直读曲库日常维护**：删除硬盘曲目并同步后，可在管理后台「曲目管理」切换「仅缺失曲目」并点击「**清理全部缺失曲目**」清理失效索引。该操作不受当前搜索和筛选影响，会一并删除这些曲目的收藏、播放列表条目和播放记录。清理前会逐一检查硬盘，文件仍在或无法确认的曲目会保留，硬盘离线时拒绝执行；手工编辑过的直读曲目也会显示「元数据已锁定」并支持在编辑弹窗内单首解除锁定。
