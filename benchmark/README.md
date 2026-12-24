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
