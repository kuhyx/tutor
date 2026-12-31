# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""``python -m tutor [--port N] [--relay]``: serve the tutor on localhost.

``python -m tutor migrate [--data DIR]``: the one-off curriculum migration.
``python -m tutor sql-cards``: seed the SQL lesson cards (``sql_cards_cli``).
``python -m tutor js-cards``: the JavaScript method cards (``curriculum.js_cards``).
``python -m tutor sql-pack`` / ``mock-prebuild``: drill pack, pre-built mocks.
``python -m tutor subject archive|unarchive ID``: hide a subject, or undo it.
``python -m tutor merge-subjects --into ID --title T SRC...``: merge subjects.
``python -m tutor reshape-subject ID --plan FILE``: other modules, same cards.
``python -m tutor review-due SUBJECT``: re-publish its ``review_due.json`` rows.
``python -m tutor redraft start|status|drain|report``: the Opus backfill.
``python -m tutor postmortem UNIT --dry-run|--retry``: a unit's post-mortem;
``apply-postmortem UNIT [--module M]``: its approved future-module cards.
``python -m tutor module-state SUBJECT``: each module's done flag and why held.
``python -m tutor coverage SUBJECT [MODULE] [--prune]``: a gated module's problem
coverage; ``--prune`` suspends earlier untaught cards no family names.
``python -m tutor draw-cards [--subject S] [--ids A,B] [--limit N] [--dry-run]``:
a drawing for every card that has none (``curriculum.draw_cards``); ``--new``:
only the cards never asked before (``tutor-draw.timer``).
``python -m tutor fit-cards [--subject S] [--dry-run] [--data DIR]``: rewrite
every card too tall for a phone page (``curriculum.fit_cards``).
``python -m tutor worker`` runs the RTDB relay alone, ``publish-all`` publishes
every transcript once (``tutor.relay.cli``).
``python -m tutor forecast [--days N] [--sim ±N[@DAY]]``: own minutes the gate
will ask on each coming day (``tutor.forecast``).
``python -m tutor peer``: the tutor of the other PC, on this one (``tutor.peer``).
``python -m tutor phone``: phone mode (``tutor.phone``).
``python -m tutor signed-state export|absorb FILE``: signed rows between PCs.
``python -m tutor teach``: another app's agent makes a subject (``tutor.teach``).
"""

from __future__ import annotations

import argparse
import os
import socket
import sys
from typing import TYPE_CHECKING, Final

import uvicorn

from tutor import forecast, local_backfill, peer, signed_state_cli, teach
from tutor.curriculum import (
    archive,
    coverage,
    draw_cards,
    fit_cards,
    js_cards,
    merge_cli,
    migrate,
    module_state_cli,
    regen,
    reshape_cli,
    review_due_cli,
    sql_cards_cli,
)
from tutor.curriculum.redraft import cli as redraft_cli
from tutor.engine import Engine
from tutor.phone import cli as phone_cli
from tutor.postmortem import cli as postmortem_cli
from tutor.postmortem import future as postmortem_future
from tutor.relay import cli, mock_prebuild
from tutor.server import DEFAULT_PORT as SERVER_PORT
from tutor.server import create_app
from tutor.sql_pack import cli as sql_pack_cli

if TYPE_CHECKING:
    from types import ModuleType

DEFAULT_PORT = SERVER_PORT
TOOLS: Final[dict[str, ModuleType]] = {
    "regenerate": regen,
    "redraft": redraft_cli,
    "migrate": migrate,
    "sql-cards": sql_cards_cli,
    "js-cards": js_cards,
    "sql-pack": sql_pack_cli,
    "mock-prebuild": mock_prebuild,
    "subject": archive,
    "merge-subjects": merge_cli,
    "reshape-subject": reshape_cli,
    "review-due": review_due_cli,
    "postmortem": postmortem_cli,
    "apply-postmortem": postmortem_future,
    "module-state": module_state_cli,
    "coverage": coverage,
    "draw-cards": draw_cards,
    "fit-cards": fit_cards,
    "backfill-local": local_backfill,
    "forecast": forecast,
    "peer": peer,
    "phone": phone_cli,
    "signed-state": signed_state_cli,
    "teach": teach,
}


def _port_busy(port: int) -> bool:
    with socket.socket() as probe:
        return probe.connect_ex(("127.0.0.1", port)) == 0


def main(argv: list[str] | None = None) -> int:
    """Serve until interrupted; refuse loudly if the port is taken."""
    argv = sys.argv[1:] if argv is None else argv
    if argv and argv[0] in TOOLS:
        return int(TOOLS[argv[0]].main(argv[1:]))
    if argv and argv[0] in cli.COMMANDS:
        return cli.main(argv)
    parser = argparse.ArgumentParser(prog="python -m tutor", description=__doc__)
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument(
        "--simulate-time",
        action="store_true",
        help="let /api/message skip the engagement clock ahead (scripted runs only)",
    )
    parser.add_argument(
        "--fresh",
        action="store_true",
        help="do not resume today's latest session after a restart",
    )
    parser.add_argument(
        "--relay",
        action="store_true",
        default=os.environ.get("TUTOR_RELAY") == "1",
        help="also serve the phone over the Firebase relay (default: TUTOR_RELAY=1)",
    )
    args = parser.parse_args(argv)
    if _port_busy(args.port):
        print(
            f"port {args.port} is already in use; pick another with --port",
            file=sys.stderr,
        )
        return 1
    if args.relay:
        engine, sink = cli.relay_engine(simulated_time=args.simulate_time)
    else:
        engine, sink = Engine(simulated_time=args.simulate_time), None
    for card, sid in engine.repair_done_cards():
        print(f"marked {card} done from {sid}", file=sys.stderr)
    for card, sid in engine.unrefuse_done_cards():
        print(f"marked {card} done from {sid} (was refused)", file=sys.stderr)
    engine.backfill_today()
    engine.record_module_states()
    if not args.fresh and engine.resume_latest():
        print(f"resumed session {engine.session_id}", file=sys.stderr)
    app = create_app(engine, port=args.port)
    if sink is not None:
        cli.with_relay(app, engine, sink)
        print("tutor: Firebase relay enabled", file=sys.stderr)
    print(f"tutor: http://127.0.0.1:{args.port}/app/", file=sys.stderr)
    uvicorn.run(app, host="127.0.0.1", port=args.port, log_level="warning")
    return 0


if __name__ == "__main__":
    sys.exit(main())
