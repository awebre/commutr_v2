# Ask Daily Commutr benchmark

A separate agent wrote 99 English questions with expected answers. The first 77 use two fictional vehicles. The final blind audit uses another two vehicles and a different reference date. The fixtures include a missing pump price, invoices with card fees, and a later parts order for a previously completed repair. Some questions require the app to ask for clarification or acknowledge missing information. The original fixture’s reference date is November 28, 2026.

The runner creates in-memory vehicle records and sends each question through the app’s Apple Foundation Models interpreter and record lookup. Only the question, selected vehicle name, reference date and availability of a previous visit go into the model prompt. The lookup receives the model’s plan and the selected vehicle’s records. The runner records model errors as failures. The benchmark exercises the live model path. It does not measure Siri transcription, model-unavailable fallback behavior or the time a phone takes to respond.

## Results

Recorded on macOS 27.2.1 with Xcode 27.2. Each cell counts questions that passed every specified assertion.

| Split | Build 27 | First blind score on this split | After all corrections |
| --- | ---: | ---: | ---: |
| Development | 20/36 | — | 36/36 |
| Holdout | 10/18 | 11/18 | 18/18 |
| Validation | 11/23 | 11/23 | 23/23 |
| Audit | 13/22 | 17/22 | 22/22 |
| All questions | **54/99** | Different revisions | **99/99** |

The pre-correction audit missed a month-to-date end date, a wiper replacement price, a vehicle name mistaken for a business, a live fuel-level question, and an ambiguous payment follow-up. Per-question answers and sources are in [results](results/). The app’s unit tests and suggested-question UI test also passed on iOS Simulator (41 passed).

## Reproduce

Use an Apple silicon Mac with Apple Intelligence available, Xcode selected, and an English (US) locale. From this directory:

```sh
python3 replay.py build /tmp/commutr-questions
python3 replay.py run /tmp/commutr-questions development /tmp/commutr-development.jsonl
python3 replay.py run /tmp/commutr-questions holdout /tmp/commutr-holdout.jsonl
python3 replay.py run /tmp/commutr-questions validation /tmp/commutr-validation.jsonl
python3 replay.py run /tmp/commutr-questions audit /tmp/commutr-audit.jsonl
python3 replay.py run /tmp/commutr-questions rolling /tmp/commutr-rolling.jsonl
python3 replay.py run /tmp/commutr-questions garage /tmp/commutr-garage.jsonl
```

To compare against build 27, use `python3 replay.py build /tmp/commutr-baseline --baseline`. This reads commit `bc54866` and injects the same fixed clock. The fixture, expected results, sampling mode and scoring rules are identical for both executables. Greedy sampling reduces variation, but the system model can change with macOS updates.

To independently rescore a saved run without Apple Intelligence, run `python3 replay.py score audit results/third-blind-audit.jsonl`.

## Scoring

Each question earns one point only if its response passes every specified check. Depending on the question, these cover the response type, required or forbidden facts, source record, expense category and inclusive dates. Numeric checks accept thousands separators and trailing decimal zeros. Unknown prices and out-of-scope questions have different expected outcomes. An incomplete run has no score.

The additional garage cases check the identities of the vehicles used, including named vehicles and combined totals. The rolling cases exercise relative date windows.

The grader checks observable facts and navigation targets. It cannot certify every statement in the prose or distinguish coincidentally equal values in the same response. The examples use US units. Separate simulator tests exercise metric conversion.

## How the sets were used

| Split | Questions | Use |
| --- | ---: | --- |
| Development | 36 | Visible during initial implementation |
| Holdout | 18 | Blind for the first revision, then used for regression testing |
| Validation | 23 | Blind for the second revision, then used for regression testing |
| Audit | 22 | Blind for the third revision, with different vehicles, amounts and reference date. Replayed after corrections |

The first blind result was 10/18 for build 27 and 11/18 after tuning. The second was 11/23 for both versions tested at that point. Each exposed failures that the previously seen questions missed. The final blind audit scored 13/22 for build 27 and 17/22 for the frozen candidate. After that measurement, its misses were used to fix current-fuel requests, pronouns, vehicle names interpreted as businesses, and month-to-date boundaries. Scores for that last implementation are regression scores on known questions. Its accuracy on a further independent set is unknown.
