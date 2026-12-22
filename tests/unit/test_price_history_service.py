import pytest

from src.services.price_history_service import (
    build_item_price_context,
    build_price_history_insights,
    load_price_snapshots,
    parse_price_value,
    record_market_snapshots,
)


def test_record_market_snapshots_and_build_price_history_insights(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    seen_item_ids = set()

    run1_items = [
        {
            "商品ID": "1001",
            "商品标题": "Sony A7M4 单机",
            "当前售价": "¥10000",
            "商品标签": ["验货宝"],
            "发货地区": "上海",
            "卖家昵称": "卖家A",
            "商品链接": "https://www.goofish.com/item?id=1001",
            "发布时间": "2026-01-01 09:00",
        },
        {
            "商品ID": "1002",
            "商品标题": "Sony A7M4 套机",
            "当前售价": "¥12000",
            "商品标签": ["包邮"],
            "发货地区": "杭州",
            "卖家昵称": "卖家B",
            "商品链接": "https://www.goofish.com/item?id=1002",
            "发布时间": "2026-01-01 10:00",
        },
    ]
    run2_items = [
        {
            "商品ID": "1001",
            "商品标题": "Sony A7M4 单机",
            "当前售价": "¥9500",
            "商品标签": ["验货宝"],
            "发货地区": "上海",
            "卖家昵称": "卖家A",
            "商品链接": "https://www.goofish.com/item?id=1001",
            "发布时间": "2026-01-02 09:00",
        },
        {
            "商品ID": "1003",
            "商品标题": "Sony A7M4 全套",
            "当前售价": "¥13000",
            "商品标签": ["同城"],
            "发货地区": "南京",
            "卖家昵称": "卖家C",
            "商品链接": "https://www.goofish.com/item?id=1003",
            "发布时间": "2026-01-02 11:00",
        },
    ]

    inserted_run1 = record_market_snapshots(
        keyword="sony a7m4",
        task_name="Sony A7M4 监控",
        items=run1_items,
        run_id="run-1",
        snapshot_time="2026-01-01T12:00:00",
        seen_item_ids=seen_item_ids,
    )
    assert len(inserted_run1) == 2

    inserted_run2 = record_market_snapshots(
        keyword="sony a7m4",
        task_name="Sony A7M4 监控",
        items=run2_items,
        run_id="run-2",
        snapshot_time="2026-01-02T12:00:00",
        seen_item_ids=set(),
    )
    assert len(inserted_run2) == 2

    snapshots = load_price_snapshots("sony a7m4")
    assert len(snapshots) == 4

    insights = build_price_history_insights("sony a7m4")
    assert insights["market_summary"]["sample_count"] == 2
    assert insights["market_summary"]["avg_price"] == 11250.0
    assert insights["market_summary"]["min_price"] == 9500.0
    assert insights["history_summary"]["unique_items"] == 3
    assert len(insights["daily_trend"]) == 2
    assert insights["daily_trend"][0]["day"] == "2026-01-01"
    assert insights["daily_trend"][1]["day"] == "2026-01-02"

    item_context = build_item_price_context(
        snapshots,
        item_id="1001",
        current_price=9500.0,
    )
    assert item_context["observation_count"] == 2
    assert item_context["min_price"] == 9500.0
    assert item_context["max_price"] == 10000.0
    assert item_context["price_change_amount"] == -500.0
    assert item_context["deal_label"] == "高性价比"


@pytest.mark.parametrize('raw', [
    '万', '约1万', 'NaN', 'Infinity', '-inf', '1e308万',
    float('nan'), float('inf'), True, 10 ** 400,
])
def test_invalid_price_is_not_an_observation(raw):
    assert parse_price_value(raw) is None


@pytest.mark.parametrize(('raw', 'expected'), [
    ('¥1,200.50', 1200.5),
    (' ￥1.25万 ', 12500),
    ('0.000123万', 1.23),
    (0, 0),
    (10.126, 10.13),
])
def test_parse_price_scales_before_rounding(raw, expected):
    assert parse_price_value(raw) == expected


def test_invalid_quotes_do_not_interrupt_batch_or_reserve_item_id(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    seen = set()
    records = record_market_snapshots(
        keyword='相机',
        task_name='相机价格',
        run_id='mixed',
        items=[
            {'商品ID': 'a', '当前售价': '¥500'},
            {'商品ID': 'b', '当前售价': '约1万'},
            {'商品ID': 'c', '当前售价': 'Infinity'},
            {'商品ID': 'b', '当前售价': '￥1.2万'},
        ],
        seen_item_ids=seen,
    )
    assert seen == {'a', 'b'}
    assert [row['price'] for row in records] == [500, 12000]
    stored = load_price_snapshots('相机')
    assert {row['item_id']: row['price'] for row in stored} == {'a': 500, 'b': 12000}
    summary = build_price_history_insights('相机')['market_summary']
    assert summary['sample_count'] == 2
    assert summary['avg_price'] == 6250


def test_context_uses_last_two_valid_observations_and_normalizes_market():
    snapshots = [
        {'item_id': 'a', 'price': '¥1,200'},
        {'item_id': 'a', 'price': '暂无'},
        {'item_id': 'a', 'price': '0.1万'},
        {'item_id': 'a', 'price': 'NaN'},
    ]
    market = [
        {'item_id': 'b', 'price': '￥1,400'},
        {'item_id': 'c', 'price': '约1万'},
        {'item_id': 'd', 'price': 800},
    ]
    context = build_item_price_context(
        snapshots, item_id='a', current_price=None, market_snapshots=market,
    )
    assert context['observation_count'] == 2
    assert context['current_price'] == 1000
    assert context['price_change_amount'] == -200
    assert context['price_change_percent'] == -16.67
    assert context['market_avg_price'] == 1100
    assert context['median_price'] == 1100


def test_all_invalid_history_matches_missing_item():
    snapshots = [
        {'item_id': 'a', 'price': None},
        {'item_id': 'a', 'price': '万'},
        {'item_id': 'b', 'price': 100},
    ]
    context = build_item_price_context(snapshots, item_id='a', current_price=50)
    assert context == build_item_price_context([], item_id='a', current_price=50)


def test_zero_current_price_does_not_fall_back_to_history():
    context = build_item_price_context(
        [{'item_id': 'a', 'price': '¥100'}], item_id='a', current_price=0,
    )
    assert context['current_price'] == 0
