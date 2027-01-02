"""What the Python engine makes of the lessons of ``engine_twin_test.dart``."""

import asyncio
import json
import sys

from random_lesson import JOB, begin


async def lesson(case):
    """All steps of one."""
    one = begin(case)
    return [await one.said(step) for step in case["steps"]]


json.dump([asyncio.run(lesson(case)) for case in JOB["lessons"]], sys.stdout)
