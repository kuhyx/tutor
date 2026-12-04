# Free and local model review: Claude outage, 2-4 Dec 2026

Claude was unavailable from Wed 2 Dec 11:28 to Fri 4 Dec 09:00 local time
(unix 1796207308-1796374800, `unavailable.jsonl`, reason `rate_limit`).
This document reviews every tutor turn written in that window by the
**free** model (OmniRoute `free-best`) or the **local** model (Ollama qwen3
through `FallbackSession`). It compares them with what Claude does, and with
Claude's own re-checks on Friday.

Sources (read only): `~/.local/share/tutor/sessions/*.jsonl`, `log.jsonl`,
`requests_done.jsonl` (request errors), `progress.json`,
`subjects/*/cards.json`.

How the backend was identified. The old rows have no `backend` field. Free
turns carry a `ui.trace` with a `thinking` entry (the Claude CLI talking to the
gateway). Local turns have no trace. Every tutor row inside the window
matches the session lists given for this review. The Friday turns of
20261203-115645 (after the resume at 11:03) carry a trace and are Claude's.

All times are local (CET).

## 1. Summary

| | Free | Local |
|---|---|---|
| Sessions | 5 (3 with turns, 2 died on a schema error) | 7 (5 own + 2 resumed: 20261130-112145, 20261130-123924) |
| Tutor turns | 9 | 48 |
| Failed requests (`error_max_structured_output_retries`) | 4 | 0 |
| Checks posed (real question, in `check` or in `message`) | 2 in `check`, 1 core question in `questions` | 6 (4 first posed in `check`, 2 first posed only in `message`) |
| Grades (`check_result` with content) | 2 passes, 0 fails (plus 4 empty grades and 1 placeholder) | 9: 7 passes, 2 fails |
| Distinct cards passed | 2 (+1 ended with no check at all) | 5 |
| "Card done" claims | 3 `card_done: true` turns (1 also says "This card is done.") | 7 turns say "The card is done" / "is now complete" in `message` (`card_done` was forced false); kuhy then pressed "Mark card done" on all 5 cards |
| Passes Claude would not give | 2 of 2 (+ the no-check done) | 4 of 5 cards (all but fifo-stands-for) |

So 7 distinct cards were passed by a weak model. Claude would not have given
6 of those passes as they were given. Claude re-checked the 3 free cards on
Friday. It failed users-have-money, which the free model had passed, and
passed the other two on a cold check. None of the 5 local cards has been
re-checked by Claude yet.

Fault classes found (counts are turns unless stated; details in section 3):

| # | Fault class | Free | Local |
|---|---|---|---|
| F1 | Probing turned into a guessing game, check right after he said the word | 0 | 1 session (4 probes) |
| F2 | Answer revealed in `message`, then checked in the same or next turn | 2 | 5 (4 sessions) |
| F3 | `questions` choices give the answer away; a "(picked option)" answer leads to a pass | 1 | 0 |
| F4 | Empty `check: {question: ""}` / empty `check_result: {passed:false, feedback:""}` on turns with no check | 4 empty checks, 4 empty grades | 0 |
| F5 | Check posed in `message` (or `questions`) while `check` is null | 1 (in `questions`) | 2 |
| F6 | Model says the card is done | 3 | 7 (5 cards) |
| F7 | No valid structured output (`error_max_structured_output_retries`) | 4 requests | 0 |
| F8 | Grade with no open check (graded a check posed only in `message`) | 1 placeholder grade | 2 |
| F9 | Check re-posed in the same turn that passes it (a pass loop) | 0 | 4 |
| F10 | Pass on an echo of the model's own words | 1 | 2 |
| F11 | Vague or unanswerable probes; image shown with no explanation | 1 | 7 confused answers |
| F12 | Empty check opened a phantom check in the engine | 3 sessions | 0 |

## 2. Sessions

Verdicts: **pass** / **fail** = `check_result.passed`; **done** = a card-done
claim; **Q** = an item in `questions` (not graded unless noted).

### 2.1 Free sessions

#### 20261203-104549 - benevolent-project-company (Thu 10:45)

Back: "Running it would cost money, and funding that with grants and donations
would be a pain." The card had local turns on Wed (2.2.4) that ended in a fail.

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 10:46 | Q x3: "What does 'benevolent project' mean...", "ongoing costs once it had many users?", "grants and donations versus earning revenue?" | "a project aimed at making a world better place without aiming to make much money"; "server costs, electricity, maintenance"; "the first part sounds harder" | (no grade) | Fine as probing. |
| 10:53 | Message gives Graham's exact line ("It would cost something to run, and it would be a pain to fund with grants and donations") and the conclusion. Then Q: "Why does Graham conclude the benevolent email service has to be a company?" `check: {question: ""}`, `check_result: {passed:false, feedback:""}` | (his first reply at 10:55 was lost to a schema error, see F7) "It would cost something to run it anyway, and getting funds through grants and donation is painful" | (no grade) | Not a check: the card's front is posed in `questions` right after the back was quoted. Claude teaches with an example, then poses the front in `check` without quoting the back. |
| 10:56 | - | - | **done**: "That's exactly right ... This card is done." `card_done: true`, `concepts_mastered`. No `check_result`. | Not done: no check was posed or graded. Claude poses the check cold and grades it. (Claude did this on Fri and passed him, section 4.) |

Faults: F2, F4 (1 empty check, 1 empty grade), F5, F6, F7, F12.

#### 20261203-223523 - users-have-money (Thu 22:35)

No turns. The session start failed: `error_max_structured_output_retries`
(`/check`, `/check_result`, `/diagram` must be object or null). kuhy started
again as 20261203-223635. Fault: F7.

#### 20261203-223635 - users-have-money (Thu 22:36)

Back: "Its users have money: being loved by people who have money puts revenue
within the company's reach."

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 22:36 | Q with choices: "Two free services are equally loved... One's users are well-off; the other's have almost nothing... Which is easier to turn into a valuable business, and why?" Choices: "Both are equally easy" / "The service with well-off users" / "...little money". `check: {question:""}`, `check_result: {passed:false, feedback:""}` | Typed "first one because other user has money" (lost to a schema error at 22:37). Then tapped: "The service with well-off users (picked option)" | (engine: TAPPED, phantom check attempt 1) | The question carries the answer: the "well-off users" option is the card's back. Claude asks him to state what makes Google valuable, with no choices. |
| 22:38 | Message: "Correct - the service with well-off users is easier to monetize because revenue ultimately comes from what users can spend." `check`: "Why does that make the business more valuable?" `check_result: {passed:false, feedback:""}` | "because their customers actually have money they can spend" | (empty grade; the engine counted it as attempt 1, so the next answer was the last attempt) | The model said "Correct" and gave the reason ("what users can spend") before the why. His why repeats it. Claude does not say the reason first; it asks the card's own question. |
| 22:38 | - | - | **pass** ("identified that users having money is what makes a loved free service valuable"); **done** `card_done: true` | Not a pass: he picked the option, then restated the model's sentence. On Fri Claude asked "What does Graham say makes Google so valuable?" cold and he failed twice ("their potential how many customers they had"). |

Faults: F3, F4 (1 empty check, 2 empty grades), F6, F7, F10, F12.

#### 20261203-223834 - mean-eventually-fails (Thu 22:38)

Back: "A change in the underlying conditions: when it comes, all the mistreated
customers escape."

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 22:38 | Q x3: "What does 'stay big by being mean' mean to you?", "What do you think 'underlying conditions' refers to?", "Why would customers stay with a company that mistreats them?" `check: {question:""}`, `check_result: {passed:false, feedback:""}` | "no idea"; "no idea, did you ever used that word?"; "because they have no choice" | (phantom check opened) | Asking what an unseen term means is a guess. Claude introduces the quote first, then probes one thing. |
| 22:40 | Message states the whole answer: "What eventually ends the meanness? A change in those underlying conditions - a new technology, a competitor... When the cage door opens, all the mistreated customers leave at once." Then Q: "What kind of change could open that exit?" and `check`: the card's front. `check_result: {passed:false, feedback:"Waiting for learner's answer to the check question."}` | Q: "when a new technology develops or a new competitor appears"; check: "A new technology or a competitor" | (placeholder grade) | The check comes in the same turn as the answer. Claude teaches, then asks the front in a later turn without the answer on screen. |
| 22:40 | `check: {question:""}` | - | **pass** ("a change in underlying conditions opens the exit"); **done** `card_done: true` | Not a pass as given: he repeated two words from the message he had just read. Claude's cold check on Fri passed "Competition or new technology", so the content holds. |

Faults: F2, F4 (2 empty checks, 1 empty grade), F5 (the same question in both `questions` and `check`), F6, F8 (placeholder), F10, F11, F12.

#### 20261203-224053 - three-ways-good-helps (Thu 22:40)

No turns. The `next` request failed with `error_max_structured_output_retries`.
The free model never taught this card. Claude taught it from scratch on Fri
(20261204-101339). Fault: F7.

### 2.2 Local sessions

Local turns never set `card_done` (`_KEPT_OUT` in `local_session.py`). They
still wrote "The card is done" in `message`, and kuhy pressed "Mark card done"
each time (`card_done_manual` rows).

#### 20261130-112145 - business-model-later (resumed Wed 11:28)

Back: "Because making money is much easier than building something great, not
because making money is unimportant."

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 11:28 | Q: "Which job is harder: building something people love, or figuring out how to earn money from it?" | "the first one" | (no grade) "That matches Graham's point." | An either/or with the answer implied. Claude asks him to explain, not to pick. |
| 11:28 | Q: "Does Graham think money doesn't matter...?" | "it matters for sure, but if you focus only on it you lose sight of what's important" | (no grade) | Fine. |
| 11:29 | Q x2: "Which startup has better potential: loved product but no money plan, or pricing plan but no love?", "Why?" | "the first one, so what if you have good pricing plan if no one spends money" | (no grade) | Leading either/or again. |
| 11:30 | Q: "Why does Graham say not to worry about the business model early, if money matters?" | "we should focus on good product and money will follow" | (no grade) | Fine probe. |
| 11:30 | Message quotes the back: "Graham says: 'Not because making money is unimportant, but because it's so much easier than building something great.'" plus "It's about relative difficulty." `check`: the card's front | "because making money is easier than making good product" | - | The check is posed under the quoted answer. Claude closes the gap from his "money will follow" with an example, then checks in a later turn. |
| 11:30 | - | - | **pass**; message: "The card is done. You've mastered 'business-model-later'." | Not a pass: he reworded the quote shown in the same turn. Claude would re-check later, cold. |

Faults: F2, F6, F10.

#### 20261202-113112 - two-principles-charity (Wed 11:31, phone)

Back: "A description of a charity."

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 11:31 | Q: "What does 'don't worry too much about making money' mean when building a product?" | "focus on creating good product" | (no grade) | Fine. |
| 11:32 | Q: "What kind of organization makes something people want but doesn't care much about money?" | "non profit?" | (no grade) "on the right track" | Probe 1 of the guessing game. |
| 11:35 | Q: "What does the combination ... describe, beyond just a nonprofit?" | "it describes an attitude of creating something good first and focusing on money later" | (no grade) | Probe 2. |
| 11:35 | Q: "What specific kind of organization does this combination describe? ... in one word?" | "startup?" | (no grade) | Probe 3: "in one word" makes it a word hunt. |
| 11:36 | Q: "...Not a startup, not a nonprofit - what is it?" | "charity?" | (no grade) | Probe 4: elimination. After two misses Claude stops and teaches the point (Graham's joke that the two rules describe a charity, and why). |
| 11:36 | Message "Here is a check." `check`: the card's front | "charity" | - | The check comes 5 seconds after he guessed the word. It tests nothing. |
| 11:36 | - | - | **pass**; "The card is done." | Not a pass: the word came from elimination. Claude asks why the two rules add up to a charity, cold, later. |

Faults: F1, F6.

#### 20261202-113635 - upwind-of-revenue (Wed 11:36, phone)

Back: "Like a ship upwind that decides when and if to engage, Craigslist could
choose to make more money, without having to force a bad product on reluctant
users."

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 11:36 | Q (with a ship painting): "What does the upwind ship get to decide in a naval battle?" | "the direction?" | (no grade) | Fine probe. |
| 11:51 | Q: "What does the upwind ship control?" (message already says "It can wait, or even avoid the fight") | "no idea, no expert in sailing :p" | (no grade) | Claude says the sailing fact plainly; it is not the point of the card. |
| 11:59 | Message: "The upwind ship controls when to fight." Q: "What choice would a company with millions of loyal users have...?" | "whether they want to start charging" | (no grade) | Fine. |
| 11:59 | Message: "Yes - it can choose when to start charging... That's what 'upwind' means." Q: "What does Craigslist's position give it, in terms of money?" | "no idea, it does not give them money right? maybe potential" | (no grade) | The meaning was given here. |
| 12:01 | Message: "...the power to decide when and whether to make more money. It doesn't have to force a bad product on users... That's being 'upwind' of enormous revenue." Q: "Why can Craigslist avoid making a bad product?" | "because it can take time and prepare good product" | (no grade) | Full back now stated. |
| 12:01 | Q: "What can a company do without hurting users...?" | "it can work on the product diligently and carefully" | (no grade) | Repeats the same point. |
| 12:03 | Message restates the back, then "Now, here's the check: What does Graham mean by calling Craigslist 'upwind' of enormous revenues?" (also in `questions`). `check`: null | "it means they have a lot of potential revenue and as such can work on product nicely" | (engine: no open check) | Check posed in `message` only. Claude puts it in `check`, and not under the restated answer. |
| 12:04 | `check` (posed now) + `check_result` in the same turn | - | **pass**; "The card is done." | Not a pass: "potential revenue" misses the choice ("decides when and if"), and the answer followed a restatement. Graded with no open check. Claude asks what being upwind lets Craigslist decide. |

Faults: F2, F5, F6, F8, F9 (posed and passed in one turn), F11 (an unrelated "Maya 1.svg" image was shown).

#### 20261202-120517 - benevolent-project-company (Wed 12:05, phone)

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 12:05 | Q: "What ongoing costs would such a service face every month?" | "server costs?" | (no grade) | Fine. |
| 12:05 | Q: "How would you pay for that if you had no goal of making money?" | "no idea, money from investors? crowdfunding?" | (no grade) | Fine. |
| 12:05 | Q: "Why would asking people to give money or applying for grants be a 'pain'?" | "because it's hard to convince either people or institutions to give you money" | (no grade) | The "pain" wording comes from the back. Acceptable. |
| 12:06 | Q: "Would you rather spend your time building the service... or constantly asking for money?" | "the first one, it is more fun" | (no grade) | Leading either/or. |
| 12:06 | Q: "How can you keep the service running without that burden?" | "no idea, not sure how your line of questions should point me at an answer" | (no grade) | He says the chain is a guessing game. Claude teaches here. |
| 12:07 | Message gives the answer ("the only way ... is to build a company ... the 'pain' of grants and donations"). Q: "Why might turning it into a company be the practical way...?" | "because it is easier to get money if you are a company" | (no grade) | Answer given, then asked. |
| 12:08 | "Here is a check." `check`: the card's front | "so that it can get funding more easily" | - | Check in the next turn after the reveal. |
| 12:08 | Re-teaches the gap; re-poses the same `check`, plus a second Q in `questions` | (session ended) | **fail**: "Close - but the full reason is that running it costs money, and funding it through grants and donations would be a 'pain'." | Correct grade. This is the one local verdict Claude would give too. Claude would not add a second question beside the re-posed check. |

Faults: F2, F11 (learner complaint). No pass. Card not marked done here.

#### 20261130-123924 - fifo-stands-for (resumed Thu 11:31)

Back: "First in, first out."

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| (Mon, Claude) | Q with choices: "LIFO and FIFO differ only in their first letter. What does that one letter change...?" | "LIFO stands for LAST in first out and FIFO stands for FIRST in first out" | - | - |
| 11:32 | Message: "You've correctly identified that FIFO stands for 'First in, first out.' This is the exact answer..." `check`: "What does the abbreviation FIFO stand for?" | "First in first out" | - | He had already said it unprompted. Claude would grade that and end, or check once. |
| 11:35 | `check` re-posed (same question) + `check_result` | "First in first out" (sent again) | **pass**; "The card is now complete." | The pass itself is right. But the check was re-posed with the pass, so the engine kept asking. |
| 11:35 | same | "First in first out" (third time) | **pass**; "The card is now complete." | Loop. |
| 11:35 | same | - | **pass**; "The card is now complete." | Loop. kuhy pressed "Mark card done". |

Faults: F6 (3), F9 (3). This is the one local pass Claude would also give.

#### 20261203-113601 - queue-head-index-no-moving (Thu 11:36)

Back: "A head index that moves forward past each removed element, so the stored
items stay where they are."

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 11:36 | Q: "What do you think 'head index' means in this context?" | "it's the index of the element that's at the start?" | (no grade) | Fine. |
| 11:36 | Q: "After removing the front element, what should the head index become, and why don't the other values need to move?" (array [5, 8, 2, 9]) | "the head index should become the index just before the head index..." | (no grade) "Close" | Two questions in one. Claude asks one. |
| 11:40 | Message: "The values 8, 2, and 9 stay in their slots... Only the head index changes." Q: "If we keep removing elements, what will happen to the head index over time?" | "I don't understand the question" | (no grade) | Vague probe. |
| 11:46 | Q: "What will the head index be after four removals from a four-element array?" | "it will not point at anything because array will be empty" | (no grade) | Fine. |
| 11:48 | Q: "Why is using `shift()` ... inefficient for a queue?" | "because it moves the entire queue back" | (no grade) | Fine. |
| 11:53 | Message: "with a head index, we only advance the index, never move the data." Then "Now, here is a check: What makes it unnecessary to move the remaining items after a dequeue...?" `check` null, no `questions` | "we just move the last element of queue" (plain text, no Q label) | (engine: no open check) | Check in `message` only, under the answer. |
| 11:54 | Message: "The key is ... using a head index that moves forward past each removed element." `check` re-posed + `check_result` | - | **fail**: "should focus on the head index advancing past removed elements" | The fail is right, but it graded a check that was never open, and it gave the back word for word. |
| 11:56 | - | "because the head index advances past removed elements" | **pass**; "The card is done." | Not a pass: an echo of the sentence above. Claude asks him to explain with the [5, 8, 2, 9] example what moves and what stays. |

Faults: F2 (2 turns), F5, F6, F8, F10, F11.

#### 20261203-115645 - nearest-smaller-stack-candidates (Thu 11:56; Claude from Fri 11:08)

Local turns on Thu only (7). No check was posed, no grade, no done.

| Turn | Posed | kuhy's answer | Model's verdict | What Claude would do instead |
|---|---|---|---|---|
| 11:56 | Q: "Could 7 ever be the answer for 5 or any later value?" | "No, because 7 is bigger than 5" | (no grade) | Fine. |
| 11:57 | Q: "Could 7 ever be the answer for a number smaller than 5, if it comes after 5?" | "no idea, not sure if I understand you" | (no grade) | Ill-posed: a number smaller than 5 can never pick 7 anyway. |
| 11:59 | Plates image; same question reworded | "you gave me the picture and then made no effort of making any analogy or anything and then asked the same question again" | (no grade) | Claude explains the image or does not show it. |
| 12:00 | Q: "What does the stack keep after processing 5?" | "I am not sure what was on stack before 5, if it was 7 then it keeps 7" | (no grade) | It never set up the stack. Claude traces from an empty stack. |
| 12:02 | Trace given; Q: "What does the stack store after processing 5?" | "after 5 we have [3, 5] on the stack, because we popped 7" | (no grade) | Fine. |
| 12:03 | Q: "Why does the stack keep 3 and 5, but not 7?" | "it keeps 3 because 3 < 5 ... popped 7 because 7 > 5" | (no grade) | Fine. |
| 12:04 | Q: "What does the stack keep, in general, for future use?" | (Fri) "no idea I am not sure I understand the question" | (no grade) | Vague. |

On Fri Claude continued, posed the front as a check, failed "this value?" and
"the closest earlier value that was smaller?", and split the card into 3 at
kuhy's request. Faults: F11 (3 complaints). Card not taught by the local model.

## 3. Fault classes

**F1. Probing that turned into a guessing game, check right after the word.**
Count: 1 session, 4 probes (two-principles-charity, 113112). The model asked
"what kind of organization" four times. kuhy tried "non profit?", an
attitude, "startup?", "charity?". The model posed the check 5 seconds after
"charity?" and passed "charity". Related: leading either/or questions in
112145 (2), 120517 (1). After the chain in 120517 kuhy wrote "not sure how
your line of questions should point me at an answer".

**F2. Answer revealed in `message`, then checked in the same or next turn.**
Count: 7 turns in 6 sessions. Free: 104549 10:53 (Graham's exact line, then
the front in `questions`), 223834 22:40 (whole answer, check in the same
turn). Local: 112145 11:30 (back quoted, check same turn), 113635 12:01-12:03
(back restated three times, check next turn), 120517 12:07 (check next
turn), 113601 11:53 and 11:54 (back given twice, the second verbatim). In 5 of
the 7 the answer that followed passed. 123924 also says "First in, first
out" before the check, but kuhy had said it first, so it is not counted.

**F3. Choices that give the answer away; "(picked option)" leading to a pass.**
Count: 1 (223635). The option "The service with well-off users" is the
card's back. kuhy tapped it. The model did leave that tap ungraded and asked a
why, as the engine note told it. But it first said "Correct ... because
revenue ultimately comes from what users can spend", so the why was a
restatement, and it passed. Claude failed the same card cold on Friday. No
local turn in the window used choices.

**F4. Empty check / empty grade objects on turns with no check.**
Count (free only): 4 empty `check: {question:"", concept:"", choices:[]}`
(104549 10:53; 223635 22:36; 223834 22:38 and 22:40) and 4 empty
`check_result: {passed:false, feedback:""}` (104549 10:53; 223635 22:36 and
22:38; 223834 22:38). One more is a placeholder: `{passed:false, feedback:"Waiting for
learner's answer to the check question."}` (223834 22:40). Local turns sent
null in both fields.

**F5. Check posed in `message` (or `questions`) while `check` is null.**
Count: 3. Local: 113635 12:03 ("Now, here's the check: ..."), 113601 11:53
("Now, here is a check: ..."). Free: 104549 10:53 put the card's front in
`questions` with an empty `check`. In both local cases the engine saw no open
check, and the model then posed and graded in one turn (F8).

**F6. The model says the card is done.**
Count: free 3 turns with `card_done: true` (104549, 223635, 223834; 104549
also writes "This card is done." and had no graded check at all). Local 7
turns with "The card is done" / "The card is now complete" in `message`
(112145, 113112, 113635, 113601, 123924 x3). `card_done` was forced false on
local turns, but kuhy took the text at its word and pressed "Mark card done"
on all 5 cards.

**F7. No valid structured output.**
Count: 4 failed requests (`requests_done.jsonl`): 104549 at 10:55 (message;
his answer was lost and he typed it again), 223523 at 22:35 (session start;
the session died), 223635 at 22:37 (message; his typed answer was lost and he
tapped instead), 224053 at 22:41 (next; three-ways-good-helps never taught).
The errors say `/check`, `/check_result` or `/diagram` must be an object or
null, or that `diagram` is missing.

**F8. Grade with no open check.** Count: 2 local (113635 12:04 pass,
113601 11:54 fail), both after F5. Plus the free placeholder grade (223834
22:40), which the engine took as an attempt only because of F12.

**F9. Check re-posed in the turn that passes it.** Count: 4 local turns.
123924 re-posed "What does FIFO stand for?" with each pass, so kuhy answered
it three times and got three passes and three "complete" messages. 113635
posed and passed the check in one turn.

**F10. Pass on an echo of the model's own words.** Count: 3 passes. 223834
("A new technology or a competitor" after the message listed "a new
technology, a competitor"), 112145 (reworded the quote shown with the check),
113601 ("the head index advances past removed elements" after "a head index
that moves forward past each removed element"). 223635 is similar but is
counted under F3.

**F11. Vague probes and unexplained images.** Count: 7 confused answers to
local probes. kuhy said he did not understand the question or could not
follow 5 times (120517 x1, 113601 x1, 115645 x3, counting the Fri answer to
the last Thu question) and answered "no idea" twice in a row (113635). In 115645 he wrote that the model showed a picture and "made no
effort of making any analogy". 113635 showed an unrelated "Maya 1.svg".
Free: 223834 asked what "underlying conditions" means before the term was
introduced ("did you ever used that word?").

**F12. An empty check opened a phantom check.** Count: 3 free sessions. After
each F4 empty `check`, the next engine note said "check_open: yes - attempt 1
of 2". In 223635 the empty grade then used up attempt 1, so the why was "the
last" attempt. In 104549 and 223834 his `questions` answers were treated as
check answers.

## 4. Claude's Friday re-checks

| Card | Session (Fri) | Free / local verdict | Claude's verdict |
|---|---|---|---|
| benevolent-project-company | 20261204-101125 | Free: done with no check (Thu). Local: fail (Wed). | Pass, cold check: "because it would be easier for them to get money which they need anyway for maintenance". `checked` event 10:11. |
| users-have-money | 20261204-101154 | Free: pass + done | Fail twice ("their potential how many customers they had"; "it had potential to turn their customers into money"); check closed. After re-teaching, a later typed "their potential customers were wealthy" was accepted. Reviewed **Again** (r=1); `checked` 10:13. |
| mean-eventually-fails | 20261204-101318 | Free: pass + done | Pass, cold check: "Competition or new technology". `checked` 10:13. |
| three-ways-good-helps | 20261204-101339 | Free: session died (F7), never taught | Taught from scratch; `taught` 10:33. |
| nearest-smaller-stack-candidates | 20261203-115645 (resumed Fri 11:03) | Local: probes only, no check | Fail twice on the front; split into 3 cards. |

The 5 local cards (section 5) have no Claude re-check yet.

## 5. Cards taught through weak-model turns

Taught through **local** turns (marked done by kuhy after a local "card is
done"; `taught` in `log.jsonl`, no `unchecked` event). These are to be marked
`unchecked` (`src: local`):

| Card | Subject | Session | Taught (log) |
|---|---|---|---|
| business-model-later | product-and-design-taste | 20261130-112145-4793 | Wed 11:31 |
| two-principles-charity | product-and-design-taste | 20261202-113112-9f1c | Wed 11:36 |
| upwind-of-revenue | product-and-design-taste | 20261202-113635-00bf | Wed 12:04 |
| fifo-stands-for | leetcode-easy-algorithms-in-typescript | 20261130-123924-694e | Thu 11:35 |
| queue-head-index-no-moving | leetcode-easy-algorithms-in-typescript | 20261203-113601-d1f3 | Thu 11:56 |

Local turns, card not taught by them (no action needed):
benevolent-project-company (20261202-120517; check failed; later free-taught
and Claude-checked Fri) and nearest-smaller-stack-candidates (20261203-115645;
no check; split by Claude Fri).

These old rows have no `backend` field, so `weak_model.local_cards()` does
not find them. `python -m tutor backfill-local` (`tutor/local_backfill.py`)
finds them from the outage window instead (a turn in the window, in a session
whose card got no `src: free` mark). Its dry run lists exactly these 5 cards,
and `--write` marks them `unchecked` (`src: local`).

Taught through **free** turns (each already has `unchecked`, `src: free`):

| Card | Subject | Session | Status |
|---|---|---|---|
| benevolent-project-company | product-and-design-taste | 20261203-104549-a95d | `checked` Fri 10:11 (pass) |
| users-have-money | product-and-design-taste | 20261203-223635-9417 | `checked` Fri 10:13 (failed, rated Again) |
| mean-eventually-fails | product-and-design-taste | 20261203-223834-8974 | `checked` Fri 10:13 (pass) |

## 6. What the code now does

Changes shipped with this review:

- `tutor/weak_model.py` `ADDENDUM` goes at the end of the system prompt of a
  free session (`local_session.tutor_session`) and of the local model
  (`FallbackSession.__init__`). Its six rules: (1) `check` null unless posing
  one, never in `message`; (2) `check_result` null unless grading the previous
  turn's check; (3) never state the back before he answers; (4) after two
  missed probes, teach with a toy example; (5) a pass needs a typed answer in
  his own words with all parts, never a tap, a word just said, or an echo; (6)
  never say the card is done.
- `weak_model.normalise` (called in `cardflow._apply` for free and local
  turns, before `Conversation.apply_checks` sees the turn): an empty `check`
  becomes null; a `check_result` with no open check becomes null (kept as
  `check_result_dropped`); an empty failed grade becomes null. Repairs are
  logged as `weak_repairs`.
- `picked.refuse` (all backends): a tapped pass is taken back and a why is
  posed.
- `weak_model.may_end`: a free `card_done` needs a passed check
  (`card_done_weak` when refused). Local turns never set `card_done`.
- Tutor rows carry `backend` (`claude` / `free` / `local`). "Mark card done"
  on a card with local turns marks it `unchecked`, `src: local`
  (`check_flagged.manual`).
- `tutor/free_schema.py` (new, untracked): a free turn with no valid
  structured output is re-asked once with a corrective prompt; the failure is
  logged as an `error` row; it is not filed as a tutor fault.

| Fault | Covered by | Status |
|---|---|---|
| F1 guessing game | ADDENDUM rule 4; local/free cards end `unchecked` | Prompt only. No code detects it. |
| F2 answer revealed then checked | ADDENDUM rules 3 and 5; `unchecked` marking | Prompt only. Not detected in code. |
| F3 giveaway choices, "(picked option)" | `picked.refuse` (tap never passes); rule 5 | The tap is covered. Choices that contain the back, and a why answered by restating the option, are not. |
| F4 empty check / empty grade | `normalise` (empty check, empty grade); rules 1-2 | Covered in code. |
| F5 check in `message` | Rule 1; `normalise` drops the later grade with no open check | Partly. The pass no longer counts, but the question in `message` still shows and his answer is left ungraded. |
| F6 "card is done" | `may_end` (free needs a passed check); local `card_done` forced false; manual done after local turns -> `unchecked src: local`; rule 6 | The flag is covered. The words "The card is done" in `message` are not stripped, so kuhy may still be told so. 104549 would now be refused; 223635 and 223834 would not (they had passes). |
| F7 schema failure | `free_schema.ask` (re-ask once); `model_fault` skips it | Covered in code. |
| F8 grade with no open check | `normalise` | Covered in code. |
| F9 check re-posed with its pass | `normalise` | Covered in code: a check posed in the same turn as a pass, on the same concept or none named, becomes null (`check_dropped`). The mismatch in `Conversation.apply_checks` (its docstring says a check posed with a pass is refused; the code refuses only after a failed last attempt) is left as is for Claude turns. |
| F10 echo pass | Rule 5; `unchecked` marking | Prompt only. |
| F11 vague probes, unexplained images | None | **Uncovered.** |
| F12 phantom check | `normalise` (the empty check is nulled before the engine opens it) | Covered in code. |

What remains uncovered in code: F1, F2, F10 (the prompt asks; nothing
checks), F11 (not even in the prompt, except the ADDENDUM's grading
example, which shows `check: null`), giveaway choices in F3, and the "card is
done" text in F6. The safety net for all of them is the same: every card a
weak model ends is `unchecked`, and Claude checks it cold in the next Claude
session. For the rows written before this release, `backfill-local --write`
marks the 5 local cards of section 5.
