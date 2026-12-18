import json

from src.ai_message_builder import build_analysis_product_json


def test_analysis_json_omits_bulky_seller_metadata_without_mutating_record():
    record = {
        "商品信息": {"商品ID": "item-1", "商品标题": "Camera"},
        "卖家信息": {
            "卖家昵称": "seller",
            "卖家头像链接": "https://example.test/avatar.png",
            "卖家发布的商品列表": [
                {
                    "商品ID": "listing-1",
                    "商品标题": "Lens",
                    "商品主图": "https://example.test/lens.jpg",
                    "商品价格": 100,
                }
            ],
            "卖家收到的评价列表": [
                {
                    "评价ID": "review-1",
                    "评价内容": "good",
                    "评价图片": ["https://example.test/review.jpg"],
                }
            ],
        },
    }

    payload = json.loads(build_analysis_product_json(record))

    assert payload["商品信息"]["商品ID"] == "item-1"
    assert payload["卖家信息"]["卖家昵称"] == "seller"
    assert "卖家头像链接" not in payload["卖家信息"]
    assert payload["卖家信息"]["卖家发布的商品列表"] == [
        {"商品标题": "Lens", "商品价格": 100}
    ]
    assert payload["卖家信息"]["卖家收到的评价列表"] == [{"评价内容": "good"}]

    seller = record["卖家信息"]
    assert seller["卖家头像链接"] == "https://example.test/avatar.png"
    assert seller["卖家发布的商品列表"][0]["商品ID"] == "listing-1"
    assert seller["卖家收到的评价列表"][0]["评价图片"] == [
        "https://example.test/review.jpg"
    ]


def test_analysis_json_is_compact_and_handles_missing_seller_info():
    record = {"商品信息": {"商品ID": "item-2"}}

    encoded = build_analysis_product_json(record)

    assert "\n" not in encoded
    assert json.loads(encoded) == record
