"""The cards about SQL and the ids of the drills of Python."""

import json
import sys

import sql_drills as sd

from tutor.curriculum.sql_bank import BANK
from tutor.sql_pack import SPECS

sys.stdin.read()  # a job that nobody reads breaks the pipe of the sender
json.dump(
    [
        {key: [vars(card) for card in cards] for key, cards in BANK.items()},
        [sd.DrillSpec.from_mapping(spec).digest() for spec in SPECS],
    ],
    sys.stdout,
)
