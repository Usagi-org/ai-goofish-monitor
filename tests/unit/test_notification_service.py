import asyncio
from unittest.mock import Mock

import pytest
import requests

from src.infrastructure.external.notification_clients.base import NotificationClient
from src.infrastructure.external.notification_clients.meowpush_client import MeowPushClient
from src.infrastructure.external.notification_clients.pushplus_client import PushPlusClient
from src.infrastructure.external.notification_clients.webhook_client import WebhookClient
from src.services.notification_service import NotificationService


class _OkClient(NotificationClient):
    channel_key = "ok"
    display_name = "OK"

    async def send(self, product_data, reason):
        return None


class _FailClient(NotificationClient):
    channel_key = "fail"
    display_name = "FAIL"

    async def send(self, product_data, reason):
        raise RuntimeError("boom")


def test_notification_service_collects_success_and_failure_results():
    service = NotificationService([_OkClient(enabled=True), _FailClient(enabled=True)])

    results = asyncio.run(
        service.send_notification({"商品标题": "Sony A7M4"}, "价格合适")
    )

    assert results["ok"]["success"] is True
    assert results["ok"]["message"] == "发送成功"
    assert results["fail"]["success"] is False
    assert results["fail"]["message"] == "boom"


def test_webhook_client_renders_json_templates(monkeypatch):
    captured = {}

    class _FakeResponse:
        def raise_for_status(self):
            return None

    def _fake_post(url, headers=None, json=None, data=None, timeout=None):
        captured["url"] = url
        captured["headers"] = headers
        captured["json"] = json
        captured["data"] = data
        return _FakeResponse()

    monkeypatch.setattr("requests.post", _fake_post)

    client = WebhookClient(
        webhook_url="https://hooks.example.com/notify",
        webhook_method="POST",
        webhook_headers='{"Authorization":"Bearer token"}',
        webhook_content_type="JSON",
        webhook_query_parameters='{"task":"{{title}}"}',
        webhook_body='{"message":"{{content}}","link":"{{desktop_link}}"}',
        pcurl_to_mobile=False,
    )

    asyncio.run(
        client.send(
            {
                "商品标题": "Sony A7M4",
                "当前售价": "9999",
                "商品链接": "https://www.goofish.com/item/123",
            },
            "价格合适",
        )
    )

    assert "task=%F0%9F%9A%A8+%E6%96%B0%E6%8E%A8%E8%8D%90%21+Sony+A7M4" in captured["url"]
    assert captured["headers"]["Authorization"] == "Bearer token"
    assert captured["json"]["message"].startswith("价格: 9999")
    assert captured["json"]["link"] == "https://www.goofish.com/item/123"
    assert captured["data"] is None


def _product():
    return {
        "商品标题": "Sony A7M4",
        "当前售价": "9999",
        "商品链接": "https://www.goofish.com/item/123",
    }


def test_pushplus_client_sends_text_template_and_requires_business_code(monkeypatch):
    captured = {}

    class _FakeResponse:
        def raise_for_status(self):
            return None

        def json(self):
            return {"code": 200, "msg": "请求成功"}

    def _fake_post(url, json=None, timeout=None):
        captured["url"] = url
        captured["json"] = json
        captured["timeout"] = timeout
        return _FakeResponse()

    monkeypatch.setattr("requests.post", _fake_post)
    client = PushPlusClient("test-token", "group-code", pcurl_to_mobile=False)

    asyncio.run(client.send(_product(), "价格合适"))

    assert captured["url"] == "https://www.pushplus.plus/send"
    assert captured["json"]["token"] == "test-token"
    assert captured["json"]["topic"] == "group-code"
    assert captured["json"]["template"] == "txt"
    assert captured["json"]["content"].startswith("价格: 9999\n原因: 价格合适")


def test_pushplus_client_rejects_business_error_with_http_200(monkeypatch):
    class _FakeResponse:
        def raise_for_status(self):
            return None

        def json(self):
            return {"code": 903, "msg": "无效的用户token"}

    monkeypatch.setattr(
        "requests.post",
        lambda *args, **kwargs: _FakeResponse(),
    )
    client = PushPlusClient("bad-token", pcurl_to_mobile=False)

    with pytest.raises(RuntimeError, match="无效的用户token"):
        asyncio.run(client.send(_product(), "价格合适"))


@pytest.mark.parametrize("prefer_mobile", [True, False])
def test_meowpush_sends_product_summary_and_link(monkeypatch, prefer_mobile):
    key = "mpap" + "0" * 26
    response = Mock(status_code=200)
    response.json.return_value = {"accepted": 1, "failed": 0}
    post = Mock(return_value=response)
    monkeypatch.setattr(requests, "post", post)
    client = MeowPushClient(key, pcurl_to_mobile=prefer_mobile)
    link = "https://www.goofish.com/item?id=123"
    asyncio.run(client.send({
        "商品标题": "二手镜头",
        "当前售价": "¥1200",
        "商品链接": link,
        "商品主图链接": "https://example.com/photo",
    }, "符合预期"))
    assert post.call_count == 1
    assert post.call_args.args == ("https://send.meowpush.com/",)
    assert post.call_args.kwargs["allow_redirects"] is False
    assert post.call_args.kwargs["timeout"] == 10
    data = post.call_args.kwargs["json"]
    if prefer_mobile:
        assert data["url"].startswith("https://pages.goofish.com/sharexy?")
    else:
        assert data["url"] == link
    assert data == {
        "key": key,
        "title": "🚨 新推荐! 二手镜头",
        "body": "价格: ¥1200\n原因: 符合预期",
        "url": data["url"],
    }


@pytest.mark.parametrize("status, result", [
    (200, {"accepted": 0, "failed": 0}),
    (200, {"accepted": 1, "failed": 1, "results": [{"key": "secret"}]}),
    (200, {"accepted": True, "failed": 0}),
    (200, {"accepted": 1}),
    (200, None),
    (307, {"accepted": 1, "failed": 0}),
    (401, {"error": {"message": "secret"}}),
    (None, None),
])
def test_meowpush_failure_is_private_and_isolated(monkeypatch, status, result):
    key = "mp-unrecognized-key"
    response = Mock(status_code=status)
    response.json.return_value = result
    post = Mock(return_value=response)
    if status is None:
        post.side_effect = requests.Timeout("secret " + key)
    monkeypatch.setattr(requests, "post", post)
    service = NotificationService([MeowPushClient(key), _OkClient(enabled=True)])
    results = asyncio.run(service.send_notification({}, "🐱" * 5000))
    assert results["ok"]["success"] is True
    assert results["meowpush"]["success"] is False
    assert key not in str(results)
    assert "secret" not in str(results)
    assert post.call_count == 1
    assert post.call_args.kwargs["json"]["key"] == key
    assert len(post.call_args.kwargs["json"]["body"]) == 4000
    assert "url" not in post.call_args.kwargs["json"]


def test_meowpush_missing_or_wrong_prefix_does_not_send(monkeypatch):
    post = Mock()
    monkeypatch.setattr(requests, "post", post)
    assert not MeowPushClient().is_enabled()
    assert not MeowPushClient("   ").is_enabled()
    for key in ("", "MP-test", "other-key"):
        with pytest.raises(RuntimeError, match="mp"):
            asyncio.run(MeowPushClient(key).send({}, "测试"))
    post.assert_not_called()
