"""OpenAI 兼容模型服务商（Provider）预设目录。

所有服务商都通过 OpenAI 兼容的 /chat/completions 或 /responses 接口调用，
因此这里只声明预设名称、Base URL 与推荐模型，不引入额外 SDK 依赖。
用户可以随时选择「自定义」并填写任意兼容地址。
"""
from __future__ import annotations

from typing import Dict, List, Optional

DEFAULT_PROVIDER_ID = "custom"

PROVIDER_PRESETS: List[Dict[str, object]] = [
    {
        "id": "openai",
        "label": "OpenAI",
        "base_url": "https://api.openai.com/v1",
        "models": ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "o4-mini"],
        "supports_vision": True,
        "docs": "https://platform.openai.com/api-keys",
        "note": "官方接口，需自备 API Key。",
    },
    {
        "id": "deepseek",
        "label": "DeepSeek",
        "base_url": "https://api.deepseek.com/v1",
        "models": ["deepseek-chat", "deepseek-reasoner"],
        "supports_vision": False,
        "docs": "https://platform.deepseek.com/api_keys",
        "note": "价格低，适合文字分析；不支持图片输入。",
    },
    {
        "id": "dashscope",
        "label": "阿里云百炼 / 通义千问",
        "base_url": "https://dashscope.aliyuncs.com/compatible-mode/v1",
        "models": ["qwen-vl-max", "qwen-plus", "qwen-max", "qwen2.5-vl-72b-instruct"],
        "supports_vision": True,
        "docs": "https://bailian.console.aliyun.com/",
        "note": "qwen-vl 系列支持图片分析，推荐国内直连。",
    },
    {
        "id": "zhipu",
        "label": "智谱 GLM",
        "base_url": "https://open.bigmodel.cn/api/paas/v4",
        "models": ["glm-4v-plus", "glm-4-plus", "glm-4-flash"],
        "supports_vision": True,
        "docs": "https://open.bigmodel.cn/usercenter/apikeys",
        "note": "glm-4v 系列支持图片，flash 版本成本极低。",
    },
    {
        "id": "moonshot",
        "label": "Moonshot Kimi",
        "base_url": "https://api.moonshot.cn/v1",
        "models": ["moonshot-v1-8k-vision-preview", "moonshot-v1-32k", "kimi-latest"],
        "supports_vision": True,
        "docs": "https://platform.moonshot.cn/console/api-keys",
        "note": "长上下文能力较好。",
    },
    {
        "id": "siliconflow",
        "label": "硅基流动 SiliconFlow",
        "base_url": "https://api.siliconflow.cn/v1",
        "models": [
            "Qwen/Qwen2.5-VL-72B-Instruct",
            "deepseek-ai/DeepSeek-V3",
            "Qwen/Qwen2.5-72B-Instruct",
        ],
        "supports_vision": True,
        "docs": "https://cloud.siliconflow.cn/account/ak",
        "note": "聚合多家开源模型，统一 OpenAI 兼容调用。",
    },
    {
        "id": "openrouter",
        "label": "OpenRouter",
        "base_url": "https://openrouter.ai/api/v1",
        "models": ["openai/gpt-4o-mini", "anthropic/claude-3.5-sonnet", "google/gemini-2.0-flash-001"],
        "supports_vision": True,
        "docs": "https://openrouter.ai/keys",
        "note": "一个 Key 调用多家模型，适合海外网络环境。",
    },
    {
        "id": "ollama",
        "label": "本地 Ollama",
        "base_url": "http://127.0.0.1:11434/v1",
        "models": ["qwen2.5vl:7b", "llama3.1:8b", "qwen2.5:14b"],
        "supports_vision": True,
        "docs": "https://ollama.com/download",
        "note": "本机推理，API Key 可任意填写（如 ollama）。",
    },
    {
        "id": "custom",
        "label": "自定义 OpenAI 兼容服务",
        "base_url": "",
        "models": [],
        "supports_vision": True,
        "docs": "",
        "note": "填写任意兼容 /v1/chat/completions 的地址，例如自建网关或中转服务。",
    },
]


def list_provider_presets() -> List[Dict[str, object]]:
    return PROVIDER_PRESETS


def get_provider_preset(provider_id: Optional[str]) -> Optional[Dict[str, object]]:
    normalized = (provider_id or "").strip().lower()
    for preset in PROVIDER_PRESETS:
        if preset["id"] == normalized:
            return preset
    return None


def resolve_base_url(provider_id: Optional[str], fallback: str = "") -> str:
    """Provider 已选且未自定义地址时，回落到预设 Base URL。"""
    preset = get_provider_preset(provider_id)
    if preset and preset.get("base_url"):
        return str(preset["base_url"])
    return fallback
