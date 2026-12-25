# Emoji Match 0.2.3

A frozen comparison of 12 provider settings at [`b85caf3`](data/run.json). Each returned up to
six results for [232 searches](data/cases.csv). The [scores](results/scores.csv) measure those
responses before picker filtering. They describe the recorded versions and hardware.

## Replay offline

From the repository root, use Python 3.10+ and the standard library.

```sh
cd benchmark
python3 -B benchmark.py
python3 -B -m unittest discover
```

[Scoring](scoring.py) uses the bundled [Unicode catalog](data/emojis.json.gz) and
[license](data/Unicode-LICENSE.txt). The answer key was frozen before inference. Position
discounts were chosen later. The intervals reflect case selection only. Four replies discarded
by the original Unicode validator have [replacement records](data/replacements.jsonl).

## Anthropic comparison · December 25, 2026

The [extended results](results/with-anthropic.csv) keep the four Claude releases shown in
the [main model menu](../apps/MojiMoji/AppSources/Search/CloudModelGroups.swift) for the test
key, with no saved selection. Releases under Older models are excluded. Replay the
[standard-speed journals](data/anthropic) alongside the nine OpenAI settings and three
local search methods from the `benchmark` directory.

```sh
python3 -B benchmark.py data/anthropic/*.jsonl.gz
```

| Model | Score / 100 | USD per 1,000 | Median response |
| --- | ---: | ---: | ---: |
| Claude Haiku 5.5 | 61.81 | $0.052 | 1.13 s |
| Claude Sonnet 5.6 | 87.46 | $1.29 | 0.91 s |
| Claude Opus 5.6 | 84.87 | $2.22 | 1.20 s |
| Claude Fable 5.2 | 82.72 | $4.23 | 2.49 s |

Use Haiku for low cost and Sonnet for accuracy. Sonnet led Haiku by 25.65 points
(paired 95% interval 19.12–32.46). Its smaller lead over Opus was inconclusive
(−0.49–5.88), and Sonnet cost less. Prices use recorded tokens at
[Anthropic's standard rates](https://platform.claude.com/docs/en/about-claude/pricing).
Divide the CSV's `cost_per_10000` by ten for the comparison above.

The Messages API used version `2026-10-21`, the same prompt, locale, order and output budget
as the frozen panel, low effort where supported, and disabled thinking for Haiku 5.5.
The client enforced the six-item bound after generation. Each model ran serially with
at least one second between starts. Models ran concurrently, so timing includes network
and service load. Scores and unit costs exclude four warm-ups per model. Three invalid
responses count as misses and remain in the bill. The four retained Claude runs cost an
estimated $1.8394 for 944 calls including warm-ups.

The picker asks for up to twelve results. A [separate Swift run](data/anthropic-picker.csv.gz)
replayed each of the 232 searches for Haiku and Sonnet. Those token counts drive the onboarding
estimates. The file records the original parser outcome, including two extra presentation
selectors on Sonnet glyphs and an unsupported subdivision flag from Haiku.

## Compare another setting

```sh
mkdir -p tmp
python3 -B benchmark.py --queries > tmp/prompts.jsonl
python3 -B run.py --help
```

The first prompt record gives the panel hash, instructions and schema. Keep IDs for bookkeeping.
See [read_run](evidence.py) for journal validation and [this example](test_run.py) for collection.
Use fresh paths for journals and generated results.

```sh
python3 -B benchmark.py tmp/runs/*.jsonl --out tmp/comparison.json > tmp/comparison.csv
```

`run.py` previews an OpenAI run by default. Only `--execute` with `OPENAI_API_KEY` makes paid
requests. Supply [current rates](https://developers.openai.com/api/docs/pricing) and a spending
limit with `--max-usd`. The estimate depends on those rates. Check billing before retrying an
interrupted run.
