# Follow 家庭音乐服务部署指南

> **当前处于开发阶段**：每次部署都从空数据库开始，版本之间不迁移数据，也不提供备份、升级或回滚流程。

本文描述当前仓库的本机 Compose 边界以及上线要求：仓库不再内置 TLS 网关；网页管理后台与 API 仍必须通过运维提供的 HTTPS origin 对外服务。PostgreSQL 与 MinIO 不作为家庭网络中的独立服务暴露。

> **Ubuntu 24 (`x86_64`) + 宝塔面板 / 本地跨架构预构建镜像部署教程**，请直接参阅根目录文档：[docs/deployment.md](../../docs/deployment.md)（配合 `docker-compose.release.yml` 与 `scripts/build-release-images.sh`）。

## 1. 网络边界

```text
家庭浏览器 / Follow App
          |
   运维提供的 HTTPS 入口
          |
  127.0.0.1:3000 Admin Nginx
      /api       其他路径
       |          Admin SPA
   API:5000（Docker 内网）
       |
 PostgreSQL / MinIO（Docker 内网）

Android Emulator Debug -- HTTP 10.0.2.2:5050 --> API
```

根目录 `docker-compose.yml` 的端口策略：

| 服务 | 宿主机端口 | 作用域 |
|---|---:|---|
| API | `127.0.0.1:5050` | 本机诊断与 Android Emulator Debug |
| PostgreSQL | 无宿主机端口 | 通过 `docker compose exec postgres ...` 维护 |
| Admin | `127.0.0.1:3000` | 本机管理后台；Nginx 将 `/api/*` 代理到内部 API |
| MinIO API / Console | 无 | 仅 API 容器访问 |

不要为 MinIO 增加 `ports`，也不要让 App 或浏览器持有 MinIO 地址和密钥。封面与音频均通过受约束的 API 路由访问。

## 2. 前置条件

- Docker Engine 与 Docker Compose v2
- 一台在家庭网络中地址稳定的主机
- 上线时使用的真实域名和公共可信 TLS 证书
- 能转发到宿主机 `127.0.0.1:3000` 的独立 HTTPS 反向代理或负载均衡器

本地 Docker 健康检查使用 `http://127.0.0.1:5050`。手机、浏览器或其他电脑不得直接访问本地 HTTP 端口；上线客户端编译时的 `API_URL` 必须使用运维提供的真实 HTTPS origin。

## 3. 配置

在仓库根目录执行：

```bash
cp .env.example .env
chmod 600 .env
```

至少替换以下值：

```dotenv
POSTGRES_USER=follow
POSTGRES_DB=follow
POSTGRES_PASSWORD=使用随机生成的数据库强密码

JWT_SECRET=至少32字符的高熵随机值

ADMIN_USERNAME=admin
ADMIN_EMAIL=admin@example.com
ADMIN_PASSWORD=6至128个字符且不含空白或控制字符的密码

MINIO_ROOT_USER=follow
MINIO_ROOT_PASSWORD=使用随机生成的对象存储强密码
```

Admin 与 API 共享 `internal` web 网络，Admin Nginx 只代理 `/api/*`；API、PostgreSQL 与 MinIO 共享独立的 `internal` data 网络。宿主机端口显式绑定 `127.0.0.1`，不能改成 `0.0.0.0` 作为上线捷径。Compose 默认信任 Docker 自动分配的 `172.16.0.0/12` 与 `192.168.0.0/16`；使用其他地址池时，在 `.env` 中设置 `FOLLOW_TRUSTED_PROXY_NETWORK`。

不要提交 `.env`。环境管理员密码是启动配置的权威值；修改后重启 API 会使环境管理员的数据库密码同步更新。

## 4. 部署前门禁

先验证配置和构建，不启动任何服务：

```bash
docker compose config --quiet
bash scripts/verify-docker-config.sh
docker compose build api admin minio
```

任何一步失败都应停止。

MinIO 社区镜像仓库当前无法公开拉取，项目通过 `docker/minio/Dockerfile` 构建官方 `RELEASE.2025-10-15T17-29-55Z` 源码。源码归档校验 SHA-256，构建与运行基础镜像固定摘要，并保留上游 LICENSE/NOTICE。首次构建需要访问 GitHub、Go 模块代理和 Alpine 软件源，耗时会增加；后续复用 Docker 构建缓存。根目录、开发依赖与后端独立 Compose 使用同一构建配置。

## 5. 启动全新部署

以下命令会**永久删除**本机这套服务的账号、曲库和上传文件，然后从空数据库启动。首次部署时没有旧数据，命令相同：

```bash
docker compose down --volumes --remove-orphans
docker compose up -d --wait
docker compose logs --tail=200 api
```

API 启动时自动创建数据库结构、存储桶与管理员账号。`/health/ready` 会检查 PostgreSQL、对象存储以及音频指纹工具（只读曲库模式检查音乐目录），全部正常后管理后台才会启动。

## 6. 配置生产 HTTPS 入口

仓库不绑定具体网关产品。生产环境必须由宿主机或基础设施提供以下能力：

- 使用真实域名和公共可信证书监听 HTTPS `443`；
- 把请求转发到 `127.0.0.1:3000`，由 Admin Nginx 继续分流静态页面和 `/api/*`；
- 保留 Range、Authorization、Cookie 与请求体流，不缓存认证 API 或音频响应；
- 只在明确配置可信代理后传递并信任 `X-Forwarded-For` / `X-Forwarded-Proto`；
- 禁止从公网直接连接 `3000`、`5050`、PostgreSQL 或 MinIO。

Release App 只接受 HTTPS，不安装或注入仓库私有 CA。证书部署与续期由选定的生产网关负责。

## 7. 验收

在服务器本机验证容器与 API：

```bash
docker compose ps
curl --fail http://127.0.0.1:5050/health/ready
curl --fail http://127.0.0.1:3000/health
curl --fail --head http://127.0.0.1:3000/
```

在家庭设备上验证生产 HTTPS 入口：

```bash
curl --fail https://music.home.arpa/health
curl --fail --head https://music.home.arpa/
```

然后执行产品验收：

1. 管理后台登录；开发者工具中不得出现保存在 Local Storage / Session Storage 的 token。
2. 同一账号登录两台设备，能看到两个独立会话；撤销其中一个不会影响另一个。
3. 注销后旧 Access Token 立即失效，旧 Refresh Token 不能再次换取 token。
4. 对登录与刷新接口做短时重复请求，确认返回限流响应，而不是继续消耗密码校验或数据库资源。
5. 上传一首音乐，浏览器 Network 中播放请求应带 `Range`；服务端返回 `206`、`Accept-Ranges: bytes` 和正确的 `Content-Range`。
6. 删除曲目后数据库引用立即消失；对象清理任务最终删除音频、封面与歌词。重复执行清理任务应保持成功。
7. Member 不能修改其他用户的公开播放列表；列表分页连续读取时不重复、不跳项。
8. 从家庭网络另一台机器确认 9000/9001 无法连接，MinIO Console 不可见。

## 8. 日志与排查

```bash
docker compose logs --tail=200 api
docker compose logs --tail=200 minio
curl http://127.0.0.1:5050/health/ready
```

`/health/ready` 返回 `503` 时，响应中的 `errorCode` 会指出不可用的依赖。修正后按第 5 节重新部署。

## 9. 本地开发例外

Vite 开发服务器只使用相对 `/api`，由 `follow-admin/vite.config.ts` 代理到本机 API。Flutter Android Debug 默认通过官方 Emulator 宿主机别名直连 `http://10.0.2.2:5050`，不需要启动参数；Android 网络策略只对 Debug 的这个地址放行 HTTP。Profile、Release 和所有非本地 origin 仍强制 HTTPS。

这些开发例外不能复制到家庭部署配置，也不能把绝对 API origin 编译进管理后台。
