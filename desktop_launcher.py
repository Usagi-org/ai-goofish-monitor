"""桌面启动入口：启动本地 API，在系统浏览器中打开 Web 管理界面。"""
from __future__ import annotations

import os
import socket
import sys
import threading
import time
import webbrowser
from pathlib import Path

import uvicorn

# First-run configuration template for the desktop edition. AI settings are
# intentionally blank so the user chooses a provider and supplies their own key
# in Settings -> AI Model instead of inheriting someone else's endpoint.
DESKTOP_ENV_TEMPLATE = """\
# 闲鱼智能监控 · 桌面版配置
# 请在网页端「系统设置 -> AI 模型」中选择服务商并填写你自己的 API Key，
# 本文件会被自动更新；也可以在此手工编辑。

# --- AI ---
AI_PROVIDER=custom
OPENAI_BASE_URL=
OPENAI_MODEL_NAME=
OPENAI_API_KEY=

# --- 运行时 ---
RUN_HEADLESS=true
SERVER_PORT=8000
TASK_LOG_RETENTION_DAYS=7

# --- 通知（可选）---
NTFY_TOPIC_URL=
BARK_URL=
WX_BOT_URL=
TELEGRAM_BOT_TOKEN=
TELEGRAM_CHAT_ID=
"""


def _resource_dir() -> Path:
    """Return bundled resources in frozen mode, or the source root in dev mode."""
    if getattr(sys, "frozen", False):
        return Path(getattr(sys, "_MEIPASS", Path(sys.executable).resolve().parent))
    return Path(__file__).resolve().parent


def _user_data_dir() -> Path:
    """Keep mutable user data outside the temporary PyInstaller extraction dir."""
    local_app_data = Path(os.environ.get("LOCALAPPDATA", Path.home() / "AppData" / "Local"))
    return local_app_data / "AiGoofishMonitor"


def _port_available(host: str, port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as server:
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            server.bind((host, port))
        except OSError:
            return False
    return True


def _wait_for_server(url: str, host: str, port: int, timeout: float = 20.0) -> bool:
    """Wait until our server accepts connections before opening the browser."""
    import urllib.error
    import urllib.request

    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            with urllib.request.urlopen(f"{url}/health", timeout=0.5) as response:
                if response.status == 200:
                    return True
        except (OSError, urllib.error.URLError):
            # Do not open an unrelated service if the port was already occupied.
            if not _port_available(host, port):
                return False
            time.sleep(0.25)
    return False


def _sync_assets(resources: Path, user_data: Path) -> None:
    """Mirror read-only bundled assets into the writable data directory.

    The backend serves `dist/`, `static/` and reads `prompts/` through relative
    paths, and the process working directory is the per-user data folder, so the
    assets must exist there rather than inside the (read-only) bundle.
    """
    import shutil

    for folder in ("dist", "static"):
        source = resources / folder
        if not source.is_dir():
            continue
        target = user_data / folder
        if target.exists():
            shutil.rmtree(target, ignore_errors=True)
        shutil.copytree(source, target, dirs_exist_ok=True)

    # Prompts are user-editable through the UI: seed them once, never overwrite.
    source_prompts = resources / "prompts"
    target_prompts = user_data / "prompts"
    if source_prompts.is_dir():
        shutil.copytree(source_prompts, target_prompts, dirs_exist_ok=True)


def run_app() -> None:
    resources = _resource_dir()
    user_data = _user_data_dir()
    user_data.mkdir(parents=True, exist_ok=True)

    # The bundle is read-only/temporary under one-file PyInstaller. Store writable
    # application state in LocalAppData and use bundled paths only for assets.
    os.chdir(user_data)
    os.environ.setdefault("APP_DATABASE_FILE", str(user_data / "data" / "app.sqlite3"))
    os.environ.setdefault("SERVER_PORT", "8000")
    os.environ.setdefault("WEB_USERNAME", "admin")
    os.environ.setdefault("WEB_PASSWORD", "admin123")
    os.environ.setdefault("RUNNING_IN_DESKTOP", "true")

    if str(resources) not in sys.path:
        sys.path.insert(0, str(resources))
    browser_path = resources / "ms-playwright"
    if browser_path.exists():
        os.environ.setdefault("PLAYWRIGHT_BROWSERS_PATH", str(browser_path))

    # Required project folders live under the per-user writable directory.
    for directory in ("data", "images", "state", "prompts", "logs", "jsonl", "price_history"):
        (user_data / directory).mkdir(parents=True, exist_ok=True)

    env_file = user_data / ".env"
    if not env_file.exists():
        # Never copy the repository .env.example: it ships a placeholder key and
        # someone else's endpoint. The desktop app starts unconfigured and the
        # user picks a provider and pastes their own key in Settings -> AI Model.
        env_file.write_text(DESKTOP_ENV_TEMPLATE, encoding="utf-8")

    # Point legacy relative resource paths at bundled read-only assets.
    os.environ.setdefault("PROMPTS_DIR", str(resources / "prompts"))
    os.environ.setdefault("STATIC_DIR", str(resources / "static"))

    # Materialise dist/static/prompts next to the writable data folder.
    _sync_assets(resources, user_data)

    from src.app import app
    from src.infrastructure.config.settings import settings

    host = "127.0.0.1"
    port = settings.server_port
    if not _port_available(host, port):
        print(
            f"端口 {port} 已被占用。请关闭已有的闲鱼监控程序，"
            "或在 %LOCALAPPDATA%\\AiGoofishMonitor\\.env 中修改 SERVER_PORT。",
            file=sys.stderr,
        )
        raise SystemExit(2)

    url = f"http://{host}:{port}"
    threading.Thread(
        target=lambda: webbrowser.open(url),
        name="open-web-ui",
        daemon=True,
    ).start()

    uvicorn.run(
        app,
        host=host,
        port=port,
        log_level="info",
        reload=False,
    )


if __name__ == "__main__":
    run_app()
