"""喵Push 通知。https://docs.meowpush.com/zh/api/#send-notifications"""
import asyncio

import requests

from .base import NotificationClient


class MeowPushClient(NotificationClient):
    channel_key = "meowpush"
    display_name = "喵Push"

    def __init__(self, key: str | None = None, pcurl_to_mobile: bool = True):
        self._key = key.strip() if isinstance(key, str) else ""
        super().__init__(enabled=bool(self._key), pcurl_to_mobile=pcurl_to_mobile)

    async def send(self, product_data: dict, reason: str) -> None:
        if not self._key.startswith("mp"):
            raise RuntimeError("喵Push 推送密钥须以 mp 开头")

        message = self._build_message(product_data, reason)
        payload = {
            "key": self._key,
            "title": message.notification_title,
            "body": f"价格: {message.price}\n原因: {message.reason}"[:4000],
        }
        link = message.mobile_link or message.desktop_link
        if link and link.startswith(("https://", "http://")) and len(link) <= 2048:
            payload["url"] = link

        try:
            response = await asyncio.to_thread(
                requests.post,
                "https://send.meowpush.com/",
                json=payload,
                timeout=10,
                allow_redirects=False,
            )
        except requests.RequestException:
            raise RuntimeError("喵Push 请求失败或超时") from None

        if not 200 <= response.status_code < 300:
            raise RuntimeError(f"喵Push 返回 HTTP {response.status_code}")

        # results 中可能包含应用和设备密钥，只提取受理与失败数。
        try:
            result = response.json()
        except ValueError:
            raise RuntimeError("喵Push 响应格式无效") from None
        if not isinstance(result, dict):
            raise RuntimeError("喵Push 响应格式无效")
        accepted, failed = result.get("accepted"), result.get("failed")
        if any(type(n) is not int or n < 0 for n in (accepted, failed)):
            raise RuntimeError("喵Push 响应格式无效")
        if accepted == 0 or failed:
            raise RuntimeError(f"喵Push 受理 {accepted}，失败 {failed}")
