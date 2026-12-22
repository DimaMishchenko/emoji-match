import random
from dataclasses import dataclass
from itertools import combinations

from evidence import REPLACEMENTS, require

DRAWS = 10_000
SEED = 241206
POSITION = (10, 9, 8, 7, 6, 5)


@dataclass(frozen=True)
class Observation:
    id: str
    group: str
    items: list
    grades: list
    units: int
    elapsed_ns: int
    cost_nusd: int
    phase: str

    def __post_init__(self):
        require(self.elapsed_ns >= 0 and self.cost_nusd >= 0, "Negative time or price")
        require(len(self.items) == len(self.grades), "Missing item grades")


def grade(case, reply, catalog):
    items = reply["items"]
    require(isinstance(items, list) and len(items) <= len(POSITION) and all(isinstance(i, str) for i in items),
            "Invalid suggestions")
    if reply["status"] != "ok":
        require(not items, "Failure with suggestions")
        return [], 0
    rule = case["rule"]
    if not items:
        return [], 10 if rule == "empty" else 0
    exact_tone = rule == "only" and case["ideal"][0] != catalog.base[case["ideal"][0]]
    marks = []
    seen = set()
    for item in items:
        if item not in catalog.base:
            marks.append("invalid")
            continue
        key = item if exact_tone else catalog.base[item]
        if key in seen:
            marks.append("duplicate")
        elif key in case["ideal"]:
            marks.append("ideal")
        elif key in case["usable"]:
            marks.append("usable")
        elif key in case["avoid"] or rule != "open":
            marks.append("forbidden")
        else:
            marks.append("unlisted")
        seen.add(key)
    if any(label in {"duplicate", "invalid", "forbidden"} for label in marks):
        return marks, 0
    return marks, next((points for points, mark in zip(POSITION, marks) if mark in ("ideal", "usable")), 0)


def assess(case, reply, catalog):
    marks, units = grade(case, reply, catalog)
    phase = "correction" if (reply["system"], case["id"]) in REPLACEMENTS else reply.get("phase", "original")
    return Observation(case["id"], case["cluster"], reply["items"], marks, units,
                       reply["elapsed_ns"], reply.get("cost_nusd", 0), phase)


def score(credits):
    eligible = {0, *POSITION}
    require(bool(credits) and all(type(u) is int and u in eligible for u in credits), "Invalid answer credits")
    return 10 * sum(credits) / len(credits)


def observed(rows):
    n = len(rows)
    require(n > 0, "No observations")
    times = sorted(r.elapsed_ns for r in rows)
    cost = sum(r.cost_nusd for r in rows)
    cents = (cost + n * 1000 - 1) // (n * 1000)
    return dict(total_nusd=cost, cost_per_10000=cost / (100_000 * n), minimum_budget_cents=cents,
                median_ms=times[(n - 1) // 2] / 1e6, p95_ms=times[(95 * n - 1) // 100] / 1e6)


def summarize(rows):
    credits = [r.units for r in rows]
    return dict(score=score(credits), n=len(rows), full=credits.count(10),
                partial=sum(0 < unit < 10 for unit in credits), missed=credits.count(0),
                useful=sum(unit > 0 for unit in credits), credit_tenths=sum(credits), **observed(rows))


def price_order(rows):
    return sorted(rows, key=lambda r: (r["total_nusd"], -r["credit_tenths"], r["name"]))


def rank(systems, grouped):
    require(systems.keys() == grouped.keys() and len({len(rows) for rows in grouped.values()}) == 1,
            "Unequal denominators or mismatched settings")
    rows = [dict(system=k, name=systems[k], **summarize(grouped[k])) for k in systems]
    for row in rows:
        row["rank"] = 1 + sum(r["credit_tenths"] > row["credit_tenths"] for r in rows)
    ordered = sorted(price_order(rows), key=lambda r: r["rank"])
    for row in ordered:
        best = next(r for r in ordered if r["total_nusd"] <= row["total_nusd"])
        row["best_at_price"] = row["rank"] == best["rank"] and row["total_nusd"] == best["total_nusd"]
        row["alternative"] = "" if row["best_at_price"] else best["system"]
    return ordered


def budget_steps(rows):
    previous = None
    for r in price_order(rows):
        if not r["best_at_price"] or (previous and previous["total_nusd"] == r["total_nusd"]):
            continue
        yield dict(system=r["system"], name=r["name"], cost_per_10000=r["cost_per_10000"],
                   minimum_budget_cents=r["minimum_budget_cents"], score=r["score"], rank=r["rank"],
                   previous=previous["system"] if previous else "",
                   additional_usd_per_10000=r["cost_per_10000"] - previous["cost_per_10000"] if previous else "",
                   score_gain=r["score"] - previous["score"] if previous else "")
        previous = r


def cluster_samples(grouped, draws=DRAWS, seed=SEED):
    first = next(iter(grouped.values()))
    expected = [(r.id, r.group) for r in first]
    groups = sorted({r.group for r in first})
    indices = [[i for i, row in enumerate(first) if row.group == group] for group in groups]
    sizes = [len(ids) for ids in indices]
    sums = {}
    for key, rows in grouped.items():
        require([(r.id, r.group) for r in rows] == expected, "Cluster alignment")
        sums[key] = [sum(rows[i].units for i in ids) for ids in indices]
    rng = random.Random(seed)
    dist = {k: [] for k in grouped}
    for _ in range(draws):
        sample = rng.choices(range(len(groups)), k=len(groups))
        n = sum(map(sizes.__getitem__, sample))
        for key, totals in sums.items():
            dist[key].append(10 * sum(map(totals.__getitem__, sample)) / n)
    return dist


def interval(sample):
    ordered = sorted(sample)
    return dict(lower_95=ordered[(25 * len(ordered) - 1) // 1000],
                upper_95=ordered[(975 * len(ordered) - 1) // 1000])


def intervals(scores, grouped):
    draws = cluster_samples(grouped)
    for row in scores:
        row.update(interval(draws[row["system"]]))
    pairs = []
    for a, b in combinations(scores, 2):
        x, y = a["system"], b["system"]
        delta = [i - j for i, j in zip(draws[x], draws[y], strict=True)]
        calls = [(r.units, s.units) for r, s in zip(grouped[x], grouped[y], strict=True)]
        pairs.append(dict(first=x, second=y, gap=a["score"] - b["score"], **interval(delta),
                          first_ahead=sum(i > j for i, j in calls), second_ahead=sum(i < j for i, j in calls),
                          equal=sum(i == j for i, j in calls)))
    return pairs


def split_results(cases, systems, grouped):
    for field in ("panel", "origin", "rule"):
        for label in dict.fromkeys(c[field] for c in cases):
            selected = {c["id"] for c in cases if c[field] == label}
            for key, rows in grouped.items():
                sample = [r for r in rows if r.id in selected]
                yield dict(dimension=field, selection=label, system=key, name=systems[key],
                           groups=len({r.group for r in sample}), **summarize(sample))


def analyze(study):
    cases = study.cases
    systems = study.run["names"]
    grouped = {k: [assess(c, calls[c["id"]], study.catalog) for c in cases] for k, calls in study.calls.items()}
    scores = rank(systems, grouped)
    pairs = intervals(scores, grouped)
    multiple = {c["id"] for c in cases if len(c["ideal"] + c["usable"]) > 1}
    subset = {k: [r for r in rows if r.id in multiple] for k, rows in grouped.items()}
    require(len(multiple) == 90 and len({r.group for r in next(iter(subset.values()))}) == 63, "Subset changed")
    flexible = rank(systems, subset)
    return dict(grouped=grouped, scores=scores, pairs=pairs, steps=list(budget_steps(scores)),
                multiple=flexible, multiple_pairs=intervals(flexible, subset),
                splits=list(split_results(cases, systems, grouped)))
