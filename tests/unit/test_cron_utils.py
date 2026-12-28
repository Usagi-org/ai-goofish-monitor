from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

import pytest

from src.core.cron_utils import build_cron_trigger, validate_cron_expression


def test_validate_cron_expression_normalizes_alias():
    assert validate_cron_expression("@daily") == "0 0 * * *"


def test_validate_cron_expression_accepts_six_fields():
    assert validate_cron_expression("0 0 8 * * *") == "0 0 8 * * *"


def test_build_cron_trigger_accepts_alias_and_timezone():
    trigger = build_cron_trigger("@hourly", timezone="Asia/Shanghai")

    assert trigger is not None
    assert str(trigger.timezone) == "Asia/Shanghai"


def test_validate_cron_expression_rejects_invalid_value():
    try:
        validate_cron_expression("not-a-cron")
    except ValueError as exc:
        assert "支持 5 段" in str(exc)
        return

    raise AssertionError("非法 cron 应该抛出 ValueError")


def _fire_weekdays(expression: str) -> list[str]:
    """返回表达式在一个完整自然周（周一至周日）内触发的星期。"""
    tz = ZoneInfo("Asia/Shanghai")
    trigger = build_cron_trigger(expression, timezone=tz)
    now = datetime(2026, 12, 28, tzinfo=tz)  # 周一
    week_end = now + timedelta(days=7)
    names = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    fired: list[str] = []
    while True:
        next_run = trigger.get_next_fire_time(None, now)
        if next_run is None or next_run >= week_end:
            return fired
        fired.append(names[next_run.weekday()])
        now = next_run + timedelta(seconds=1)


@pytest.mark.parametrize(
    ("expression", "expected"),
    [
        # 任务表单里的两个预设
        ("0 9 * * 1-5", ["mon", "tue", "wed", "thu", "fri"]),
        ("0 10 * * 6,0", ["sat", "sun"]),
        ("0 9 * * 0", ["sun"]),
        ("0 9 * * 7", ["sun"]),
        ("@weekly", ["sun"]),
        ("0 9 * * 5-7", ["fri", "sat", "sun"]),
        ("0 9 * * 0-7", ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]),
        ("0 9 * * */2", ["tue", "thu", "sat", "sun"]),
        ("0 9 * * 1-5/2", ["mon", "wed", "fri"]),
        ("0 9 * * 1,wed", ["mon", "wed"]),
        ("0 0 9 * * 1", ["mon"]),
        ("0 9 * * mon-fri", ["mon", "tue", "wed", "thu", "fri"]),
        ("0 9 * * *", ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]),
    ],
)
def test_weekday_field_uses_standard_cron_numbering(expression, expected):
    assert _fire_weekdays(expression) == expected


@pytest.mark.parametrize("weekday", ["8", "5-1", "*/0", "1-9", "1,", "foo"])
def test_validate_cron_expression_rejects_invalid_weekday(weekday):
    with pytest.raises(ValueError, match="支持 5 段"):
        validate_cron_expression(f"0 9 * * {weekday}")
