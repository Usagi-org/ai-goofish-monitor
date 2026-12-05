# 手工部署指南（Windows 一步一步，零环境起步）

> 适合：电脑上**什么开发环境都没有**，但愿意照着复制粘贴命令的人。
> 全程约 15～25 分钟（不含下载等待）。Python 装在当前用户目录、依赖装在项目内的 `.venv`，
> 这两步不需要管理员权限；若用 `winget` 装 Git / Node.js，会弹一次 UAC 授权（点是即可）。
>
> 不想敲命令 → 用根目录的 [`一键部署.bat`](WINDOWS_DEPLOYMENT.md)；
> 想跑在服务器/容器 → 用 [Docker 部署指南](DEPLOY_DOCKER.md)。

---

## 0. 最终形态

```
D:\ai-goofish-monitor\          ← 项目目录（路径别带中文/空格/特殊符号）
├─ .venv\                       ← 本项目专用 Python 环境（不污染系统）
├─ .env                         ← 你的配置（AI 密钥、端口、账号密码）
├─ data\app.sqlite3             ← 任务/结果数据库
├─ state\acc_1.json             ← 闲鱼登录态
├─ logs\                        ← 运行日志
└─ dist\                        ← 前端页面（构建产物）
浏览器打开 http://127.0.0.1:8000 → 登录 → 加账号 → 建任务
```

每个命令都在**项目根目录**执行（下文用 `D:\ai-goofish-monitor` 举例）。
PowerShell 窗口打开方式：在项目文件夹里按住 `Shift` + 右键 → 「在此处打开 PowerShell 窗口」，
或在地址栏输入 `powershell` 回车。

---

## 1. 确认系统

```powershell
# 需要 Windows 10/11 64 位
[Environment]::OSVersion.VersionString
$env:PROCESSOR_ARCHITECTURE        # 应该是 AMD64（ARM64 也能跑，但依赖需 x64 版 Python，见 FAQ）
```

路径要求：**不要**放 `C:\Program Files`（需要管理员写权限）、**不要**放 OneDrive 同步目录
（数据库文件被同步锁会报 `database is locked`）、路径不要有 `! # % ^ &`。

```powershell
New-Item -ItemType Directory -Force D:\ai-goofish-monitor | Out-Null
```

---

## 2. 安装 Python 3.12

打开 <https://www.python.org/downloads/windows/> → 下载 **Windows installer (64-bit)** 的
**Python 3.12.x** → 双击安装：

- ✅ 勾选 **Add python.exe to PATH**（第一个界面最下面）
- 选 **Install Now**（默认装到 `%LOCALAPPDATA%\Programs\Python\Python312`，不需要管理员）

装完**关掉旧的 PowerShell 窗口，重新开一个**，然后验证：

```powershell
py -0p                # 列出已安装版本，应能看到 3.12
py -3.12 -V           # 应输出 Python 3.12.x
```

> 为什么是 3.12：项目支持 3.10～3.13，Docker 镜像用的是 3.11。
> 3.13 可用但生态最新；3.14+ 部分依赖还没有预编译轮子（会要求编译器），不推荐。

> 如果 `python` 命令弹出微软商店，说明命中的是 Store 占位程序：**一律用 `py -3.12` 代替 `python`**。

---

## 3. 获取项目代码

**方式 A：下载 zip（不需要 git）**

```powershell
# 用浏览器打开后解压到 D:\ai-goofish-monitor 也可以，这里给命令行版
Invoke-WebRequest https://github.com/Usagi-org/ai-goofish-monitor/archive/refs/heads/main.zip -OutFile $env:TEMP\ai-goofish.zip
Expand-Archive $env:TEMP\ai-goofish.zip -DestinationPath D:\
Move-Item D:\ai-goofish-monitor-main D:\ai-goofish-monitor
```

**方式 B：git clone（后续能用 `git pull` 更新）**

```powershell
winget install --id Git.Git -e --source winget     # 没装 git 时；装完重开窗口
git clone https://github.com/Usagi-org/ai-goofish-monitor D:\ai-goofish-monitor
```

进入目录，后面所有命令都在这里执行：

```powershell
cd D:\ai-goofish-monitor
dir
```

---

## 4. 创建项目专用 Python 环境（venv）

```powershell
py -3.12 -m venv .venv
Test-Path .venv\Scripts\python.exe      # 必须是 True
```

**之后所有 Python 命令都用 `.venv\Scripts\python.exe`**，这样不用激活、也不受
PowerShell 执行策略影响（新手最常卡在这一步）：

```powershell
.\.venv\Scripts\python.exe -V           # 应输出 Python 3.12.x
```

> 想用「激活」的方式也可以：
> `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass` 然后 `.\.venv\Scripts\Activate.ps1`
> （`cmd` 窗口里用 `.venv\Scripts\activate.bat`）。
> 激活只是把 python 指向 venv，效果一样；忘了激活就会装到系统 Python 里，是常见坑。

---

## 5. 安装 Python 依赖

```powershell
.\.venv\Scripts\python.exe -m pip install --upgrade pip -i https://pypi.tuna.tsinghua.edu.cn/simple
.\.venv\Scripts\python.exe -m pip install -r requirements-runtime.txt -i https://pypi.tuna.tsinghua.edu.cn/simple
```

- `requirements-runtime.txt` 是运行必需依赖；`requirements.txt` 额外带 `pytest`/`coverage`，自己开发时用。
- 清华源慢/不可用时换：`-i https://mirrors.aliyun.com/pypi/simple` 或直接去掉 `-i`（官方源）。
- 大约下载 60～80MB，装完约 200MB。

验证（必须输出 `ok`）：

```powershell
.\.venv\Scripts\python.exe -c "import fastapi, uvicorn, playwright, openai, apscheduler, httpx, PIL, dotenv, pydantic_settings; print('ok')"
```

---

## 6. 准备浏览器内核（爬虫要用）

项目通过 Playwright 驱动**系统已安装的浏览器**：默认 Chrome，`LOGIN_IS_EDGE=true` 时用 Edge。

```powershell
# 看有没有 Chrome / Edge
Test-Path 'C:\Program Files\Google\Chrome\Application\chrome.exe'
Test-Path 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
```

| 情况 | 怎么做 |
| --- | --- |
| 有 Chrome | 什么都不用做（默认就走 Chrome） |
| 只有 Edge | 下一步在 `.env` 里写 `LOGIN_IS_EDGE=true` |
| 两个都没有（精简系统/服务器版） | 装自带 Chromium：<br>`.\.venv\Scripts\python.exe -m playwright install chromium`<br>然后在 `.env` 写 `BROWSER_CHANNEL=chromium`（需要 `src/scraper.py` 里那个 `BROWSER_CHANNEL` 开关，见 [部署文档](WINDOWS_DEPLOYMENT.md)） |

> 最新版 Chrome 装不上时，装 Edge 也能跑；反过来也一样。

---

## 7. 构建 Web 前端（生成 `dist\`）

只有**源码部署**需要这步；如果你拿到的包已经带 `dist\index.html`，可以跳过。

```powershell
node -v      # 需要 v20.19+ 或 v22.12+（Vite 7 的要求）
npm -v
```

没有 Node.js 就装一个（LTS 版本，默认下一步下一步即可；用 winget 装会弹一次 UAC）：

```powershell
winget install --id OpenJS.NodeJS.LTS -e
# 装完关掉窗口重开，再 node -v
```

构建：

```powershell
cd web-ui
npm ci --registry=https://registry.npmmirror.com     # 没有 package-lock.json 时用 npm install
npm run build
cd ..
```

`vite` 的 `outDir` 已配置为**仓库根目录** `dist`，所以构建完直接检查：

```powershell
Test-Path dist\index.html      # 必须是 True
dir dist\assets | Measure-Object     # 应该有几十个文件
```

> 构建过程会做 TypeScript 类型检查（`vue-tsc -b`），比纯打包慢，30～90 秒属正常。

---

## 8. 写配置文件 `.env`

```powershell
Copy-Item .env.example .env
notepad .env
```

只改下面这些，其余保持默认即可（文件里有中文注释）：

| 变量 | 必填 | 说明 |
| --- | --- | --- |
| `OPENAI_BASE_URL` | ✅ | 兼容 OpenAI 格式的接口地址，例如 `https://api-inference.modelscope.cn/v1/` |
| `OPENAI_MODEL_NAME` | ✅ | **必须支持图片输入（Vision）** 的模型名 |
| `OPENAI_API_KEY` | ✅/可选 | 模型密钥；部分自建/免鉴权服务可留空 |
| `SERVER_PORT` | | 默认 `8000` |
| `WEB_USERNAME` / `WEB_PASSWORD` | | 管理界面账号密码，默认 `admin` / `admin123`，**建议改掉** |
| `RUN_HEADLESS` | | 默认 `true`（后台跑）。遇到滑块验证码临时改 `false` 手动过一次 |
| `LOGIN_IS_EDGE` | | 只有 Edge 时设 `true` |
| `PCURL_TO_MOBILE` | | 默认 `true`，PC 链接转移动端，建议保持 |
| `NTFY_TOPIC_URL` / `BARK_URL` / `WX_BOT_URL` / `TELEGRAM_*` / `PUSHPLUS_*` / `GOTIFY_*` / `WEBHOOK_*` | | 通知渠道，配一个即可，全空就不推送 |

注意：

- 用记事本保存时选 **UTF-8**；值不要加中文引号、不要有多余空格。
- `.env` 在 `.gitignore` 里，不会被提交，放心写密钥。
- 也可以先留空，启动后在 Web 界面「系统设置」里填（会写回 `.env` 并立即生效）。

顺手把数据目录建好（大多数会自动创建，先建可避免权限/挂载问题）：

```powershell
foreach ($d in 'data','state','logs','images','prompts','jsonl','price_history') { New-Item -ItemType Directory -Force $d | Out-Null }
```

---

## 9. 启动

推荐这样启动（只监听本机，首次运行**不会**弹防火墙授权框）：

```powershell
$env:PYTHONUTF8 = '1'      # 避免控制台中文乱码
.\.venv\Scripts\python.exe -m uvicorn src.app:app --host 127.0.0.1 --port 8000 --log-level info
```

也可以直接用项目自带入口（`src/app.py` 的 `__main__`，监听 `0.0.0.0`，需要放行防火墙）：

```powershell
.\.venv\Scripts\python.exe -m src.app
```

想让手机/同事在你的局域网访问，把 `--host 127.0.0.1` 换成 `0.0.0.0`，
首次会弹「Windows Defender 防火墙」→ 勾选专用网络 → 允许。

启动成功后控制台会打印 `应用启动完成`，**这个窗口不能关**（关了服务就停了）。
要停服务：窗口里按 `Ctrl + C`。

---

## 10. 验证

另开一个 PowerShell 窗口：

```powershell
Invoke-RestMethod http://127.0.0.1:8000/health
# 期望：status healthy
```

> PowerShell 5.1 里 `curl` 是 `Invoke-WebRequest` 的别名，`curl http://...` 会报奇怪的错，
> 请用 `Invoke-RestMethod`，或者用 `curl.exe http://127.0.0.1:8000/health`。

- 管理界面：<http://127.0.0.1:8000>（用 `.env` 里的账号密码登录）
- 接口文档：<http://127.0.0.1:8000/docs>

如果首页报「前端构建产物不存在，请先运行 cd web-ui && npm run build」→ 回到第 7 步。

---

## 11. 首次使用

1. **导入闲鱼登录态**：装浏览器扩展
   [xianyu-login-state-extrac](https://chromewebstore.google.com/detail/xianyu-login-state-extrac/eidlpfjiodpigmfcahkmlenhppfklcoa)
   → 登录闲鱼 → 导出 JSON → 在「闲鱼账号管理」粘贴保存（落盘为 `state\acc_1.json`）。
2. **建任务**：「任务管理」→ 填关键词、价格区间、区域、账号 → `AI判断` 模式会先用大模型
   生成分析标准（后台 job，有进度弹窗），`关键词判断` 则直接建。
3. **定时**：任务的 `cron` 字段填 5 段表达式（本地时区 `Asia/Shanghai`），保存后由调度器接管。
4. **看结果**：结果页/导出都走 SQLite（`data\app.sqlite3`）；单任务的运行过程在「运行日志」，
   文件版在 `logs\`。

---

## 12. 日常运维

```powershell
# 启动（同第 9 步）
.\.venv\Scripts\python.exe -m uvicorn src.app:app --host 127.0.0.1 --port 8000

# 停止：Ctrl + C，或杀掉占用端口的进程
Get-NetTCPConnection -LocalPort 8000 -State Listen | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force }

# 改端口：改 .env 的 SERVER_PORT，重启
# 改密码：改 .env 的 WEB_PASSWORD，重启（浏览器里旧的登录状态要清一下/localStorage）

# 备份（先停服务，保证 SQLite 一致）
Copy-Item data\app.sqlite3 "D:\backup\app-$(Get-Date -f yyyyMMdd).sqlite3"
Copy-Item state, prompts, .env -Destination D:\backup -Recurse -Force

# 升级（git 安装）
git pull
.\.venv\Scripts\python.exe -m pip install -r requirements-runtime.txt -i https://pypi.tuna.tsinghua.edu.cn/simple
cd web-ui; npm ci; npm run build; cd ..
# 重启即可。zip 安装的用户：下新包覆盖代码，保留 .env、state\、data\、prompts\
```

数据库位置可用 `APP_DATABASE_FILE` 改（默认 `data/app.sqlite3`）。
首次启动会把旧的 `config.json` / `jsonl\` / `price_history\` 导入一次 SQLite，导入成功后这些旧文件可以不再保留。

---

## 13. 常见报错对照表

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `python` 打开微软商店 | 命中 Store 占位程序 | 用 `py -3.12`，或写全路径 `%LOCALAPPDATA%\Programs\Python\Python312\python.exe` |
| `无法加载文件 ...Activate.ps1，因为在此系统上禁止运行脚本` | PowerShell 执行策略 | 用 `.\.venv\Scripts\python.exe` 直接调用；或 `Set-ExecutionPolicy -Scope Process Bypass`；或改用 `cmd` + `activate.bat` |
| `pip` 卡住 / `ReadTimeoutError` | 网络 | 加 `-i https://pypi.tuna.tsinghua.edu.cn/simple`，或设代理 `--proxy http://127.0.0.1:7890` |
| `ERROR: Could not build wheels for pydantic-core / greenlet` | Python 太新或没有预编译轮子 | 换 3.12；确认装的是 64 位 Python |
| `ModuleNotFoundError: No module named 'src'` | 不在项目根目录运行 | `cd D:\ai-goofish-monitor` 后重试 |
| `ImportError: Unable to find zbar shared library`（pyzbar） | 缺 zbar/VC++ 运行库 | 本项目**没有实际调用 pyzbar**，可忽略；想彻底消除：`pip uninstall pyzbar` 或装 VC++ 2015-2022 运行库 |
| `error while attempting to bind on address ('127.0.0.1', 8000): 只允许使用每个套接字地址` | 端口被占用 | `Get-NetTCPConnection -LocalPort 8000 -State Listen` 找到 PID → `Stop-Process -Id <PID> -Force`；或改 `.env` 的 `SERVER_PORT` |
| 首页提示「前端构建产物不存在」 | 缺 `dist\` | 第 7 步重新构建；确认 `dist\index.html` 存在 |
| `npm ci` 报 `EBADENGINE` / `Unsupported engine` | Node 版本太低 | 装 Node 20.19+ 或 22.12+ |
| `npm run build` 报 `vue-tsc` 类型错误 | 依赖没装全 / 残留旧 `node_modules` | 删 `web-ui\node_modules` 后 `npm ci` 重来 |
| 浏览器能开页面但一操作就 500 | 后端异常 | 看运行窗口 traceback 和 `logs\` 下日志 |
| 局域网其它设备打不开 | 只监听了 127.0.0.1，或防火墙 | 用 `--host 0.0.0.0` 启动 + 放行防火墙 |
| 控制台中文乱码 | 代码页/编码 | `chcp 65001` + 启动前 `$env:PYTHONUTF8='1'` |
| 任务报「登录状态文件不存在」/ 一直风控 | Cookie 失效 | 重新用扩展导出登录态并覆盖 `state\` 里的文件；必要时 `RUN_HEADLESS=false` 手动过滑块 |
| `sqlite3.OperationalError: database is locked` | 多处同时写 / 在同步盘里 | 只跑一个实例；项目目录移出 OneDrive/坚果云 |
| 定时任务不触发 | 时区或 cron 写错 | 系统时区设为北京时间；cron 5 段表达式；保存后确认任务状态 |
| 启动报 `IsADirectoryError: ...config.json` | 有人把 `config.json` 建成了目录 | 删掉该目录，用仓库自带的 `config.json`（内容 `[]`）或 `Copy-Item config.json.example config.json` |
| `OSError: [WinError 123]` 文件名/目录名语法错误 | 路径含非法字符 | 换成 `D:\ai-goofish-monitor` 这类简单路径 |

---

## 附录 A：Linux / macOS 手工部署

```bash
git clone https://github.com/Usagi-org/ai-goofish-monitor && cd ai-goofish-monitor
cp .env.example .env && vim .env          # 至少填 OPENAI_BASE_URL / MODEL_NAME / API_KEY

python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements-runtime.txt

# 没有 chrome/chromium 时（服务器常见）
python -m playwright install --with-deps chromium
echo 'BROWSER_CHANNEL=chromium' >> .env

cd web-ui && npm install && npm run build && cd ..
python -m uvicorn src.app:app --host 127.0.0.1 --port 8000
```

Debian/Ubuntu 前置：`sudo apt install -y python3 python3-venv python3-pip nodejs npm chromium`。
项目自带的 `./start.sh` 会自动检查前置、装依赖、建前端并启动，逻辑与上面一致。
服务器长期运行建议直接上 [Docker](DEPLOY_DOCKER.md)，省掉浏览器依赖这堆事。

## 附录 B：完全没有网络的环境

手工部署需要下载 Python、依赖、Node。**完全离线**请用
[Windows 便携包](WINDOWS_DEPLOYMENT.md)：
它已内置 Python 运行时、全部依赖和前端产物，解压后双击 `一键部署.bat` 即可，
唯一需要联网的是真正的商品抓取。需要连浏览器也离线，可用
`build-offline-bundle.ps1 -WithChromium` 自己打一个包。