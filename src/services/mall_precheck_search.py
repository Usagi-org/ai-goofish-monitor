"""商城预检使用的轻量闲鱼搜索。只读取搜索页样本，不进入商品详情和 AI 分析。"""
from __future__ import annotations

import json
import os
from pathlib import Path
from urllib.parse import quote


async def search(keyword: str) -> list[dict]:
    from playwright.async_api import async_playwright
    from src.config import RUN_HEADLESS, STATE_FILE
    from src.parsers import _parse_search_results_json
    from src.scraper import (
        _clean_kwargs,
        _build_context_overrides,
        _build_extra_headers,
        _default_context_options,
        _is_login_url,
        _resolve_browser_channel,
        is_search_results_response,
        prepare_chromium_launch_args,
    )

    state_file = _find_state_file(STATE_FILE)
    if not state_file:
        return []
    async with async_playwright() as playwright:
        browser = await playwright.chromium.launch(
            headless=RUN_HEADLESS,
            channel=_resolve_browser_channel(),
            args=prepare_chromium_launch_args(),
        )
        context_options = _default_context_options()
        storage_state = state_file
        snapshot = _load_state_snapshot(state_file)
        if isinstance(snapshot, dict) and any(key in snapshot for key in ("env", "headers", "page", "storage")):
            storage_state = {"cookies": snapshot.get("cookies", [])}
            context_options.update(_build_context_overrides(snapshot))
            extra_headers = _build_extra_headers(snapshot.get("headers"))
            if extra_headers:
                context_options["extra_http_headers"] = extra_headers
        context = await browser.new_context(
            storage_state=storage_state,
            **_clean_kwargs(context_options),
        )
        page = await context.new_page()
        try:
            url = "https://www.goofish.com/search?q=" + quote(keyword)
            async with page.expect_response(is_search_results_response, timeout=30000) as response_info:
                await page.goto(url, wait_until="domcontentloaded", timeout=60000)
            if _is_login_url(page.url):
                return []
            response = await response_info.value
            try:
                await page.get_by_text("新发布", exact=True).click(timeout=3000)
                async with page.expect_response(is_search_results_response, timeout=15000) as sorted_response:
                    await page.get_by_text("最新发布", exact=True).click(timeout=3000)
                response = await sorted_response.value
            except Exception:
                pass
            if not response.ok:
                return []
            return (await _parse_search_results_json(await response.json(), "商城预检"))[:20]
        finally:
            await context.close()
            await browser.close()


def _find_state_file(default: str) -> str | None:
    candidates = [default]
    state_dir = os.getenv("ACCOUNT_STATE_DIR", "state")
    candidates.extend(str(path) for path in sorted(Path(state_dir).glob("*.json")))
    for filename in candidates:
        path = Path(filename)
        if not path.is_file():
            continue
        try:
            json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        return str(path)
    return None


def _load_state_snapshot(filename: str) -> dict | None:
    try:
        return json.loads(Path(filename).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
