"""Every letter that Python's ``casefold`` or ``lower`` changes, and some texts."""

import json
import sys

letters = [chr(rune) for rune in range(0x110000) if not 0xD800 <= rune < 0xE000]
json.dump(
    {
        "fold": [[ord(c), c.casefold()] for c in letters if c.casefold() != c],
        "lower": [[ord(c), c.lower()] for c in letters if c.lower() != c],
        "texts": [text.lower() for text in json.load(sys.stdin)],
    },
    sys.stdout,
)
