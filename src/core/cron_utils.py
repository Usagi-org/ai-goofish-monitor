"""
Cron 解析与校验工具。
"""
from __future__ import annotations

import re
from typing import Optional

from apscheduler.triggers.cron import CronTrigger

CRON_ALIASES = {
    "@yearly": "0 0 1 1 *",
    "@annually": "0 0 1 1 *",
    "@monthly": "0 0 1 * *",
    "@weekly": "0 0 * * 0",
    "@daily": "0 0 * * *",
    "@midnight": "0 0 * * *",
    "@hourly": "0 * * * *",
}

# APScheduler 的数字星期从周一开始（0=周一），而标准 cron 从周日开始（0 和 7 都是周日）。
# 下标为标准 cron 的星期数字，值为 APScheduler 能识别且没有歧义的英文缩写。
CRON_WEEKDAY_NAMES = ("sun", "mon", "tue", "wed", "thu", "fri", "sat", "sun")
_NUMERIC_WEEKDAY_PATTERN = re.compile(r"(?:\*|(\d+)(?:-(\d+))?)(?:/(\d+))?")

CRON_FORMAT_HINT = (
    "Cron 表达式无效。支持 5 段（分 时 日 月 周）、"
    "6 段（秒 分 时 日 月 周）和常见别名（@hourly/@daily/@weekly/@monthly/@yearly）。"
    "示例：*/15 * * * *、0 8 * * *、0 0 8 * * *、@daily。"
)


def normalize_cron_expression(value: Optional[str]) -> Optional[str]:
    if value is None:
        return None

    normalized = " ".join(str(value).strip().split())
    if not normalized:
        return None

    return CRON_ALIASES.get(normalized.lower(), normalized)


def _convert_weekday_field(field: str) -> str:
    """把标准 cron 的数字星期转换成 APScheduler 的英文缩写，其余写法原样返回。"""
    return ",".join(_convert_weekday_part(part) for part in field.split(","))


def _convert_weekday_part(part: str) -> str:
    match = _NUMERIC_WEEKDAY_PATTERN.fullmatch(part)
    if part == "*" or match is None:
        return part

    first, last, step = (int(g) if g is not None else None for g in match.groups())
    if first is None:
        first, last = 0, 6
    elif last is None:
        last = first if step is None else 6
    if step is None:
        step = 1
    if step < 1 or first > last or last > 7:
        raise ValueError(f"无效的星期字段: {part}")

    names = [CRON_WEEKDAY_NAMES[day] for day in range(first, last + 1, step)]
    return ",".join(dict.fromkeys(names))


def build_cron_trigger(
    expression: str,
    *,
    timezone=None,
) -> CronTrigger:
    normalized = normalize_cron_expression(expression)
    if normalized is None:
        raise ValueError(CRON_FORMAT_HINT)

    parts = normalized.split()
    try:
        if len(parts) == 5:
            parts = ["0", *parts]

        if len(parts) == 6:
            second, minute, hour, day, month, day_of_week = parts
            return CronTrigger(
                second=second,
                minute=minute,
                hour=hour,
                day=day,
                month=month,
                day_of_week=_convert_weekday_field(day_of_week),
                timezone=timezone,
            )
    except ValueError as exc:
        raise ValueError(CRON_FORMAT_HINT) from exc

    raise ValueError(CRON_FORMAT_HINT)


def validate_cron_expression(value: Optional[str]) -> Optional[str]:
    normalized = normalize_cron_expression(value)
    if normalized is None:
        return None

    build_cron_trigger(normalized)
    return normalized
