# Windows 一键部署指南

> 三种部署方式，按需要选：
> - **本文（Windows 一键部署）**：双击 `.bat`，什么都不用装 —— 个人电脑最省事
> - [手工部署指南](DEPLOY_MANUAL.md)：一步一步敲命令，零环境起步，想完全掌控每一步看这个
> - [Docker 部署指南](DEPLOY_DOCKER.md)：一条命令上服务器/NAS，依赖与浏览器封在镜像里

这个目录下的 5 个 `.bat` 是给 Windows 用户准备的「零基础」入口：不需要命令行经验，
不需要提前装 Python / Node.js，也不需要管理员权限。

```
一键部署.bat   首次使用：检查并安装运行环境 → 生成配置 → 启动服务 → 打开浏览器
一键启动.bat   日常启动（已部署过）
一键停止.bat   停止服务（含爬虫子进程），并关闭服务窗口
一键更新.bat   拉取最新代码 → 更新依赖 → 重建前端 → 重启
一键诊断.bat   生成环境体检报告，排查问题/反馈 issue 用
一键部署-单文件版.bat
               把上面那套逻辑打包进一个文件，单独发给别人用；
               机器上「禁止运行脚本」(running scripts is disabled) 时也能跑
```

## 0. 脚本被系统禁用怎么办（`running scripts is disabled`）

如果双击后 PowerShell 提示：

```
File ...\deploy.ps1 cannot be loaded because running scripts is disabled on this system
```

说明这台机器的执行策略是 `Restricted`（企业电脑常见）。三种解法，任选：

1. **直接用 `一键部署-单文件版.bat`**（最省事）。它不加载任何 `.ps1` 文件，
   而是用 `powershell -Command` 读取自身内容执行，执行策略管不到它，
   也不需要改系统设置、不需要管理员权限。
2. 双击普通版 `一键部署.bat`。它内部已经带了 `-ExecutionPolicy Bypass`；
   只有被**域组策略**锁死的机器才会被拦（见第 3 条）。
3. 一定要手敲命令时，用带上策略参数的形式：

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\windows\deploy.ps1
   ```

   （`./deploy.ps1` 这种直接调用一定会被拦——执行策略只作用于脚本文件。）

自查当前策略：

```powershell
Get-ExecutionPolicy -List
```

`MachinePolicy` / `UserPolicy` 若是 `Restricted`，说明是组策略下发的，`Set-ExecutionPolicy`
和 `-ExecutionPolicy Bypass` 都可能被忽略——这时只能走第 1 条（单文件版）或找管理员放开。

---

## 一、普通用户怎么用

### 方式 A：下载 Release 里的便携包（推荐，机器上什么都没有也能用）

1. 到 [Releases](https://github.com/Usagi-org/ai-goofish-monitor/releases) 下载
   `ai-goofish-monitor-windows-*.zip`（约 90MB，已内含 Python 运行时、依赖和前端）。
2. 解压到任意目录，例如 `D:\ai-goofish-monitor`
   （路径尽量短、不要有 `! # % ^ &` 这类符号）。
3. 双击 `一键部署.bat`。
4. 浏览器会自动打开 `http://127.0.0.1:8000`，用向导里设置的账号密码登录。
5. 以后启动双击 `一键启动.bat`，停止双击 `一键停止.bat`。

便携包模式下部署脚本不会安装任何东西：直接使用包内的 `tools\python\python.exe`。

### 方式 B：下载源码 zip / git clone 后部署

同样双击 `一键部署.bat`。脚本会自己补齐缺少的东西：

| 缺什么 | 脚本怎么处理 | 需要联网 |
| --- | --- | --- |
| Python 3.10~3.13 | 优先用已装的；没有就 `winget` 装 3.12，失败则下载官方安装包静默装到当前用户目录 | 是 |
| Python 依赖 | 在项目内建 `.venv` 虚拟环境安装，不污染系统 Python | 是 |
| Node.js | 只有缺 `dist\` 需要构建前端时才用；没有 Node 则下载便携版到 `tools\node`（不写注册表） | 是 |
| Chrome / Edge | 用系统已装的浏览器内核；只有 Edge 时自动写 `LOGIN_IS_EDGE=true`；两者都没有则装 Playwright 自带 Chromium 并写 `BROWSER_CHANNEL=chromium` | 是 |
| 代理 / 镜像 | 中文系统自动走清华 PyPI、npmmirror、华为云 Python 镜像，可用 `-NoMirror` 关闭 | — |

部署是**幂等**的：中途失败、断网、关掉窗口都可以重新双击，已完成的步骤会跳过。

### 第一次进 Web 界面之后

1. 「闲鱼账号管理」→ 粘贴 [Chrome 扩展](https://chromewebstore.google.com/detail/xianyu-login-state-extrac/eidlpfjiodpigmfcahkmlenhppfklcoa)
   导出的登录态 JSON，保存为 `state\acc_1.json`。
2. 「任务管理」→ 新建任务，绑定账号。
3. AI 配置没在向导里填的，可以到「系统设置」补填（写回 `.env`）。

---

## 二、脚本做了什么（排障时看这里）

`scripts\windows\deploy.ps1` 的执行顺序固定为 8 步，任一步失败都会打印原因、
把完整日志写到 `logs\deploy-<时间>.log`，并在窗口里停住让你看得到：

1. **系统检查**：要求 Windows 10+ / 64 位；检查路径长度与特殊字符；创建
   `data state logs images prompts jsonl price_history static` 目录。
   **先确认目录里有项目文件**（`src\app.py` + `requirements*.txt`）：
   如果项目在一层子目录里（例如解压出的 `ai-goofish-monitor-master\`），自动切过去；
   如果完全没有项目文件，自动下载源码包（默认分支 **master**）解压进来再继续 ——
   所以只有这一个 `.bat` 也能跑起来。
2. **准备 Python**：便携包直接用 `tools\python`；否则依次尝试
   `.venv` → `py -3.12/3.11/3.10/3.13` → `PATH` 上的 `python` → 常见安装目录 →
   自动安装。（Microsoft Store 的 `python.exe` 占位程序会被跳过。）
3. **虚拟环境与依赖**：`.venv` 不存在才创建；`pip` 装
   `requirements-runtime.txt`（优先于 `requirements.txt`，不含测试依赖）。
4. **浏览器内核**：见上表。
5. **前端构建**：`dist\index.html` 存在就跳过；否则用 npm 构建
   （`web-ui` 的 Vite 配置直接输出到根目录 `dist\`）。
6. **生成 `.env`**：不存在才从 `.env.example` 复制，然后跑配置向导
   （AI 地址/密钥/模型、端口、Web 账号密码）。`sk-...` 这类占位值会被清空。
7. **启动前校验**：导入关键依赖、导入 `src.app`、检查 `dist\`、检查端口。
   端口被别的程序占用时会自动换一个空闲端口并写回 `.env`。
8. **启动服务**：生成 `.runtime\serve.cmd`（一个独立窗口），
   等 `/health` 返回 200 后再打开浏览器。窗口标题就是
   「闲鱼智能监控系统 - 服务运行中（关闭本窗口即停止）」。

服务监听 `127.0.0.1`（避免首次运行时弹 Windows 防火墙授权框）。
要让局域网/手机访问，在 `.env` 里加 `SERVER_HOST=0.0.0.0` 再重启。

---

## 三、可选参数

```powershell
# 只部署不启动
powershell -ExecutionPolicy Bypass -File scripts\windows\deploy.ps1 -NoStart

# 用官方源（海外网络）
powershell -ExecutionPolicy Bypass -File scripts\windows\deploy.ps1 -NoMirror

# 改端口 / 指定 Python / 强制重建前端 / 不打开浏览器
powershell -ExecutionPolicy Bypass -File scripts\windows\deploy.ps1 -Port 8100 -PythonPath C:\Python312\python.exe -ForceFrontend -NoBrowser

# 全自动（无人值守，跳过配置向导，使用默认值）
powershell -ExecutionPolicy Bypass -File scripts\windows\deploy.ps1 -Yes -NoStart
```

`一键更新.bat` 对应 `update.ps1`，参数：`-Force`（丢弃本地改动）、`-NoStart`。
只对 `git clone` 的目录有效；zip 安装的会提示你下载新包覆盖（保留 `.env`、`state\`、`data\`）。

---

## 四、BROWSER_CHANNEL：没有 Chrome/Edge 的机器

Docker 镜像一直是 `channel="chromium"`，Windows 本地以前写死 `chrome`/`msedge`。
为了让「既没装 Chrome 也没装 Edge」的机器（部分精简版/服务器版系统）也能跑，
`src/scraper.py` 的 `_resolve_browser_channel()` 增加了一个环境变量开关：

```python
def _resolve_browser_channel() -> str:
    global EDGE_DOCKER_WARNING_PRINTED
    # 允许用环境变量显式指定内核（chromium / chrome / msedge）。
    override = (os.getenv("BROWSER_CHANNEL") or "").strip().lower()
    if override in ("chromium", "chrome", "msedge"):
        return override
    if RUNNING_IN_DOCKER:
        ...
        return "chromium"
    return "msedge" if LOGIN_IS_EDGE else "chrome"
```

默认行为完全不变（不设该变量时和以前一样），所以可以放心合进主干。
部署脚本检测到系统没有浏览器时，会自动 `playwright install chromium` 并写入
`BROWSER_CHANNEL=chromium`；代码没打这个补丁时脚本会明确报错，不会静默失败。

---

## 五、常见问题

**服务窗口一直刷 `ValueError: underlying buffer has been detached`**
服务进程的 stderr（控制台输出句柄）被外部关掉了，不是程序逻辑错误：接口照样返回 200、
爬虫照样跑，只是 uvicorn 的日志写不出来，所以每写一行就报一次。
常见触发：用第三方启动器/终端启动后把那个终端关掉了；或者启动时把 stdout/stderr
重定向到一个随后被关闭的句柄/管道。
处理：关掉服务窗口 → 双击「一键启动.bat」重开，服务窗口要一直开着别关。
需要把服务日志留在文件里，可以用重定向方式启动：

```powershell
.\.venv\Scripts\python.exe -m uvicorn src.app:app --host 127.0.0.1 --port 8000 > logs\server-console.log 2>&1
```

（任务运行日志本来就在 `logs\` 里按任务分文件，不受这个影响。）

**启动时提示 `初始化 OpenAI 客户端时出错: Missing credentials...`**
`.env` 里的 `OPENAI_API_KEY` 为空（部署脚本会把模板里的 `sk-...` 占位符清空，避免误以为已配置）。
不影响启动和爬取，只是 AI 分析会被跳过，任务日志里会打印「AI客户端未初始化，跳过分析」。
填法：Web 界面「系统设置」里填并保存（立即生效），或直接改 `.env` 后重启服务。

**双击 `.bat` 一闪而过 / 提示找不到 PowerShell**
脚本用系统自带的 Windows PowerShell 5.1，正常 Win10/11 都有。如果被组策略禁用，
在 PowerShell 里跑 `powershell -ExecutionPolicy Bypass -File scripts\windows\deploy.ps1` 看具体报错。

**提示「未找到 requirements.txt / 这个目录不是项目根目录」**
说明脚本所在的目录里没有项目代码。现在的版本会自动处理：先找一层子目录，
再不行就自动下载源码包解压进来。如果自动下载也失败（网络/代理），手动处理：
到 <https://github.com/Usagi-org/ai-goofish-monitor> → `Code` → `Download ZIP`，
解压后把 `ai-goofish-monitor-master\` 里的**全部内容**放到脚本同级目录，
（`src\`、`web-ui\`、`requirements-runtime.txt` 要和 `一键部署.bat` 平级），再运行。
注意默认分支是 **master**，拼 `main` 的下载地址会 404 —— 这也是 2026-12 之前文档里的失效链接。

**下载慢 / 卡住**
脚本按「镜像优先 + 逐个回退」的顺序下载：源码包（codeload → github → ghproxy → ghfast）、
PyPI（清华 → 阿里 → 官方）、npm（npmmirror → 官方）、Python 安装包（华为云 → 官方）。
海外网络可加 `-NoMirror` 直接用官方源。下载环节不成功时日志里会留下每个 URL 的失败原因，
在 `logs\deploy-*.log` 里搜 `download`。

**杀软/卫士报「脚本修改系统」**
脚本只写项目自己的目录 `.venv`、`tools`、`dist`、`logs`、`.runtime`，
以及安装 Python 时写当前用户目录。加信任或手动放行即可。

**`一键诊断.bat` 有什么用**
输出系统版本、Python/Node/依赖版本、`.env` 是否填了关键项（不会打印密钥）、
浏览器路径、端口占用、`state\` 里账号文件数、数据库大小、最近日志尾部，
存到 `logs\doctor-<时间>.txt`。反馈 issue 时把它和 `logs\deploy-*.log` 一起贴上。

**端口 8000 被占用**
脚本会自动换端口并写回 `.env`；也可以手动改 `.env` 的 `SERVER_PORT`，
或先 `一键停止.bat` 关掉旧进程。

**更新后页面白屏 / 还是旧界面**
Vite 产物在根目录 `dist\`，被 `.gitignore` 忽略。`git pull` 不会更新它，
所以要么用 `一键更新.bat`（会自动重建），要么手动
`cd web-ui; npm install; npm run build`。

**能不能不装任何东西、完全离线**
用 Release 便携包（内含 Python 与依赖），但**首次爬取需要联网**；
如果要连 Chromium 也一起离线，用
`build-offline-bundle.ps1 -WithChromium` 自己打一个（+150MB）。

---

## 六、作者/维护者：怎么发版

```powershell
# 在本机打一个便携包（会先构建前端，再把 Python 运行时和依赖塞进去）
powershell -ExecutionPolicy Bypass -File scripts\windows\build-offline-bundle.ps1

# 连 Chromium 一起打包（给没有任何浏览器的机器）
powershell -ExecutionPolicy Bypass -File scripts\windows\build-offline-bundle.ps1 -WithChromium

# 产物在 dist-release\，同时生成 .sha256
```

`.github/workflows/windows-portable.yml` 会在发布 Release 时自动做同样的事并上传
`ai-goofish-monitor-windows-<tag>-<日期>.zip`，用户下载解压双击即可。

手动验收清单（改脚本后至少跑一遍）：

1. 干净目录解压便携包 → 双击 `一键部署.bat` → 浏览器能打开、能登录。
2. 再双击一次 `一键部署.bat` → 提示「服务已在运行」，不重复起进程。
3. `一键停止.bat` → 端口释放、服务窗口自动关闭。
4. `一键启动.bat` → 服务恢复；`一键诊断.bat` → 报告里 `健康检查 正常`。
5. 把 `SERVER_PORT` 改成被占用的端口 → 部署自动换端口且服务正常。
