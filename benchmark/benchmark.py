import argparse
import csv
import io
import json
import random
import sys
from dataclasses import replace
from pathlib import Path

from evidence import REPLACEMENTS, WARMUPS, load, read_run, require
from scoring import DRAWS, POSITION, SEED, analyze


def schedule(study):
    for query in WARMUPS:
        yield "warmup", query
    rng = random.Random(study.run["seed"])
    for case in rng.sample(study.cases, len(study.cases)):
        yield case["id"], case["query"]


def prompts(study):
    run = study.run
    yield dict(panel_sha256=run["inputs"]["cases.csv"], instructions=run["prompt"],
               locale=run["ui_locale"], schema=run["schema"], max_output_tokens=run["max_output_tokens"])
    for key, query in schedule(study):
        yield dict(id=key, query=query)


def csv_bytes(rows):
    stream = io.StringIO(newline="")
    writer = csv.DictWriter(stream, fieldnames=rows[0].keys(), lineterminator="\n")
    writer.writeheader()
    for row in rows:
        writer.writerow({k: f"{v:.12f}".rstrip("0").rstrip(".") if isinstance(v, float) else v
                         for k, v in row.items()})
    return stream.getvalue().encode()


def compare(study, paths):
    names = study.run["names"].copy()
    calls = study.calls.copy()
    additions = {}
    for path in paths:
        metadata, rows = read_run(study, path)
        key = metadata["system"]
        require(key not in calls and metadata["name"] not in names.values(), "Duplicate setting")
        names[key] = metadata["name"]
        calls[key] = rows
        additions[key] = metadata
    combined = replace(study, run=dict(study.run, names=names), calls=calls)
    result = analyze(combined)
    for row in result["scores"]:
        rows = calls[row["system"]].values()
        row["failures"] = sum(r["status"] != "ok" for r in rows)
    decisions = {}
    for key, group in result["grouped"].items():
        decisions[key] = {
            r.id: dict(status=calls[key][r.id]["status"], items=r.items, grades=r.grades, points=10 * r.units,
                       elapsed_ns=r.elapsed_ns, cost_nusd=r.cost_nusd, phase=r.phase)
            for r in group
        }
    run = study.run
    replacements = [dict(system=k, id=case) for k, case in sorted(REPLACEMENTS)]
    return dict(benchmark="Emoji Match 0.2.3", panel_sha256=run["inputs"]["cases.csv"],
                catalog_sha256=run["catalog_sha256"], points_by_slot=[p * 10 for p in POSITION],
                bootstrap=dict(draws=DRAWS, seed=SEED, groups=len({c["cluster"] for c in study.cases})),
                historical=dict(profiles=run["profiles"], started_utc=run["started_utc"], host=run["host"],
                                revision=run["revision"], replacements=replacements, billing=study.billing),
                added=additions, scores=result["scores"], pairs=result["pairs"], budgets=result["steps"],
                breakdowns=result["splits"], multiple=result["multiple"], multiple_pairs=result["multiple_pairs"],
                cases=study.cases, sources=study.sources, decisions=decisions)


def publish(results, path):
    if path:
        data = json.dumps(results, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n"
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("x", encoding="utf-8") as file:
            file.write(data)
    sys.stdout.write(csv_bytes(results["scores"]).decode())


def main():
    parser = argparse.ArgumentParser(description="Score Emoji Match responses offline. Print scores as CSV.")
    parser.add_argument("runs", type=Path, nargs="*", help="Additional model journals, one per setting")
    parser.add_argument("--out", type=Path, help="Write all results and decisions to a new JSON file")
    parser.add_argument("--queries", action="store_true", help="Export the label-free JSONL workload instead")
    args = parser.parse_args()
    if args.queries and (args.runs or args.out):
        parser.error("--queries writes the workload to stdout and takes no runs or output path")
    try:
        study = load()
        if args.queries:
            for request in prompts(study):
                print(json.dumps(request, ensure_ascii=False))
        else:
            publish(compare(study, args.runs), args.out)
    except (ValueError, KeyError, TypeError, OSError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
