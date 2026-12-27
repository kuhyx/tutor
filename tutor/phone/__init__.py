# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""Phone mode: the whole tutor on the phone while the PC is unreachable.

``python -m tutor phone`` (started by ``scripts/phone_backend.sh`` inside
claude-phone's Debian) runs the normal engine and relay lanes on a database
that lives in memory (``local_only``); only ``sync`` talks to Firebase, and
only to ``log/<own device>`` and ``phone/<own device>``
(``DOCS-contract-phone.md``).
"""
