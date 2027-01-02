"""What the Python text rules say about each text of ``text_twin_test.dart``."""

import json
import sys

from tutor import card_fit, codespans, filler, math_parts, newlines, wording
from tutor.curriculum import ids

job = json.load(sys.stdin)
json.dump(
    {
        "here": codespans.__file__,
        "texts": [
            {
                "pieces": [list(piece) for piece in codespans.pieces(text)],
                "newlines": newlines.unescape(text),
                "scrubbed": wording.scrub(text),
                "math": [[p.text, p.tex, p.display] for p in math_parts.parts(text)],
                "valid": ids.valid_id(text),
                "slug": ids.slug(text),
                "again": ids.slug(text, [ids.slug(text)], "x"),
                "words": ids.tokenize(text),
                "folded": text.casefold(),
                "reply": filler.normalise(text),
                "filler": filler.is_filler(text, check_open=True),
            }
            for text in job["texts"]
        ],
        "cards": [card_fit.problem(card) for card in job["cards"]],
    },
    sys.stdout,
)
