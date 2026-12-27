# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A phone's subject changes: taken once, and newer PC work is never lost."""

from __future__ import annotations

import asyncio
import copy
import json
from typing import TYPE_CHECKING, Any

import pytest

from tutor import feedback, phone_subjects
from tutor.curriculum.records import CardRec, Plan
from tutor.curriculum.subject_store import Change, SubjectStore, plan_json
from tutor.phone.units import base_hash, card_core, plan_core
from tutor.relay.e2e import ROOT
from tutor.relay.phone_intake import PhoneIntake
from tutor.tests._fake_rtdb import FakeRtdb
from tutor.tests._fakes import FakeSession
from tutor.tests._relay_support import wiring
from tutor.tests.test_engine import make
from tutor.tests.test_phone_take import DEV

if TYPE_CHECKING:
    from pathlib import Path

META = {"title": "Coils", "goal": "wind one", "status": "active", "created": 1}


def card(front: str) -> dict[str, Any]:
    rec = CardRec(module="m1", order=0, front=front, back="b", source="s", excerpt="e")
    return rec.to_json()


def module(mid: str, **more: Any) -> dict[str, Any]:
    return {"id": mid, "title": mid.upper(), **more}


def plan(*modules: dict[str, Any], notes: str = "") -> dict[str, Any]:
    raw = {"rev": 1, "status": "approved", "notes": notes, "modules": list(modules)}
    return plan_json(Plan.from_json(raw))


def change(**parts: Any) -> dict[str, Any]:
    out = {"new": False, "meta": META, "plan": None, "cards": {}, "concepts": []}
    return out | parts


def edit(old: dict[str, Any] | None, new: dict[str, Any] | None) -> dict[str, Any]:
    base = None if old is None else base_hash(card_core(old))
    return {"base": base, "card": new}


def replan(old: dict[str, Any], new: dict[str, Any]) -> dict[str, Any]:
    return {"base": base_hash(plan_core(old)), "plan": new}


def fronts(store: SubjectStore) -> dict[str, str]:
    return {cid: c.front for cid, c in store.cards("coils").items()}


def send(store: SubjectStore, ulid: str, sent: object) -> dict[str, Any]:
    return phone_subjects.take(store, "coils", DEV, ulid, sent, 5)


def seeded(tmp_path: Path) -> SubjectStore:
    store = SubjectStore(tmp_path)
    first = change(
        new=True,
        plan={"base": None, "plan": plan(module("m1", status="ready"))},
        cards={"c1": edit(None, card("one")), "c2": edit(None, card("two"))},
        concepts=[{"name": "Flux"}],
    )
    assert send(store, "u0", first) == {"rev": 1, "conflict": False, "at": 5}
    return store


def test_a_new_subject_is_created_and_applied_once(tmp_path: Path) -> None:
    store = seeded(tmp_path)
    assert fronts(store) == {"c1": "one", "c2": "two"}
    cards = store.cards("coils")
    del cards["c2"]
    meta = store.need_meta("coils")
    write = store.dir("coils") / "cards.json"
    write.write_text(json.dumps({c: r.to_json() for c, r in cards.items()}))
    again = change(new=True, cards={"c2": edit(None, card("two"))})
    assert send(store, "u0", again)["rev"] == meta.rev  # taken: not applied again
    assert fronts(store) == {"c1": "one"}


def test_phone_only_changes_are_taken_and_new_ones_joined(tmp_path: Path) -> None:
    store = seeded(tmp_path)
    old = plan(module("m1"))
    new = plan(module("m1", title="Coil"), module("m2"))
    sent = change(
        meta=META | {"title": "Winding"},
        plan=replan(old, new),
        cards={
            "c1": edit(card("one"), card("uno")),
            "c2": edit(card("two"), None),
            "c3": edit(None, card("three")),
        },
        concepts=[{"name": "flux"}, {"name": "Turns"}],
    )
    assert send(store, "u1", sent) == {"rev": 2, "conflict": False, "at": 5}
    assert fronts(store) == {"c1": "uno", "c3": "three"}
    got = store.plan("coils")
    assert got is not None
    assert [m.title for m in got.modules] == ["Coil", "M2"]
    assert got.modules[0].status == "ready"  # the PC's own state
    assert got.rev == 2
    assert store.need_meta("coils").title == "Winding"
    assert [c["name"] for c in store.concepts("coils")] == ["Flux", "Turns"]
    assert feedback.load() == []


def test_a_clash_keeps_both_versions(tmp_path: Path) -> None:
    store = seeded(tmp_path)
    old = plan(module("m1"))
    mine = change(
        plan=replan(old, plan(module("m1"), notes="pc")),
        cards={"c1": edit(card("one"), card("pc")), "c2": edit(card("two"), None)},
    )
    phone_subjects.take(store, "coils", "other-device", "u1", mine, 5)
    theirs = change(
        meta=META | {"title": "Phone"},
        plan=replan(old, plan(module("m1"), module("m9"), notes="phone")),
        cards={
            "c1": edit(card("one"), card("phone")),
            "c2": edit(card("two"), card("deux")),
        },
    )
    before = copy.deepcopy(theirs)
    for _ in range(2):
        assert send(store, "u2", theirs)["conflict"]
    (store.root / phone_subjects.STATE).unlink()  # a crash before the record
    assert send(store, "u2", theirs)["conflict"]
    assert fronts(store) == {"c1": "pc"}
    got = store.plan("coils")
    assert got is not None
    assert got.notes == "pc"
    assert [m.id for m in got.modules] == ["m1", "m9"]  # the new one is joined
    assert store.need_meta("coils").title == "Coils"
    kept = store.dir("coils") / "conflicts" / "u2.json"
    assert json.loads(kept.read_text()) == before
    assert len(feedback.load()) == 1


def test_the_phones_own_earlier_change_is_no_clash(tmp_path: Path) -> None:
    store = seeded(tmp_path)
    for ulid, front in (("u1", "v2"), ("u2", "v3"), ("u3", "one")):
        sent = change(cards={"c1": edit(card("one"), card(front))})
        assert not send(store, ulid, sent)["conflict"]
        assert fronts(store)["c1"] == front
    stale = change(cards={"c2": edit(card("two"), card("two"))})
    send(store, "u4", change(cards={"c2": edit(card("two"), card("zwei"))}))
    assert not send(store, "u5", stale)["conflict"]  # back again, on purpose
    assert fronts(store)["c2"] == "two"


def test_an_unchanged_copy_never_overwrites_the_pcs(tmp_path: Path) -> None:
    store = seeded(tmp_path)
    mine = change(cards={"c1": edit(card("one"), card("pc"))})
    phone_subjects.take(store, "coils", "other-device", "u1", mine, 5)
    same = change(cards={"c1": edit(card("one"), card("one"))})
    assert not send(store, "u2", same)["conflict"]
    assert fronts(store)["c1"] == "pc"


def test_unusable_parts_are_kept_aside(tmp_path: Path) -> None:
    store = seeded(tmp_path)
    bad = change(
        plan={"base": None, "plan": {"modules": "no"}},
        cards={"Bad Id": edit(None, card("x")), "c4": {"card": {"front": "x"}}},
    )
    assert send(store, "u1", bad)["conflict"]
    assert fronts(store) == {"c1": "one", "c2": "two"}
    gone = phone_subjects.take(store, "removed", DEV, "u2", change(), 5)
    assert gone == {"rev": 0, "conflict": True, "at": 5}
    assert store.meta("removed") is None
    broken = change(new=True, meta={"title": "x"})
    assert phone_subjects.take(store, "other", DEV, "u3", broken, 5)["conflict"]
    assert (store.dir("other") / "conflicts" / "u3.json").is_file()


def test_the_intake_merges_answers_and_publishes_the_profile(tmp_path: Path) -> None:
    fake, eng = FakeRtdb(), make(tmp_path, FakeSession())
    intake = PhoneIntake(wiring(fake, eng, lambda: 7.0))
    sent = change(new=True, cards={"c1": edit(None, card("one"))})
    fake.set(f"{ROOT}/phone/{DEV}/subjects/coils/u1", sent)
    asyncio.run(intake.sync())
    store = eng.ctx.subjects
    assert fake.get(f"{ROOT}/phone/{DEV}/taken/u1") == {
        "rev": 1,
        "conflict": False,
        "at": 7000,
    }
    assert fronts(store) == {"c1": "one"}
    assert fake.get(f"{ROOT}/phone/profile") is None
    (store.dir("coils") / "profile.json").write_text('{"domain": "em"}')
    for _ in range(2):
        asyncio.run(intake.sync())
    assert fake.get(f"{ROOT}/phone/profile") == {
        "v": 1,
        "sha": base_hash({"coils": {"domain": "em"}}),
        "profile": {"coils": {"domain": "em"}},
    }
    assert store.need_meta("coils").rev == 1


def test_a_change_taken_again_changes_nothing(tmp_path: Path) -> None:
    """The PC stopped after the write, before the answer: the same change again."""
    store = seeded(tmp_path)
    kept = plan(module("m1", status="ready"))
    sent = change(
        plan={"base": base_hash(plan_core(kept)), "plan": kept},
        cards={"c1": edit(card("one"), card("uno")), "c3": edit(None, card("x"))},
    )
    assert not send(store, "u1", sent)["conflict"]
    before = (fronts(store), store.plan("coils"))
    assert not send(store, "u1", sent)["conflict"]
    assert (fronts(store), store.plan("coils")) == before


@pytest.mark.parametrize(
    ("here", "there", "kept"),
    [
        ("review_only", "completed", "review_only"),
        ("completed", "active", "completed"),
        ("active", "completed", "completed"),
        ("draft", "active", "active"),
    ],
)
def test_the_phones_meta_never_undoes_the_pcs(
    tmp_path: Path, here: str, there: str, kept: str
) -> None:
    store = seeded(tmp_path)
    meta = store.need_meta("coils")
    meta.status = here
    store.commit("coils", meta, Change())
    old = plan(module("m1", status="ready"))
    new = plan(module("m1", status="ready"), notes="more")
    sent = change(meta=META | {"status": there}, plan=replan(old, new))
    send(store, "u1", sent)
    meta = store.need_meta("coils")
    assert meta.status == kept
