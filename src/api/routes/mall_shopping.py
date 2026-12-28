"""商城专用货源预检接口。

接口只返回预检样本和脱敏商品卡片，不返回原商品链接、卖家标识或监控任务标识。
"""
from __future__ import annotations

import hashlib
import hmac
import re
from datetime import datetime, timedelta, timezone
from typing import Any

from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field

from src.infrastructure.config.settings import settings
from src.infrastructure.persistence.storage_names import build_result_filename
from src.services.result_storage_service import query_result_records
from src.services.mall_precheck_search import search as live_search


router = APIRouter(prefix="/api/internal/v1/mall/shopping", tags=["mall_shopping"])
_MAX_SKEW_SECONDS = 300
_CDN_PATTERN = re.compile(r"^https://(?:img\.alicdn\.com|gw\.alicdn\.com|img\.idlefish\.com)/[^\s?#]+$")


class Region(BaseModel):
    model_config = ConfigDict(extra="forbid")
    province: str = Field(default="", max_length=32)
    city: str = Field(default="", max_length=32)


class PrecheckRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    keyword: str = Field(min_length=1, max_length=120)
    budget_fen: int = Field(gt=0)
    regions: list[Region] = Field(default_factory=list, max_length=12)
    request_id: str = Field(min_length=8, max_length=64)
    buyer_key: str = Field(min_length=16, max_length=128)
    draft_key: str = Field(min_length=16, max_length=128)


def _verify_signature(raw: bytes, timestamp: str | None, signature: str | None) -> None:
    secret = settings.mall_shopping_precheck_secret
    if not secret or not timestamp or not signature:
        raise HTTPException(status_code=401, detail="unauthorized")
    try:
        stamp = int(timestamp)
    except ValueError:
        raise HTTPException(status_code=401, detail="unauthorized") from None
    now = int(datetime.now(timezone.utc).timestamp())
    if abs(now - stamp) > _MAX_SKEW_SECONDS:
        raise HTTPException(status_code=401, detail="unauthorized")
    expected = hmac.new(secret.encode(), timestamp.encode() + b"." + raw, hashlib.sha256).hexdigest()
    if not hmac.compare_digest(expected, signature):
        raise HTTPException(status_code=401, detail="unauthorized")


def _published_at(value: Any, fallback: datetime) -> datetime:
    text = str(value or "").strip()
    for fmt in ("%Y-%m-%d %H:%M", "%Y-%m-%d %H:%M:%S"):
        try:
            return datetime.strptime(text, fmt).replace(tzinfo=timezone.utc)
        except ValueError:
            pass
    try:
        parsed = datetime.fromisoformat(text.replace("Z", "+00:00"))
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
    except ValueError:
        return fallback


def _item_key(item: dict[str, Any]) -> str:
    raw = str(item.get("商品ID") or item.get("商品链接") or "")
    if not raw:
        raw = "|".join(str(item.get(name) or "") for name in ("商品标题", "发布时间", "当前售价"))
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def _masked_title(value: Any) -> str:
    text = re.sub(r"[^\u4e00-\u9fffA-Za-z0-9 +\-]", "", str(value or "未知商品"))
    return text[:12] + "•••"


def _price_fen(item: dict[str, Any], record: dict[str, Any]) -> int | None:
    raw = item.get("当前售价")
    if raw is None:
        raw = record.get("price")
    text = str(raw or "").replace("¥", "").replace(",", "").strip()
    if text.endswith("万"):
        text = str(float(text[:-1]) * 10000)
    try:
        return int(round(float(text) * 100))
    except (TypeError, ValueError):
        return None


def _matches_region(label: str, regions: list[Region]) -> bool:
    if not regions:
        return True
    text = label or ""
    return any(region.province in text and (not region.city or region.city in text) for region in regions)


def _preview(record: dict[str, Any], now: datetime) -> dict[str, Any] | None:
    item = record.get("商品信息", {}) or {}
    price_fen = _price_fen(item, record)
    if not price_fen or price_fen <= 0:
        return None
    published = _published_at(item.get("发布时间"), now)
    photos = []
    for photo in item.get("商品图片列表", []) or []:
        if isinstance(photo, str) and _CDN_PATTERN.fullmatch(photo):
            photos.append(photo)
    main_photo = item.get("商品主图链接")
    if isinstance(main_photo, str) and _CDN_PATTERN.fullmatch(main_photo):
        photos.insert(0, main_photo)
    return {
        "item_key": _item_key(item),
        "masked_title": _masked_title(item.get("商品标题")),
        "price_fen": price_fen,
        "region_label": str(item.get("发货地区") or "")[:32],
        "published_at": published.isoformat(),
        "description": str(item.get("商品标题") or "")[:4000],
        "photos": list(dict.fromkeys(photos))[:6],
    }


@router.post("/precheck")
async def precheck(
    request: Request,
    x_mall_timestamp: str | None = Header(default=None),
    x_mall_signature: str | None = Header(default=None),
):
    raw = await request.body()
    _verify_signature(raw, x_mall_timestamp, x_mall_signature)
    try:
        body = PrecheckRequest.model_validate_json(raw)
    except Exception:
        raise HTTPException(status_code=422, detail="validation_error") from None

    checked_at = datetime.now(timezone.utc)
    records = []
    try:
        live_items = await live_search(body.keyword)
        records = [{"商品信息": item} for item in live_items]
    except Exception:
        records = []
    if not records:
        _, records = await query_result_records(
            build_result_filename(body.keyword),
            ai_recommended_only=False,
            keyword_recommended_only=False,
            sort_by="publish_time",
            sort_order="desc",
            page=1,
            limit=20,
            include_hidden=False,
        )
    records.sort(key=lambda record: _published_at(
        (record.get("商品信息", {}) or {}).get("发布时间"), checked_at
    ), reverse=True)
    samples = []
    for record in records:
        item = record.get("商品信息", {}) or {}
        price_fen = _price_fen(item, record)
        if price_fen and _matches_region(str(item.get("发货地区") or ""), body.regions):
            samples.append((record, price_fen))
    recent_samples = [
        (record, price)
        for record, price in samples
        if checked_at - timedelta(hours=24) <= _published_at(
            (record.get("商品信息", {}) or {}).get("发布时间"), checked_at
        ) <= checked_at
    ]
    recent = [
        (_preview(record, checked_at), price)
        for record, price in recent_samples
        if price <= body.budget_fen
    ]
    previews = [preview for preview, _ in recent if preview]
    prices = [price for _, price in recent]
    latest = max((preview["published_at"] for preview in previews), default=None)
    return {
        "request_id": body.request_id,
        "status": "ok",
        "checked_at": checked_at.isoformat(),
        "sample_count": len(records),
        "applied_at_search": ["keyword"],
        "applied_in_sample": ["regions", "budget_fen"],
        "matched_24h_count": len(previews),
        "latest_match_at": latest,
        "matched_price_fen": {"min": min(prices), "max": max(prices)} if prices else None,
        "reference_24h": {
            "count": len(recent_samples),
            "over_budget_count": sum(1 for _, price in recent_samples if price > body.budget_fen),
            "min_fen": min((price for _, price in recent_samples), default=None),
            "max_fen": max((price for _, price in recent_samples), default=None),
        },
        "previews": previews,
        "upstream_called": True,
    }
