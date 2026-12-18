"""
AI 请求消息构造辅助函数
"""
import copy
import json
from typing import Dict, List, Union


TEXT_ONLY_ANALYSIS_NOTE = (
    "补充说明：本次未提供商品图片，请仅根据商品文字字段和卖家信息判断，不要推断图片内容。"
)

SELLER_PROMPT_OMIT_FIELDS = {"卖家头像链接"}
SELLER_LIST_PROMPT_OMIT_FIELDS = {"商品ID", "商品主图", "评价ID", "评价图片"}


def build_analysis_product_json(product_data: dict) -> str:
    """Build a compact prompt copy without bulky seller metadata.

    The original record is left unchanged so storage and exports retain all fields.
    """
    prompt_data = copy.deepcopy(product_data)
    seller_info = prompt_data.get("卖家信息")
    if isinstance(seller_info, dict):
        for field in SELLER_PROMPT_OMIT_FIELDS:
            seller_info.pop(field, None)
        for value in seller_info.values():
            if not isinstance(value, list):
                continue
            for entry in value:
                if isinstance(entry, dict):
                    for field in SELLER_LIST_PROMPT_OMIT_FIELDS:
                        entry.pop(field, None)
    return json.dumps(prompt_data, ensure_ascii=False)


def build_analysis_text_prompt(
    product_json: str,
    prompt_text: str,
    *,
    include_images: bool,
) -> str:
    note = "" if include_images else f"\n{TEXT_ONLY_ANALYSIS_NOTE}\n"
    value_note = (
        "\n如果商品 JSON 中包含“价格参考”或 price_insight，请结合价格位置、历史走势、"
        "配置、成色、附件、卖家信息综合判断性价比。"
        "你可以额外输出可选字段 value_score(0-100) 和 value_summary，"
        "但必须保留原有 is_recommended/reason 等字段。\n"
    )
    return f"""请基于你的专业知识和我的要求，分析以下完整的商品JSON数据：

```json
{product_json}
```

    {prompt_text}
    {value_note}
    {note}"""


def build_user_message_content(
    text_prompt: str,
    image_data_urls: List[str],
) -> Union[str, List[Dict[str, object]]]:
    if not image_data_urls:
        return text_prompt

    user_content: List[Dict[str, object]] = [
        {"type": "image_url", "image_url": {"url": url}}
        for url in image_data_urls
    ]
    user_content.append({"type": "text", "text": text_prompt})
    return user_content
