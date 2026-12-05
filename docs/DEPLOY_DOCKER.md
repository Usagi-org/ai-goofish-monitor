# Docker 部署指南（容器）

> 适合：想要「一条命令起来、数据留在宿主机、升级只换镜像」的人。
> Windows 10/11 / macOS / Linux 通用，下面每条都给了对应写法。
> 不想用容器 → [手工部署指南](DEPLOY_MANUAL.md)；只是自己电脑上跑 → 根目录
> [`一键部署.bat`](WINDOWS_DEPLOYMENT.md)。

---

## 0. 这套容器长什么样

`docker-compose.yaml` 只定义了一个服务，关键信息（来自 `docker compose config` 实测输出）：

| 项 | 值 |
| --- | --- |
| 项目名 / 容器名 | `ai-goofish-monitor` / `ai-goofish-monitor-app` |
| 镜像 | `${APP_IMAGE:-ghcr.io/usagi-org/ai-goofish:latest}`，`pull_policy: always` |
| 端口 | `8000:8000`（宿主 8000 → 容器 8000） |
| 进程管理 | `init: true`（镜像内还有 `tini`），`restart: unless-stopped` |
| 容器内环境 | `RUNNING_IN_DOCKER=true`、`TZ=Asia/Shanghai`、`PYTHONUNBUFFERED=1`、`PLAYWRIGHT_BROWSERS_PATH=/ms-playwright`、`APP_DATABASE_FILE=/app/data/app.sqlite3` |
| 浏览器 | 镜像已装 Chromium（`playwright install --with-deps chromium`），**不需要**宿主机的 Chrome |
| 启动命令 | `python -m src.app` → 容器内监听 `0.0.0.0:8000` |
| 持久化 | `data/ state/ prompts/ logs/ images/` + `config.json`、`jsonl/`、`price_history/`、`.env` 都以 bind mount 挂进容器 |

优点：依赖、浏览器、时区全都封在镜像里，宿主机只留目录。
代价：RSS/内存比原生方式高一点（Chromium 在容器里跑），Windows 上还要多一层 WSL2。

---

## 1. 安装 Docker

### Windows 10/11

1. BIOS 里开启虚拟化（VT-x / SVM）。
2. 装 **Docker Desktop**：`winget install --id Docker.DockerDesktop -e`，或到
   <https://www.docker.com/products/docker-desktop/> 下载安装包。
3. 安装时保持勾选 **Use WSL 2 instead of Hyper-V**（推荐）；首次启动会要求装/升级 WSL2：
   ```powershell
   wsl --update
   wsl --set-default-version 2
   ```
4. 启动 Docker Desktop，等左下角鲸鱼图标变绿（Engine running）。

### macOS

装 **Docker Desktop for Mac**（Apple Silicon 选 arm64 版）。项目镜像同时有 amd64/arm64，
Apple 芯片会自动选对架构。

### Linux（服务器推荐）

```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER    # 重新登录后 docker 命令免 sudo
docker compose version
```

### 验证（三种系统相同）

```bash
docker version                       # 有 Server 段 = daemon 起来了
docker compose version               # 需要 Compose v2，命令是 docker compose（不是 docker-compose）
```

> Windows/macOS 上如果 `docker version` 报
> `failed to connect to the docker API at npipe:////./pipe/dockerDesktopLinuxEngine`，
> 就是 Docker Desktop 没启动，先把客户端打开等它变绿。

---

## 2. 获取项目

```bash
git clone https://github.com/Usagi-org/ai-goofish-monitor
cd ai-goofish-monitor
```

没有 git 就下载 zip 解压。**只需要这几个文件/目录**（磁盘占用都很小）：

```
docker-compose.yaml
.env            ← 下一步生成
config.json     ← 必需！仓库自带（内容是 []）
prompts/        ← 必需（AI 任务的提示词模板）
```

`config.json` 一定要是**文件**：compose 用 `./config.json:/app/config.json` 挂载，
文件不存在时 Docker 会自动创建**同名目录**，应用启动会直接报
`IsADirectoryError: ...config.json`（后面 FAQ 有这条）。

---

## 3. 写配置 `.env`

```bash
cp .env.example .env        # Windows PowerShell: Copy-Item .env.example .env
vim .env                    # 记事本/VS Code 都行，保存为 UTF-8
```

最少要填的：

```ini
OPENAI_BASE_URL=https://api-inference.modelscope.cn/v1/
OPENAI_MODEL_NAME=XiaomiMiMo/MiMo-V2-Flash   # 必须支持图片输入
OPENAI_API_KEY=sk-xxxx
SERVER_PORT=8000
WEB_USERNAME=admin
WEB_PASSWORD=改成你自己的密码
RUN_HEADLESS=true                            # 容器里必须是 true
```

几条和容器强相关的规则：

- **`RUN_HEADLESS` 必须 `true`**：容器里没有图形界面，改成 false 会直接失败。
- **`LOGIN_IS_EDGE` 在容器里无效**：镜像没装 Edge，代码检测到 `RUNNING_IN_DOCKER=true`
  会强制用内置 Chromium。
- **`SERVER_PORT` 改了要同步改端口映射**（下面第 8 节有更省事的做法）。
- 通知渠道（ntfy/Bark/企业微信/Telegram/PushPlus/Gotify/Webhook）配一个即可，全空就不推送。

---

## 4. 启动

```bash
docker compose up -d
```

首次会拉取镜像（内含 Chromium 与全部 Python 依赖，体积较大），国内网络见下一节。

```bash
docker compose ps                  # 状态应为 Up
docker compose logs -f app         # 跟着看启动日志，Ctrl+C 退出（不会停容器）
```

日志里出现 `应用启动完成` 就好了。容器没有 healthcheck，`Up` 只代表进程在跑，
真正的验证看第 5 节。

---

## 5. 验证

```bash
# 健康检查（镜像里没有 curl，用 python 最稳）
docker compose exec app python -c "import urllib.request;print(urllib.request.urlopen('http://127.0.0.1:8000/health').read().decode())"
# 期望：{"status":"healthy",...}

# 容器内监听端口
docker compose exec app python -c "import socket;s=socket.socket();print(s.connect_ex(('127.0.0.1',8000)))"
# 期望：0
```

浏览器打开 <http://127.0.0.1:8000>，用 `.env` 里的 `WEB_USERNAME/WEB_PASSWORD` 登录；
接口文档在 <http://127.0.0.1:8000/docs>。

---

## 6. 国内网络：拉不动镜像怎么办

`ghcr.io` 在国内经常超时。两个办法，任选其一。

### 办法 A（推荐）：在 `.env` 里换镜像地址

compose 里写的是 `${APP_IMAGE:-ghcr.io/usagi-org/ai-goofish:latest}`，
而 compose 会用**同目录的 `.env`** 做变量替换，所以加一行就行：

```ini
# .env 末尾追加
APP_IMAGE=ghcr.nju.edu.cn/usagi-org/ai-goofish:latest
```

```bash
docker compose pull && docker compose up -d
```

### 办法 B：手动拉取 + 改标签

```bash
docker pull ghcr.nju.edu.cn/usagi-org/ai-goofish:latest
docker tag  ghcr.nju.edu.cn/usagi-org/ai-goofish:latest ghcr.io/usagi-org/ai-goofish:latest
docker compose up -d --pull never      # 关键：compose 默认 pull_policy: always，不加这个还会去 ghcr 拉
```

> `--pull never` 是 Compose v2 的参数。如果版本太老不认，把 `docker-compose.yaml` 里
> `pull_policy: always` 改成 `pull_policy: never`（或整行删掉）再 `up -d`。

### 从源码构建时（`--build`）还会拉基础镜像

`Dockerfile` 用到 `node:22-alpine`、`python:3.11-slim-bookworm`，如果你所在网络也拉不动
Docker Hub，需要给 Docker Desktop 配镜像加速（Settings → Docker Engine 里加
`registry-mirrors`），或改成内网镜像仓库地址。

---

## 7. 配置怎么生效（最容易踩的坑）

`.env` 有两种进入容器的方式，**优先级不同**：

1. `env_file: .env` —— 启动容器时把每个键写成**容器环境变量**（`docker compose config` 能看到
   `SERVER_PORT: "8000"` 这样注入的完整列表）。
2. 同时 `.env` 又被 bind mount 到 `/app/.env`，应用自己也读这个文件。

而配置读取的优先级是**环境变量 > .env 文件**，所以：

| 你做了什么 | 生效方式 |
| --- | --- |
| 在 **Web 界面**里改 AI/通知/轮换配置 | 立即生效（后端会写 `.env` 并 `reload_settings()`，它用 `override=True` 重新加载） |
| **手工编辑** `.env` 后 `docker compose restart app` | ⚠️ **不生效**：环境变量还是旧值 |
| 手工编辑 `.env` 后 `docker compose up -d --force-recreate` | ✅ 生效（重建容器，重新读取 `env_file`） |

一句话：**手工改 `.env` → 必须 `--force-recreate`**。

```bash
docker compose up -d --force-recreate
```

---

## 8. 端口

宿主端口和容器端口是两回事：

```yaml
ports:
  - "8000:8000"     # 左=宿主，右=容器
```

- 只想换个对外端口：把**左边**改掉（例如 `"8100:8000"`），`.env` 里的 `SERVER_PORT` 保持 `8000`，
  `docker compose up -d` 后访问 `http://127.0.0.1:8100`。这是最省事的方式。
- 两个都改也行，但必须保持一致，否则映射到的是容器里没人监听的端口。

查看占用：

```powershell
# Windows
Get-NetTCPConnection -LocalPort 8000 -State Listen
```
```bash
# macOS / Linux
lsof -i :8000
```

---

## 9. 数据、备份与迁移

宿主机目录就是全部状态，容器删了也不丢：

| 宿主目录/文件 | 内容 |
| --- | --- |
| `data/app.sqlite3` | 任务、结果、价格历史（主存储） |
| `state/acc_*.json` | 闲鱼登录态 |
| `prompts/` | 提示词模板与各任务的 criteria |
| `logs/` | 运行日志（含每个任务一份） |
| `images/` | 商品图临时目录 |
| `.env` / `config.json` | 配置；首次升级到 SQLite 时从 `config.json`、`jsonl/`、`price_history/` 导入一次历史数据 |

备份（建议先停容器，保证 SQLite 文件一致）：

```bash
docker compose stop app
tar czf backup-$(date +%Y%m%d).tar.gz data state prompts .env config.json
docker compose start app
```

```powershell
docker compose stop app
Compress-Archive data,state,prompts,.env,config.json "D:\backup-$(Get-Date -f yyyyMMdd).zip"
docker compose start app
```

迁移到新机器：把项目目录（含上面这些）整体拷过去，`docker compose up -d` 即可，
不需要重新导入登录态。也可以用 `APP_DATABASE_FILE` 把数据库指到别的路径。

---

## 10. 升级与回滚

```bash
docker compose pull          # 拉最新镜像
docker compose up -d         # 重建容器（数据在宿主目录，不受影响）
docker compose logs -f app   # 确认启动正常
```

回滚到指定版本（tag）：

```ini
# .env
APP_IMAGE=ghcr.io/usagi-org/ai-goofish:<旧tag>
```
```bash
docker compose pull && docker compose up -d
```

从源码构建（想改代码/跟进 main 时）：

```bash
docker compose up --build -d                    # 用生产 Dockerfile（三阶段构建，首次含 Chromium 下载）
docker compose -f docker-compose.dev.yaml up --build   # 开发模式：挂载源码目录、热更新
```

> `docker-compose.dev.yaml` 会把整个项目目录挂到 `/app`，并用匿名卷遮住 `/app/dist`，
> 属于本地开发用途，别拿来跑生产。

---

## 11. 常见问题

| 现象 | 原因 / 处理 |
| --- | --- |
| `env file .../.env not found` | 还没生成 `.env`：`cp .env.example .env` |
| 启动即退，日志 `IsADirectoryError: .../config.json` | 宿主 `config.json` 不存在被 Docker 建成了目录。`rm -rf config.json` 后用仓库里的 `config.json`（内容 `[]`） |
| 启动即退，日志 `PermissionError` / 写不进去 | Windows 上把项目放在受控目录（Program Files、OneDrive）了，换到 `D:\docker\ai-goofish` 这类普通目录 |
| `docker compose up` 卡在 pulling / `context deadline exceeded` | ghcr 拉不动，见第 6 节；也可 `docker pull` 单独重试 |
| `Bind for 0.0.0.0:8000 failed: port is already allocated` | 8000 被占用：换宿主端口（第 8 节）或停掉占用进程 |
| 容器 `Up` 但浏览器打不开 | 容器内 `SERVER_PORT` 与映射不一致；或 Docker Desktop 未就绪；看 `docker compose logs app` |
| 任务报登录态无效 / 一直被风控 | `state/` 里的 Cookie 过期：Web 界面重新粘贴扩展导出的 JSON；容器里不能用 `RUN_HEADLESS=false`，滑块只能换账号或加代理 |
| 定时任务不按点跑 | 容器 `TZ=Asia/Shanghai` 已固定，检查 cron 5 段表达式与宿主时间 |
| 内存吃紧 / Chromium 崩 | Docker Desktop 默认只给 WSL2 一半内存；在 `%UserProfile%\.wslconfig` 里调 `memory=4GB`，或减少并发任务 |
| `docker-compose: command not found` | 用的是旧版 v1；改 `docker compose`（V2 插件） |
| 改了 `.env` 没反应 | 见第 7 节，需要 `--force-recreate` |
| 磁盘越来越大 | `images/`、`logs/` 会积累；清理旧日志/图片，或调 `TASK_LOG_RETENTION_DAYS` |

---

## 12. 卸载

```bash
docker compose down                 # 停并删容器，数据目录保留
docker compose down -v              # 连匿名卷一起删（bind mount 的宿主目录依然保留）
docker rmi ghcr.io/usagi-org/ai-goofish:latest
```

彻底清空：确认备份后删掉项目目录（`data/ state/ logs/ images/ .env` 都在里面）。

---

## 13. 三种部署方式怎么选

| | 便携包（一键部署） | 手工部署 | Docker |
| --- | --- | --- | --- |
| 上手成本 | 双击一个 bat | 要跟着敲 10 来条命令 | 装一次 Docker，之后一条命令 |
| 需要装什么 | 什么都不用 | Python +（构建时）Node | Docker Desktop / docker |
| 宿主机污染 | 全部在项目目录内 | `.venv` 在项目目录内 | 只有镜像和目录 |
| 升级 | 换包 / `一键更新` | `git pull` + 重装依赖 + 重建前端 | `pull` + `up -d` |
| 浏览器依赖 | 用系统 Chrome/Edge（可内置） | 用系统 Chrome/Edge | 镜像自带 Chromium |
| 适合 | Windows 个人用户 | 想完全掌控每一步 / 二次开发 | 服务器、NAS、长期挂机 |