"""What the Python relay makes of the requests of ``request_twin_test.dart``."""

import json
import logging
import sys

from tutor.relay import protocol
from tutor.relay.errors import RequestError


logging.disable(logging.CRITICAL)


def read(req):
    """The body and the lane, or why it was refused."""
    try:
        one = protocol.validate("0" * 26, req)
    except RequestError as exc:
        logging.warning("refused: %s", exc)
        return ["refused", exc.code, str(exc)]
    return [one.kind, one.lane, one.dev, one.created_ms, one.sent_at_ms, one.body]


job = json.load(sys.stdin)
json.dump(
    {
        "kinds": {
            kind: [lane, list(fields)]
            for kind, (lane, fields) in protocol.KINDS.items()
        },
        "read": [read(req) for req in job],
    },
    sys.stdout,
)
