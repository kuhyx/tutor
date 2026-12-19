# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``stats.today.active_minutes``: the day's engaged time across sessions.

A new card is a new session, so the Session header shows the day's totals
(kuhy, 2026-10-12: after Next card it dropped to "Active 0 min").
"""

from __future__ import annotations

from datetime import UTC, datetime
import json
from typing import TYPE_CHECKING, Any

from tutor import unavailable
from tutor.credit import target_minutes
from tutor.curriculum.stats import active_minutes, stats
from tutor.tests._cur import make_ctx

if TYPE_CHECKING:
    from pathlib import Path

T = 1_800_000_000.0


def _session(root: Path, name: str, learner_at: list[float]) -> None:
    body = {"message": "Q?", "low_effort": False, "check": None, "check_result": None}
    events: list[dict[str, Any]] = [
        {"type": "start", "card": "c", "t": T},
        {"type": "tutor", "t": T + 1, "turn": body},
    ]
    for at in learner_at:
        events += [
            {"type": "learner", "text": "an answer", "t": at, "msg_id": f"m{at}"},
            {"type": "tutor", "t": at + 1, "turn": body},
        ]
    (root / "sessions").mkdir(parents=True, exist_ok=True)
    text = "".join(json.dumps(e) + "\n" for e in events)
    (root / "sessions" / f"{name}.jsonl").write_text(text, encoding="utf-8")


def test_active_minutes_sum_the_days_sessions(tmp_path: Path) -> None:
    assert active_minutes(tmp_path / "sessions", "2027-01-15") == 0
    _session(tmp_path, "20270115-080000-aaaa", [T + 100, T + 200, T + 300])
    _session(tmp_path, "20270115-090000-bbbb", [T + 150, T + 290])
    _session(tmp_path, "20270114-090000-cccc", [T + 250])  # another day
    _session(tmp_path, "20270115-nope", [T + 250])  # not a session id
    (tmp_path / "sessions" / "20270115-100000-dddd.jsonl").write_text(
        "", encoding="utf-8"
    )  # nothing resumable in it
    one = active_minutes(tmp_path / "sessions", "2027-01-15")
    assert one >= 7  # both sessions' engaged time counts, not just the newest
    assert active_minutes(tmp_path / "sessions", "2027-01-14") < one


def test_stats_today_carries_active_minutes(tmp_path: Path) -> None:
    ctx, _ = make_ctx(tmp_path)
    today = stats(ctx, minutes={})["today"]
    assert today["active_minutes"] == 0


def test_the_target_follows_the_weekday_quota() -> None:
    # earned_time from 2026-10-12: 15 Tue-Thu, 30 Mon/Fri, 50 at the weekend.
    def on(day: int) -> int:
        noon = datetime(2026, 10, day, 12, tzinfo=UTC).astimezone()
        return target_minutes(noon.replace(hour=12).timestamp())

    assert [on(d) for d in (12, 13, 14, 15, 16, 17, 18)] == [30, 15, 15, 15, 30, 50, 50]
    assert on(11) == 60  # before the quota: one unit per minute


def test_credited_minutes_pass_60_on_a_bigger_target(
    tmp_path: Path, monkeypatch: Any
) -> None:
    """The cap is the day's target, not a fixed 60 (kuhy, 2026-12-19: stuck at 60/72)."""
    import tutor.curriculum.stats as stats_mod

    ctx, fakes = make_ctx(tmp_path)
    monkeypatch.setattr(stats_mod, "target_minutes", lambda _ts: 72)
    day = stats_mod.local_day(fakes.clock() / 1000)[0]
    assert stats(ctx, minutes={day: 70})["today"]["credited_minutes"] == 70
    assert stats(ctx, minutes={day: 90})["today"]["credited_minutes"] == 72


def test_stats_today_names_an_open_outage(tmp_path: Path) -> None:
    """Start must know Claude is out before it sends (fallback, e79be0be-0)."""
    ctx, fakes = make_ctx(tmp_path)
    now = fakes.clock() / 1000
    assert stats(ctx, minutes={})["today"]["unavailable"] is None
    unavailable.record("rate_limit", now - 60, now + 600, root=ctx.data_dir)
    today = stats(ctx, minutes={})["today"]
    assert today["unavailable"] == {"until": int(now + 600), "reason": "rate_limit"}
    unavailable.record("network", now - 7200, root=ctx.data_dir)  # long over
    assert stats(ctx, minutes={})["today"]["unavailable"]["reason"] == "rate_limit"
