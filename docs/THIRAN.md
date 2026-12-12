# Thiran skills

Thiran (திறன், "ability") is Thinai's skill format for very small models.

Most people run Thinai with 200M to 1B parameter models. Instruction-style
skills (a `SKILL.md` page of prose rules) do not work for them: a 300M model
has a 1–2K token window per request and copies patterns instead of following
rules. A Thiran skill is a small program built around that:

| Idea | What it means |
|---|---|
| **Records, not prose** | The model only writes short lines like `ITEM \| jute bags \| 50 \| 40`. |
| **Grammar from the schema** | The skill's records compile to a GBNF grammar (`ThiranSkill.grammar`), so every token must fit a declared line. No chatter, no invented fields. |
| **Shown, not told** | Each tier has 1–2 worked examples, sent as earlier user/assistant turns. |
| **Tiers by model size** | `tiny` (model file ≤ 1.2 GB) and `full`. The app picks. |
| **The app does the hard part** | Arithmetic, dates, phone numbers, GST, PDF layout and Tamil wording are Dart code around the model. |
| **Editable result** | Every result is shown as fields the user can fix before acting on it. |

Code: `lib/thiran/`. Pages: `lib/ui/pages/thiran/`.

## Format

A skill is plain data (`ThiranSkill`) and serialises to JSON:

```json
{
  "thiran": 1,
  "id": "invoice",
  "max_lines": 24,
  "records": [
    {"tag": "TO", "fields": [{"name": "buyer", "type": "text"}]},
    {"tag": "ITEM", "fields": [
      {"name": "name", "type": "text"},
      {"name": "qty", "type": "number"},
      {"name": "price", "type": "number"}
    ]},
    {"tag": "GST", "fields": [{"name": "percent", "type": "number"}]}
  ],
  "tiers": {
    "tiny": {
      "system": "Copy the order into lines.",
      "template": "Order: {input}",
      "examples": [{"input": "3 kg rice at 60 ...", "output": "TO | Kumar Stores\nITEM | rice | 3 | 60\n"}],
      "max_tokens": 220,
      "chunk_chars": 700
    },
    "full": { "...": "..." }
  }
}
```

Field types: `text` (no `|` or newline), `number`, `choice` (one of `values`).

## Runtime

1. Pick the tier from the loaded model's size.
2. Split long input into chunks of `chunk_chars`, at line breaks.
3. Per chunk: system line, examples as turns, the input in `template`,
   temperature 0, the skill's grammar, `max_tokens`.
4. Parse lines; retry once if a reply parses to nothing.
5. Skill code turns lines into a result (invoice, transactions, reminders,
   contact, letter) and the page offers actions (PDF, CSV, calendar,
   contacts, share).

Requests ask for a 4096 context; fllama splits it across its slots, so one
request sees about 1024 tokens. Tiny-tier frames plus examples stay under
about 200 tokens (a test enforces it).

## Built-in skills

| Skill | Model reads | App does | Output |
|---|---|---|---|
| Invoice maker | buyer, items, qty, rate | totals, CGST/SGST, amount in words, layout | PDF |
| Spend tracker | merchant, category (one SMS per request) | amount, debit/credit, sums | chart, CSV |
| Chat to reminders | task, "when" as written | resolves "tomorrow 5pm", "Friday", "15th" | calendar events, .ics |
| Contact saver | name, company, title, city | phones, emails, website by pattern | contacts app, vCard |
| Tamil letter | kind, to, from, reason, days | Tamil letter frame, recipient and reason wording | PDF, text |

Calendar and contacts open the phone's own editor pre-filled
(`ACTION_INSERT`), so Thinai needs no calendar or contacts permission. PDFs are
a picture of the Flutter-drawn page, because the PDF library cannot shape
Tamil script.

## Skill check

Skills → the check icon runs `lib/thiran/thiran_eval_cases.dart` (10 cases per
skill) twice on the loaded model:

- **Plain chat**: the model is asked in words, no grammar. Scored generously:
  a fact counts if it appears anywhere in the reply.
- **With skill**: scored strictly on the result's own fields.

The copy button puts the table on the clipboard as Markdown.

## Adding a skill

1. Write `lib/thiran/skills/<id>_skill.dart`: the `ThiranSkill` and the code
   that turns its lines into a result.
2. Add a `ThiranEntry` to `thiran_catalog.dart`, an outcome to
   `thiran_service.dart`, a view to `thiran_results.dart`.
3. Add 10 cases to `thiran_eval_cases.dart` and run the skill check on a
   270M–500M model. Keep it only if it clearly beats plain chat.
