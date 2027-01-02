"""Lets ``focus_status`` run the phone check, for ``plan_twin_test.dart``."""

from types import SimpleNamespace

from tutor.relay.chat import CHAT_HANDLERS
from tutor.relay.phone_check import PhoneCheck


def begin(engine, case):
    """A new check, which has reported nothing."""
    del engine, case
    check = PhoneCheck(SimpleNamespace())

    async def status(context):
        """One look."""
        check.w = context
        await check.tick()
        return {}

    CHAT_HANDLERS["focus_status"] = status
