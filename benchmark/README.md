# Emoji Match benchmark

Score 232 emoji searches against a frozen answer key. The [score table](results/scores.csv) and [full results](results/results.json) cover 12 settings. Both are ready to use on the website.

The folder is self-contained, including the original [Unicode catalog](data/emojis.json.gz) and [license](data/Unicode-LICENSE.txt). Use Python 3.10+ with its standard library. From the repository root, enter `benchmark/` and run the remaining commands there.

## Get results

```sh
cd benchmark
python3 -B benchmark.py
python3 -B -m unittest discover
```

Scoring is offline. With no journals the scorer replays nine OpenAI settings and three local providers from [the recorded study](data/run.json). Pass any number of additional journals to compare new settings with all 12 recorded ones. No existing model is queried.

```sh
mkdir -p tmp
python3 -B benchmark.py tmp/runs/*.jsonl --out tmp/comparison.json > tmp/comparison.csv
```

Standard output is one CSV row per setting. The optional JSON contains the same `scores`, paired differences, budget thresholds, group breakdowns, cases, sources and `decisions[system][id]` with the returned items, grades, points, status, duration and cost. Join by system and case ID. The JSON file and run journals require fresh paths.

## Run one new OpenAI setting

This example previews a plan. Substitute a supported model and its current [short-context rates](https://developers.openai.com/api/docs/pricing) for the chosen tier. Supply dollars per million tokens in the order input, output, cached input, 30-minute write and 12-hour write. Omit `--effort` for models without a reasoning control.

```sh
python3 -B run.py --model example-model --tier default --effort low \
  --rates 2 10 0.10 2.50 5 --max-usd 1 --out tmp/runs/example.jsonl
```

To make paid requests, set `OPENAI_API_KEY` in the environment and add `--execute`. Only that setting runs. The runner sends the shared instructions and a locale and query to the [Responses API](https://developers.openai.com/api/docs/guides/structured-outputs). It saves a sanitized journal and prints the comparison as CSV. Use the scorer above any time to regenerate JSON.

The runner sends four warm-ups and 232 measured calls in a seeded order, one at a time, at least one second between starts. It makes no automatic retries. Before each request it checks estimated spend plus a reserve for 2,048 input tokens at the highest supplied input rate and 256 output tokens, with a 10% margin. The limit depends on accurate rates and [recorded token usage](https://developers.openai.com/api/docs/guides/prompt-caching). Unknown usage, a service mismatch or a failed warm-up stops the run. Check billing before starting again. Incomplete journals cannot be scored.

## Use another model

```sh
mkdir -p tmp/runs
python3 -B benchmark.py --queries > tmp/prompts.jsonl
```

The first line gives the panel hash, instructions, locale, response schema and output limit. The rest contain only IDs and queries. Use the ID for bookkeeping and send only the instructions, locale, query and output constraints to the model. Save each run in a separate UTF-8 JSON Lines file under `tmp/runs/` with this structure.

```jsonl
{"system":"my-model","name":"My model","panel_sha256":"<copy from the first line of prompts.jsonl>"}
{"id":"R01","status":"ok","items":["🇦🇺"],"elapsed_ns":32000000,"cost_nusd":0}
```

Use a unique system ID and name. Include each measured ID once. Keep all four initial `warmup` entries or omit them all for imported runs. Report integer nanoseconds from dispatch to parsed response and integer nano-dollars (1 USD = 1,000,000,000). Zero cost means no API charge. Record failures as `invalid`, `refused`, `timeout` or `error` with an empty list. A successful empty answer uses `ok`.

## How scoring works

Each search has equal weight. On 194 open searches the first ideal or usable suggestion earns 100, 90, 80, 70, 60 or 50 points by position. The 18 exact requests require the specified emoji alone. The 20 no-answer searches require a successful empty list. A failure, duplicate, invalid sequence or forbidden suggestion anywhere earns zero. Tone variants share a base unless a particular tone is required. The pinned catalog defines valid sequences independently of Python’s Unicode version.

Only mean points determine rank. Ties share a rank and list cheaper settings first. Cost per 10,000 calls and nearest-rank median and p95 use measured calls, including misses. Warm-ups affect spend only. The 95% intervals use 10,000 paired bootstrap draws of 125 related groups, seed 241206. They quantify sensitivity to the search mix. Repeated model sampling and network variation remain unmeasured.

[Cases](data/cases.csv) link to [86 sources](data/sources.csv). There are 56 public cues including four rewordings, 48 challenges based on conventions and 128 further authored challenges. Accepted answers and exclusions were frozen before inference. The position discounts were chosen later. The panel emphasizes hard cases and its answer lists may omit plausible choices.

The original study ran on 22 December 2026. Its Unicode validator discarded four Astra replies. [Four replacements](data/replacements.jsonl) supply their own answers, times and charges. The other 2,780 decisions are unchanged. Historical spending includes the separate 120-query study, warm-ups and discarded calls. Added settings keep their own receipts and can be collected at different times on different hardware. The test suite checks the original ten CSV hashes and exercises collection without network access.
