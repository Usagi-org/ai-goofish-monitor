import hashlib
import hmac
import json
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from src.app import app
from src.infrastructure.config.settings import settings
from src.infrastructure.persistence.sqlite_bootstrap import bootstrap_sqlite_storage
from src.infrastructure.persistence.sqlite_connection import sqlite_connection
from src.infrastructure.persistence.storage_names import build_result_filename


def _signature(secret: str, timestamp: str, raw: bytes) -> str:
    return hmac.new(secret.encode(), timestamp.encode() + b"." + raw, hashlib.sha256).hexdigest()


def test_mall_precheck_returns_masked_recent_samples(monkeypatch, tmp_path):
    db_path = tmp_path / "monitor.sqlite3"
    monkeypatch.setenv("APP_DATABASE_FILE", str(db_path))
    secret = "precheck-test-secret"
    settings.mall_shopping_precheck_secret = secret
    bootstrap_sqlite_storage()
    now = datetime.now(timezone.utc).replace(microsecond=0)
    records = [
        {
            "商品信息": {
                "商品ID": "1001",
                "商品标题": "MacBook Air M3 16G",
                "当前售价": "¥4,800",
                "发货地区": "浙江杭州",
                "发布时间": (now - timedelta(minutes=5)).strftime("%Y-%m-%d %H:%M"),
                "商品链接": "https://www.goofish.com/item?id=1001",
                "商品图片列表": ["https://img.alicdn.com/imgextra/i1/abc.jpg"],
            }
        },
        {
            "商品信息": {
                "商品ID": "1002",
                "商品标题": "MacBook Air M3 8G",
                "当前售价": "¥5,200",
                "发货地区": "广东深圳",
                "发布时间": (now - timedelta(minutes=10)).strftime("%Y-%m-%d %H:%M"),
                "商品链接": "https://www.goofish.com/item?id=1002",
            }
        },
    ]
    with sqlite_connection() as conn:
        for index, record in enumerate(records, 1):
            item = record["商品信息"]
            conn.execute(
                """INSERT INTO result_items (
                    result_filename, keyword, task_name, crawl_time, publish_time, price,
                    price_display, item_id, title, link, link_unique_key, seller_nickname,
                    is_recommended, analysis_source, keyword_hit_count, raw_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    build_result_filename("MacBook Air M3"), "MacBook Air M3", "task",
                    now.isoformat(), item["发布时间"], 4800 + index * 400,
                    item["当前售价"], item["商品ID"], item["商品标题"], item["商品链接"],
                    f"item:{item['商品ID']}", "seller", 0, "ai", 0,
                    json.dumps(record, ensure_ascii=False),
                ),
            )
        conn.commit()

    body = json.dumps({
        "keyword": "MacBook Air M3",
        "budget_fen": 500000,
        "regions": [{"province": "浙江", "city": "杭州"}],
        "request_id": "precheck-001",
        "buyer_key": "buyer-key-123456789",
        "draft_key": "draft-key-123456789",
    }, ensure_ascii=False, separators=(",", ":")).encode()
    timestamp = str(int(now.timestamp()))
    headers = {
        "Content-Type": "application/json",
        "X-Mall-Timestamp": timestamp,
        "X-Mall-Signature": _signature(secret, timestamp, body),
    }
    with TestClient(app) as client:
        unauthorized = client.post("/api/internal/v1/mall/shopping/precheck", content=body,
                                   headers={**headers, "X-Mall-Signature": "bad"})
        assert unauthorized.status_code == 401
        response = client.post("/api/internal/v1/mall/shopping/precheck", content=body, headers=headers)

    assert response.status_code == 200
    payload = response.json()
    assert payload["sample_count"] == 2
    assert payload["matched_24h_count"] == 1
    assert payload["previews"][0]["price_fen"] == 480000
    assert payload["previews"][0]["item_key"] == hashlib.sha256(b"1001").hexdigest()
    assert "商品链接" not in json.dumps(payload, ensure_ascii=False)
