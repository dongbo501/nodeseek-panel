# 部署与维护

## 从旧版迁移

新版只需要 [`compose.yaml`](../compose.yaml)。新安装可直接按[单文件部署](../README.md#单文件部署)启动。旧版用户请先备份数据，保留原来的项目名和 `nodeseek-data` 卷，以免因目录名变化而创建空卷。

在原部署目录中更新 `compose.yaml`，按需把旧 `.env` 的值迁移到本地文件。首次执行 `docker compose up -d` 前请核对以下设置。

| 旧设置 | `compose.yaml` 中的位置 |
| --- | --- |
| `ADMIN_PASSWORD` | `environment.ADMIN_PASSWORD`。旧版通过环境变量设置的密码没有写入数据卷，若要沿用请显式填写 |
| `IMAGE_VARIANT` | `image` 末尾的 `:latest` 或 `:slim` |
| `BIND_ADDRESS` 和 `PORT` | `ports` 中的主机地址和主机端口，例如 `"127.0.0.1:18081:8080"` |
| `HOST_DNS` | 按需启用 `dns` 并填写原地址。默认使用 Docker DNS |
| `COOKIE_SECURE` | `environment.COOKIE_SECURE`，使用 HTTPS 时填 `"true"` |

迁移完成后可以将旧文件移出部署目录。请保护含密码的本地文件，更新镜像时直接执行 `docker compose pull` 和 `docker compose up -d`，无需覆盖本地配置。

## 数据目录

Compose 默认使用命名卷，容器内路径 `/data`：

| 文件 | 用途 |
| --- | --- |
| `config.json` | Cookie、签到配置、Bark 地址 |
| `history.sqlite3`（及 WAL 文件） | 执行历史、持久化计划 |
| `session.key` | 管理面板会话签名密钥 |
| `auth.json` | 未提供 ADMIN_PASSWORD 时生成的管理密码哈希 |

所有文件都属于 UID/GID `10001:10001`。容器浏览器使用 `/tmp` 临时资料目录，导入、手工关闭或 10 分钟超时后清理；容器重启会结束浏览器会话。

如需在 NAS 使用绑定目录，把 Compose 的 volumes 改为 `./data:/data`，先建立并授权：

```bash
mkdir -p data
sudo chown -R 10001:10001 data
sudo chmod 700 data
```

## 宿主机 DNS

默认使用 Docker 的 DNS 配置，通常无需修改。若需指定宿主机 DNS，在 `compose.yaml` 的 `services.nodeseek` 下取消以下两行的注释。

```yaml
    dns:
      - "172.17.0.1"
```

`172.17.0.1` 是常见的 Linux Docker 网桥地址。请根据实际情况改为容器可达的 DNS 服务器 IP。宿主机需在该地址监听 TCP 和 UDP 的 53 端口，并允许来自容器网段的请求。容器自己的 `127.0.0.1` 无法访问宿主机上的 DNS。

修改后重建容器并检查解析结果。

```bash
docker compose up -d
docker inspect nodeseek-panel --format '{{json .HostConfig.Dns}}'
docker compose exec nodeseek python -c "import socket; print(socket.getaddrinfo('www.nodeseek.com', 443))"
```

容器中的 `/etc/resolv.conf` 仍可能显示 Docker 内置 DNS `127.0.0.11`，它会转发外部域名查询。

## 备份与恢复

备份前先停止容器，确保 SQLite 数据一致。备份包含 Cookie 等敏感信息，请存放在受保护位置。

```bash
docker compose stop
mkdir -p backup
docker cp nodeseek-panel:/data/. ./backup/
docker compose start
```

恢复到已创建并停止的容器：

```bash
docker compose stop
docker cp ./backup/. nodeseek-panel:/data/
docker compose run --rm --user 0 --entrypoint sh nodeseek \
  -c 'chown -R 10001:10001 /data && chmod 700 /data && find /data -type f -exec chmod 600 {} \;'
docker compose up -d
```

`docker compose down` 保留命名卷；`docker compose down -v` 会删除卷数据，请不要在日常更新时使用。

## HTTPS 反向代理

默认绑定 `127.0.0.1:8080`，可以在宿主机使用现有 Nginx/Caddy。以 Nginx 为例，在你的 HTTPS server 块内加入：

```nginx
location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Host $http_host;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_read_timeout 660s;
    proxy_send_timeout 660s;
    proxy_buffering off;
}
```

证书由你的现有代理管理。在 `compose.yaml` 中设置 `COOKIE_SECURE: "true"` 后执行 `docker compose up -d`。使用子域名根路径部署，例如 `https://signin.example.com/`；目前不支持挂在 `/nodeseek/` 子路径。

WebSocket 路径是 `/browser/ws`。若面板正常但内嵌浏览器无法连接，检查代理是否保留 Host、Origin 和 Upgrade 头，以及是否支持 WebSocket。不要把 `5900` 或 `9222` 映射到宿主机。

应用默认不信任代理提供的客户端 IP，代理后的失败登录次数可能按同一来源计数。避免直接开启信任任意 `X-Forwarded-*` 的配置。

## 修改或重置管理密码

管理密码留空时，面板会复用 `/data/auth.json` 中的密码哈希。若数据卷中没有该文件，面板会生成随机密码并在首次启动日志中显示一次。可用 `docker compose logs nodeseek` 查看尚未轮换的初始日志。

要设置或重置密码，在本地 `compose.yaml` 的 `environment` 中填写 `ADMIN_PASSWORD`，使用至少 12 个字符的强密码。密码中的每个 `$` 需要在 Compose 文件中写成 `$$`。保存后执行以下命令，重新登录即可，无需删除数据。

```bash
docker compose up -d --force-recreate
```

指定的密码会覆盖自动生成的密码，但不会改写 `auth.json`。如果再次留空，将恢复数据卷中的密码，或在没有密码哈希时生成新密码。请限制本地配置和容器日志的访问权限。

## 常见问题

**面板显示 Cookie 已配置但签到失败**

点击「立即签到」并查看具体记录。Cookie 可能已过期，或被 Cloudflare 绑定到旧 IP/User-Agent。使用容器浏览器重新登录并再次验证。容器浏览器的网络出口应与签到容器一致；项目不会自动解决验证码，也不能保证通过所有站点防护。

**容器浏览器空白或启动失败**

确认使用完整官方镜像、有足够内存和 `/tmp` 空间，并设置 `shm_size: 512mb`。等待数秒初始化。未完成的浏览器 10 分钟后自动关闭，重新打开即可。

**容器浏览器无法粘贴账号或密码**

先点击容器网页中的账号或密码输入框，再按 Ctrl+V（macOS 为 ⌘+V）。如果剪贴板权限被拒绝或当前访问地址不支持剪贴板读取，请将文本粘贴到浏览器上方的临时输入框，点击「粘贴到当前输入框」。这个备用方式也适用于 HTTP。临时框使用密码样式遮挡内容，发送后清空；文本不会写入配置或日志。没有选中可编辑输入框时会提示重新点击，不会自动提交登录。

**如何确认 Cookie 是否已填写或导入**

登录面板后打开「账号与 Cookie → 手动填写」，可查看完整 Cookie 和 User-Agent。手动保存或浏览器导入后会显示当前值，导入成功还会自动切回该标签。Bark 地址在「计划与通知」中明文显示。刷新后仍保留显示；只有勾选对应清除选项并保存才会删除 Cookie / Bark。

**浏览器导入后签到仍提示 Cloudflare**

网页登录与 Python HTTP 请求的特征不同。可检查网络/出口 IP、手工更新 Cookie，或稍后再试；不应通过关闭 TLS 校验解决。

**浏览器验证码需要交互**

在嵌入浏览器里手工完成。程序不替你解验证码。如果站点拒绝数据中心 IP，需要换到站点接受的网络环境。

**浏览器导入按钮不可用**

检查是否设置 `NODESEEK_COOKIE`。环境变量优先级高于面板配置；移除此变量并重新创建容器即可恢复编辑。

**运行时间不对**

面板时区设置独立于宿主机时区。确保填的是 IANA 时区，如 `Asia/Shanghai`，并注意随机延迟。修改后的计划若开始时间已过，会安排到次日。

**Bark 通知没有到达**

先检查是否开启「仅在签到失败时发送通知」：开启时，成功或今日已签到不会通知，最终失败才推送。确认完整 HTTPS 地址与设备密钥，检查容器日志中是否有通知失败。Bark 失败不影响签到结果，密钥不会写入日志。

**健康检查**

`GET /healthz` 不需要登录，仅返回服务状态；`docker compose ps` 可以查看健康状态。其余配置、执行和浏览器接口需要登录。

## 发布你自己的镜像

Fork 仓库并允许 Actions 运行。在仓库 Settings → Actions → General 中允许工作流写 packages。推送 `main` 或手工执行 `Test and publish container` 工作流。工作流使用 GitHub 自带 `GITHUB_TOKEN`，不需要把个人令牌写入源码。

首次 GHCR 包可能默认 Private，在 GitHub 个人 Packages → nodeseek-panel → Package settings 中设为 Public。修改 Compose 镜像地址为 `ghcr.io/你的用户名/nodeseek-panel:latest`。

手工构建发布（先 `docker login ghcr.io`）：

```bash
docker buildx build --platform linux/amd64,linux/arm64 \
  --build-arg SOURCE_URL=https://github.com/你的用户名/nodeseek-panel \
  -t ghcr.io/你的用户名/nodeseek-panel:latest --push .
```

请通过 `--password-stdin` 或交互方式登录镜像仓库，不要把令牌写到命令参数、Dockerfile、仓库文件或截图中。
