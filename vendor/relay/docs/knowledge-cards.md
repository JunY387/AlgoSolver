# Knowledge cards

A knowledge card is one Markdown file that states one checked fact about the user. Relay reads a folder of
cards, shows a preview, and keeps a snapshot. It never edits the files.

The same folder can hold [prepared answers](#prepared-answers): finished texts for common questions, shown as
written the moment the question comes up.

The cards belong in the user's own notes, never in this repository. Tests use invented people.

## Format

```markdown
---
id: order-api-rate-limiter
group: Projects
topic: Order API
my_role: built
status: active
private: false
checked: 2026-12-01
sources: ["[[Order API notes]]", "repo: order-api/limiter.py"]
keywords: [rate limit, Redis, token bucket]
covers: [decision, metric]
---
# Why I chose a token bucket
- Fact: I replaced a fixed window with a Redis token bucket.
- Why: The fixed window let bursts through at the boundary.
- Number: p95 rose from 40 ms to 43 ms in a load test on my laptop.
- Not mine: A teammate set up the API gateway.
- Do not say: That it ran in production.
```

| Field | Values |
|---|---|
| `id` | Unique and stable. A file without it is not a card and is skipped |
| `group` | Can be switched off as a whole in Relay |
| `topic` | A project, job or subject. One story never mixes topics |
| `my_role` | `built`, `contributed` or `others`. Leave out for facts that are not about work |
| `status` | `active` is used. `draft`, `conflict`, `off`, `archived` and `deprecated` are not |
| `private` | `true` keeps the card out of the shared library. It is sent only with a question put to me ("you", "your") that contains one of its keywords as a phrase, and with a follow-up asked right after it. Similar words do not count, so `performance review` is not matched by "code review" |
| `checked` | Date of the last check against the source. Required for `active` |
| `sources` | Note links or other references. Required for `active` |
| `keywords` | Extra words for local matching. English words match spoken questions. A private card needs at least one phrase of two or more words, such as `knee injury` |
| `covers` | `why`, `role`, `how`, `decision`, `hardest`, `failure`, `metric`, `team`, `redo`, `status`, `doubt`. Quick facts: `stack`, `storage`, `data`, `model`, `ai`, `time`, `users`, `speed`, `cost`, `demo`, `learned`, `scale`, `code`, and `result`, `limits`, `next`. While no answer covers one of the last three, the one with `metric` or `redo` stands in |

Write the title and body in English, up to 1,500 characters. Put the text under the heading, one statement per
bullet. Sub-bullets and wrapped lines stay with their bullet. `Do not say` and `Not mine` must each be a
bullet with the content after the colon or in sub-bullets. Similar labels such as `Do not claim`, `Never` and
`Not my work` work the same way. Do not put facts in those bullets. `%% comments %%` are ignored.

## Prepared answers

A file with an `asks` list is a prepared answer. Its body is what the user says, in plain paragraphs.

```markdown
---
id: say-token-bucket
group: Prepared answers
topic: Order API
kind: technical
status: active
checked: 2026-12-01
sources: ["card: order-api-rate-limiter"]
asks:
  - "Why did you use a token bucket?"
  - "How does your rate limiter work?"
---
# Why did you choose a token bucket?
The first version used a fixed window, and it let bursts through at the boundary.

I replaced it with a token bucket in Redis. In a load test on my laptop, p95 rose from 40 to 43 milliseconds.
```

| Field | Values |
|---|---|
| Heading | The question itself. It also counts as one of the ways to ask |
| `asks` | Other ways the question may be asked, in English. Put each one in quotes on its own line. Required, and never empty. A question must make sense without the one before it, so "Why?" is not allowed. From 12 words on this is not checked. Write the name of a project with its capital every time: a name that also stands in lower case is taken for an ordinary word |
| `kind` | `conversation`, `behavioral` (default), `technical`, `coding`, `design` or `ai` |
| `replaces` | Optional. The `id` of a general answer that this one stands in for, or a list of them |
| `follow_ups` | Optional. Short questions this answer also settles when its topic is the one being discussed, such as `["How did you test it?"]` |
| `covers` | Optional. The aspects of the topic this answer explains, with the same values as in a card. "What was the hardest part?" about this topic then finds an answer that covers `hardest`, and "How long did that take?" one that covers `time`. "That sounds too good to be true" finds one that covers `doubt`, as long as it is about the number just mentioned. Let one answer per topic cover each aspect |

The other fields work as they do for a card, except that `my_role` and `keywords` have no effect.
The body can have up to 2,400 characters.

- **The question matches:** the text appears at once, without a request. Capital letters, punctuation and openings
  such as "Okay, so" or "Great, thanks" do not matter. The same question in other words also counts, as long as it is
  clearly this one: with another number, an extra condition, the opposite, or a different kind of question such as when
  instead of why, the model answers. More lines in `asks` with different words make a match more likely.
- **How well you know a tool:** one line such as "How good is your SQL?" is enough. "Have you used SQL?", "Tell me about your
  SQL experience" and the other short ways to ask it count as the same question. "What is SQL?" does not.
- **The question is only similar:** the model decides. With the whole library switched on, it can pick the prepared text, which then
  appears word for word. Otherwise it writes the answer and has the prepared text as reference.
- **An answer saved in Relay has the same question:** the one saved in Relay wins.
- **Two active files in one group have the same question:** both are blocked, with the name of the other file.
- **Two groups have the same question,** for example one group per company: neither is used while both groups are on.
  Switch one group off and the other answer works.
- **One answer replaces another:** a company can have its own version of a general answer, such as the introduction.
  With `replaces`, it also takes over the other questions of the general answer while its group is on. Switch the
  group off and the general answer is back. If two groups replace the same answer, the general one is used.
- **One file, one question:** a second `# ` heading or a placeholder such as `[Company]` blocks the file.
- **Not allowed:** `private: true`, and `Do not say` or `Not mine` lines, because the body is read out as it stands.
  Put restrictions in a card.
- **Follow-up questions:** one that matches `follow_ups` or `covers` of an answer on the topic just discussed appears at
  once. Everything else is answered from the cards, so keep the details there.
- **Two questions in one breath:** when both have a prepared answer, both appear, one after the other.

## What Relay blocks

An `active` card is still not used, and the reason is shown, if a field is missing or unknown, the ID is
repeated, the body is mostly Chinese, a placeholder such as `TODO` is left in, a restriction cannot be read,
a field spans several lines, or the text contains an email address, phone number, ID number or API key. This
check catches common formats only, so read each card before making it active.

A card stays in use but is flagged if its source note is missing or was edited after `checked`.

## How cards reach an answer

- **Claude with the full library on:** every enabled card that is not private is sent with each request. The
  text goes first in its own cached block, and it is sent once when listening starts. A private card is added
  only to the request it matches. Claude names the cards it used on a last line, which Relay removes before
  display. The other models are not asked, so their answers list the cards that were sent.
- **Private cards:** their text is never shown by itself. The model answers first.
- **OpenAI and the on-device model:** only the closest cards are sent, including a matching private card.
- **Work by others:** a card with `my_role: others` is never used as my own story.
- **No card has the fact:** the answer uses the closest real fact and stays general, without inventing a detail. It is
  marked 资料里没有 and the question is added to the list of gaps.
- **Numbers:** in a behavioural answer, a sentence with a number that is in none of the material is left out. A number that is
  not in the cited cards shows 数字请核对. Numbers in `Do not say` and `Not mine` lines support nothing.

The snapshot and the gap list are stored in `knowledge.json` beside `library.json`, unencrypted and readable
only by the user's account.
