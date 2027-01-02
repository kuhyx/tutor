"""What the Python code says about each case of ``deck_twin_test.dart``."""

import json
import logging
from pathlib import Path
import sys
from urllib.parse import urlsplit

from tutor import card_visual, cards, figure, figure_expr, shader

logging.disable(logging.CRITICAL)
job = json.load(sys.stdin)
TOPIC = cards.Topic("t", "T", ("a-", "b-"))
ONE = cards.Topic("t", "T", ("a-",))


def shown(card):
    return [
        card.id,
        card.front,
        card.back,
        card.source,
        card.excerpt,
        list(card.requires),
        card.mnemonic,
        card.code,
        card.visual,
        card.source_host,
        card.topic.title,
        cards.fit_problem(card),
    ]


def card(case):
    topic = ONE if case["one"] else TOPIC
    try:
        return shown(cards.validate_card(case["raw"], topic, "f[1]", fit=case["fit"]))
    except cards.CardError as err:
        logging.warning("refused: %s", err)
        return str(err)


def deck(folder):
    try:
        return [shown(card) for card in cards.load_deck(Path(folder))]
    except cards.CardError as err:
        logging.warning("refused: %s", err)
        return str(err)


def expression(case):
    names = {"x", "k"}
    try:
        run = figure_expr.parse(case["text"], names)
    except figure_expr.ExprError as err:
        logging.warning("refused: %s", err)
        return str(err)
    values = [run({"x": x, "k": 0.5}) for x in case["at"]]
    return [None if value != value else value for value in values]


def address(text):
    try:
        cut = urlsplit(text)
        return [cut.scheme, cut.netloc, cut.path, cut.query, cut.hostname]
    except ValueError as err:
        logging.warning("refused: %s", err)
        return None


json.dump(
    {
        "here": cards.__file__,
        "schemas": json.dumps([figure.SCHEMA, shader.SCHEMA]),
        "cards": [card(case) for case in job["cards"]],
        "decks": [deck(folder) for folder in job["decks"]],
        "figures": [
            [(found := figure.check(raw))[0], found[1], list(card_visual.check(v))]
            + [card_visual.section(card_visual.check(v)[0]), json.dumps(found[0])]
            for raw, v in job["figures"]
        ],
        "shaders": [shader.clean(raw) for raw in job["shaders"]],
        "expressions": [expression(case) for case in job["expressions"]],
        "addresses": [address(text) for text in job["addresses"]],
    },
    sys.stdout,
)
