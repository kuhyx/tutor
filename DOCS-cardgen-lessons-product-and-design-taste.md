# Card-generation lessons: "Product and design taste (Paul Graham)"

What the whole subject (2026-11-10 to 2026-12-05) says about drafting cards
and questioning the learner, and the rule each lesson became. Data: the
subject's `cards.json`, `paths.json`, the 443 `log.jsonl` events, the 128
session transcripts and the 2026-11-21 redraft report (read-only copies).

## The numbers

- 10 modules, one per pinned essay, all mastered; 120 cards (2 suspended by
  the redraft), 66 with a mnemonic; 122 `taught` (3 re-taught after a free
  or local model taught them: 6 `unchecked`, 6 `checked`).
- 303 reviews (1 undone): Good 263, Again 32 (10.6%), Hard 8, **Easy 0**.
  Easy is never used, so "too easy" cards cannot be read from ratings.
  First review: 17 Again of 118 cards.
- 666 tutor turns (52 words mean, one over 150), 624 answered questions,
  median 5 turns to `card_done` (max 13). 84 checks posed, 16 graded "not
  yet" (5 of them free/local-model artefacts: empty check, empty feedback).
- 4 flags, no learner `card_edit`, one tutor `add` (refused).

## Findings and the rule each became

### 1. List cards are 4x harder (card rule `list_recall`)

The 7 fronts that ask for 2-3 parallel items ("Which three traits ...",
"What two components ...") drew 8 Again in 23 reviews (35%; Again+Hard
48%) against 8.6% for the other 111 cards. `three-traits` 1,1,3,3,1,3;
`fatal-pinch` 1,1,3; `idea-as-vector` 1,3,1,2,2,3; `three-ways-good-helps`
Again at its first review, then flagged: *"3 ways, I suggest creating 4
questions in total, 1 for morale 2. for making other people want to help 3.
to help the startup be decisive, and after user passes all three the final
4 question where user just lists out those 3"*. Other subjects: 36.8% vs
30.5% (7 list cards), same direction.
Rule: a list card comes after one card per item and `requires` them
(`quality.LIST`, code-checked in drafting; repair splits it).

### 2. "Say the author's exact words" cards fail (card rule `exact_wording`)

`who-wants-now` ("What question does Graham say to ask yourself ...")
1,3,1,3,3,3; `wish-someone-else-solved` 3,1,1,3 and a failed check on
"What problems SHOULD be solved"; `hiring-too-fast-killer` ("one-line
answer") 1,3; `relentlessly-resourceful-founder` ("In two words ..."). 5 Again
in 14 reviews (36%). In teaching, the tutor then had the learner guess the
wording: "How would you word the idea-search question as that customer's
wish?". Rule: ask what the idea says or does; never the source's phrasing
(`quality.WORDING`, code + judge).

### 3. Convoluted or vague fronts get flagged (card rule `plain_front`)

Two of the four flags are wording:
- `mission-hard-to-kill` "How does a sense of mission from doing good repay
  a startup for not choosing a more selfish project?" (the source sentence
  turned into a question): *"I understand what this question is asking about
  but it is asked in such a convoluted way"*.
- `see-ugliness` "Why is intolerance for ugliness not enough, by itself, to
  do great work?": *"it should be more of 'What in addition to intolerance
  for ugliness you need to do great work?'"*.
- `hackers-are-makers` "What do hackers and painters have in common?" has
  many right answers but one expected ("makers"): 1,3,1,1,3,3,3,3, tied
  for the most Again of any card.
- Outside terms the front leans on: `upwind-of-revenue` (*"no expert in
  sailing :p"*, a failed check, Again); `stateless-good` (*"can we actually
  put it in a separate card, I think I should know what it is"*).
Rule: the plain direct question; no hiding negation; an open front names
what its answer is about; an outside term is explained in the front
(`quality.PLAIN`, judge).

### 4. Diagnosing names and coined terms wastes the first turn (tutor rule 1, paths)

Rule 1 told the tutor to ask what the learner knows about every key term.
23 first turns asked "what do you know about" a name or coined term: Kelly
Johnson, G. H. Hardy, Leonardo's *Ginevra de' Benci*, the Altair, Gates and
Allen, Stripe, Y Combinator (twice), a "Collison installation", "schlep".
34 of 203 first-turn answers were "no idea"/"nothing" (17%) against 30 of
421 later (7%). In `hackers-are-makers` the tutor asked what "maker" means,
a word only in the answer, then passed the check on its own seeded term.
A local-model turn asked about "underlying conditions" before showing it:
*"no idea, did you ever used that word?"*.
Rule 1 now: names and source-coined terms are introduced in one sentence,
never asked about, nor a word only in the answer or not yet shown. The
paths' `opening` may not ask about them; `tell` lists them.

### 5. The tutor tried to make the learner derive the author's opinion (tutor rule 3, paths)

- `startup-definition` (7-word front): 11 questions over 6 minutes ("Would
  you call that T-shirt company a startup?") before the definition; the
  learner never agreed: *"I would not but I guess paul graham does eh?"*.
  Its current path still says to state the wording "once the learner has
  reasoned about it".
- `default-alive-or-dead-question`: *"I do not see how this line of
  questioning is supposed to lead me to knowing the answer to this
  question"*; `benevolent-project-company`: *"not sure how your line of
  questions should point me at an answer"*.
- `three-ways-good-helps`: "Which of the three benefits do you think Graham
  stresses most?" -> "morale I guess".
- `good-weekly-rate`: "what weekly growth rate would you guess counts as
  good?" -> "no idea, 2?", then 5% compounded over 52 weeks: *"you are asking
  me to calculate compound growth in my head which is crazy"* (the redraft
  later suspended the card).
Rule 3 now: the source's definition, claim, coined term, number or emphasis
is stated after at most one question, then applied; never "guess what the
author thinks"; disagreement is answered with "that is the source's view";
"I can't see where this leads" gets the answer; no multi-step mental
arithmetic. Paths' `tell` carries the source's own claims and terms.

### 6. Judgement questions posed as having one answer (tutor rule 11)

`research-vs-human`, multiple choice "Which would a mathematician prefer?":
*"I feel like you are asking me a subjective question ... you just want to
treat them all as one mass?"*; then "Is that a good tool?" -> *"good based on
what?"*; `language-not-marble`: *"depends what am I doing with it"*.
Rule 11 now: a "prefer"/"good" question names its standard or is asked
open, without choices.

### 7. Grading: right answers failed, cued answers passed (tutor rule 5, paths)

Failed though arguably right:
- `benevolent-project-company` 12-02 "so that it can get funding more
  easily" failed ("Close, but ..."); 12-04 "because it would be easier for
  them to get money which they need anyway for maintenance" passed.
- `upwind-of-revenue` "does not generate revenues yet but it has potential"
  failed on "without having to force a bad product on reluctant users", a
  clause of the back that the excerpt does not contain.
- `stripe-example` "They were solving the EASIER problem?" failed because
  "choosing the easier problem implies a choice".
Passed though not recalled:
- `three-ways-good-helps`: the items drawn out one by one with leading
  questions, one given away; Again at the first review, then the flag.
  `three-traits` likewise ("Your own need for the thing is one of them").
- `default-alive-or-dead-question`: "Your answer, combined with your
  earlier ..., is the card's answer" right after the complaint above.
- 55 cards finished without a formal check: 18% Again at the first review,
  against 11% for the 62 finished on a check; sessions of 7+ turns 25%.
Rule 5 now: the pass bar is the excerpt's point (a clause the back adds
beyond it is never required); a list passes only when one reply names every
item uncued; context completes an answer but never stands in for one.
`draft_prompt.FIELDS`: the back states nothing its excerpt does not
support. Paths' `pass_criterion`: the excerpt's point; lists uncued.

### 8. An edit announced before it happened (tutor rule 15)

`stateless-good`: "Good call, I've added a separate card for 'stateless'",
then, a turn later, "the new 'stateless' card was refused" (its quote was
not on the Wikipedia page). Rule 15 now: say what you are changing, never
that it is done; the app confirms each edit.

### 9. The redraft reused an id for a different fact (no change)

52 cards went rev 1 -> 2 on 2026-11-21, 26 with a clearly different front;
their 50 later reviews were 47 Good, so the carry-over mostly worked.
`see-ugliness` was taught as "how do most beautiful things come to be
made?" and kept its id as "why is intolerance for ugliness not enough?",
which was then flagged. The matcher prompt already says "the same fact";
one case is not enough to change it.

### 10: Small cards teach a rule

The user liked the time-table cards (note #17, 2026-12-19).
Each card shows two lines, `0 3 * 6 *` and `0 3 * * 6`.
It asks which one runs on day 6 of the week at 3:00.
The next card asks what the 6 means in each line.
He wants this in more decks, with lots of small cards.

The rule: teach a rule by use, one small test at a time.
Each card shows one line and asks for one exact answer.
You pick a line, work out a sum, or read a field.
Lots of small cards beat one big card.
The judge flags a deck that only tells the rule.

## Module and plan level (no change)

- Every module got 11-12 cards whatever the essay's length: 1,021 words
  (`relres`, 93 words per card, e.g. "In two words, what does Paul Graham
  say it takes ...") to 7,298 (`startupideas`). The short module drew 0
  Again in 22 reviews: easy, maybe padded, but nothing shows harm, and the
  draft prompt already says "never pad".
- Overlap: the four default-alive cards and the s-curve pair (split after
  the flag) were taught back to back with no complaint; no duplicates
  flagged. Order (one essay per module, `requires` DAG) drew no complaint.
- "Over to you:" ends 102 of 666 turns: allowed by rule 10, never
  objected to.

## Where the rules live

| Lesson | Code |
| --- | --- |
| 1-3 | `tutor/curriculum/quality.py` (`LIST`, `WORDING`, `PLAIN`), `quality_judge.py` (repair splits lists; judge skips `LIST`), `vet.py` (passes `requires`) |
| 4-5, 7 | `tutor/prompt_rules.py` rules 1, 3, 5; `tutor/curriculum/paths.py` (`opening`, `tell`, `pass_criterion`) |
| 6, 8 | `tutor/prompt_rules_tail.py` rules 11, 15 |
| 7 | `tutor/curriculum/draft_prompt.py` (`back`, `requires`) |
| 10 | `tutor/curriculum/quality.py` (`CONCRETE`), read by the drafter, the judge and the repair; `tutor/prompt_rules.py` rule 2 |
