import csv
import gzip
import hashlib
import io
import json
import re
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATA = HERE / "data"
RUN_SHA = "6ee76a86fcffc55a3ff92a9061d2543e799a094f97d0a6001471c8ed5d1b6b79"
REPLACEMENTS = {(system, case) for system in ("astra_default", "astra_fast") for case in ("D11", "B01")}
WARMUPS = ("violet", "ice skating", "an invitation to dinner", "bonjour")
RATE_KEYS = ("uncached", "output", "cached", "write_30m", "write_12h")


def require(valid, message):
    if not valid:
        raise ValueError(message)


def digest(content):
    return hashlib.sha256(content).hexdigest()


def read_bytes(path):
    content = path.read_bytes()
    return gzip.decompress(content) if path.suffix == ".gz" else content


def checked(path, expected):
    content = read_bytes(path)
    require(digest(content) == expected, f"Unexpected evidence in {path.name}")
    return content.decode("utf-8")


class Catalog:
    def __init__(self, entries):
        self.base = {}
        for entry in entries:
            if entry["group"] == "Component":
                continue
            for item in [entry, *entry["skinToneVariants"]]:
                glyph = item["value"]
                self.base[glyph] = entry["value"]
        self.forms = {g.replace("\ufe0f", "") for g in self.base}
        require(len(self.forms) == len(self.base) == 3963, "Incomplete emoji inventory")

    def sanitize(self, items):
        require(isinstance(items, list) and len(items) <= 6, "Expected up to six suggestions")
        require(all(isinstance(g, str) and 0 < len(g) <= 64 for g in items), "Invalid suggestion")
        return [g if g.replace("\ufe0f", "") in self.forms else "[unsupported]" for g in items]


@dataclass(frozen=True)
class Study:
    run: dict
    cases: list
    sources: dict
    catalog: Catalog
    calls: dict
    billing: dict


def panel(files, catalog):
    sources = {r["key"]: r for r in csv.DictReader(io.StringIO(files["sources.csv"]))}
    cases = list(csv.DictReader(io.StringIO(files["cases.csv"])))
    require(len(cases) == len({c["id"] for c in cases}) == 232 and len({c["cluster"] for c in cases}) == 125,
            "Unexpected panel size")
    require(Counter(c["rule"] for c in cases) == {"open": 194, "only": 18, "empty": 20}, "Rule coverage")
    require({c["source"] for c in cases} == sources.keys(), "Source coverage")
    for case in cases:
        require(case["url"] == sources[case["source"]]["url"] and case["url"].startswith("https://"),
                "Broken provenance")
        for field in ("ideal", "usable", "avoid", "target"):
            case[field] = json.loads(case[field])
        labels = case["ideal"] + case["usable"] + case["avoid"]
        require(len(set(labels)) == len(labels) and set(labels) <= catalog.base.keys(), "Conflicting labels")
        require(bool(case["ideal"]) == (case["rule"] != "empty"), "Missing reference")
        if case["rule"] == "only":
            require(len(case["ideal"]) == 1 and not case["usable"], "Ambiguous exact request")
        if case["rule"] == "empty":
            require(not case["usable"], "Abstention accepts an emoji")
    return cases, sources


def nonnegative(n):
    return type(n) is int and n >= 0


def charge(tokens, rates, keys=RATE_KEYS):
    require(isinstance(tokens, dict) and isinstance(rates, dict) and tokens.keys() == rates.keys() == set(keys),
            "Unexpected token categories")
    require(all(map(nonnegative, tokens.values())) and all(map(nonnegative, rates.values())), "Invalid usage or rate")
    return sum(tokens[k] * rate for k, rate in rates.items())


def reservation(config, run):
    rates = config["rates_nusd"]
    require(isinstance(rates, dict) and rates.keys() == set(RATE_KEYS) and all(map(nonnegative, rates.values()))
            and rates["uncached"] and rates["output"], "Invalid token prices")
    return 2048 * max(v for k, v in rates.items() if k != "output") + run["max_output_tokens"] * rates["output"]


def check_budget(spent, reserve, limit):
    require(nonnegative(limit) and 11 * (spent + reserve) <= 10 * limit, "Budget stop before the next request")


def verify_service(config, model, tier, previous):
    require(tier == config["tier"], "Unexpected service tier")
    require(re.fullmatch(re.escape(config["model"]) + r"(?:-\d{4}-\d{2}-\d{2})?", model), "Unexpected model")
    require(previous in (None, model), "Model changed")
    return model


def unique_keys(pairs):
    result = dict(pairs)
    require(len(result) == len(pairs), "Duplicate JSON key")
    return result


def read_run(study, path):
    content = read_bytes(path)
    lines = content.splitlines()
    require(lines, "Empty journal")
    header = json.loads(lines[0], object_pairs_hook=unique_keys)
    rows = [json.loads(line, object_pairs_hook=unique_keys) for line in lines[1:]]
    require(isinstance(header, dict) and header.get("panel_sha256") == study.run["inputs"]["cases.csv"],
            "Journal does not match the frozen panel")
    key = header["system"]
    require(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}", key), "Invalid system ID")
    name = header.get("name", key)
    require(isinstance(name, str) and 0 < len(name) <= 128 and name.isprintable()
            and name.lstrip()[:1] not in ("", "=", "+", "-", "@"), "Invalid setting name")
    metadata = dict(system=key, name=name)
    cloud = header.get("openai")
    anthropic = header.get("anthropic")
    require(cloud is None or anthropic is None, "Conflicting providers")
    if anthropic is not None:
        require(anthropic["model"] == key and anthropic["speed"] == "standard", "Unexpected Anthropic setting")
        metadata["anthropic"] = {k: anthropic[k] for k in ("model", "effort", "speed", "thinking", "version",
                                                          "rates_nusd", "started_utc")}
    if cloud is not None:
        metadata["openai"] = {k: cloud[k] for k in ("model", "effort", "tier", "rates_nusd", "max_nusd", "started_utc")}
        reserve = reservation(cloud, study.run)
    measured = {}
    warmups = []
    revision = None
    spent = 0
    for row in rows:
        require(isinstance(row, dict) and row.get("status") != "unpriced", "Unpriced or incomplete run")
        case, status, elapsed, cost = (row[k] for k in ("id", "status", "elapsed_ns", "cost_nusd"))
        require(status in ("ok", "invalid", "refused", "timeout", "error"), "Unknown response status")
        require(nonnegative(elapsed) and nonnegative(cost), "Expected integer nanoseconds and nano-dollars")
        items = study.catalog.sanitize(row["items"])
        require(status == "ok" or not items, "Failure with suggestions")
        if cloud is not None:
            revision = verify_service(cloud, row["model"], row["tier"], revision)
            require(cost == charge(row["tokens"], cloud["rates_nusd"]) <= reserve, "Journal charge mismatch")
            check_budget(spent, reserve, cloud["max_nusd"])
        if anthropic is not None:
            require(row["model"] == key and row["tier"] == row["speed"] == "standard",
                    "Unexpected Anthropic response")
            require(status != "ok" or row["stop_reason"] == "end_turn", "Incomplete Anthropic response")
            require(cost == charge(row["tokens"], anthropic["rates_nusd"], ("input", "output")) > 0,
                    "Journal charge mismatch")
        spent += cost
        if case == "warmup":
            require(not measured and status == "ok", "Unexpected warm-up")
            warmups.append(cost)
            continue
        require(case not in measured, "Duplicate search ID")
        measured[case] = dict(system=key, id=case, status=status, items=items, elapsed_ns=elapsed,
                              cost_nusd=cost, phase="new")
    require(measured.keys() == {c["id"] for c in study.cases}, "Expected every search exactly once")
    require(len(warmups) == len(WARMUPS) or (cloud is None and anthropic is None and not warmups),
            "Incomplete warm-ups")
    metadata.update(warmups=len(warmups), warmup_nusd=sum(warmups), total_nusd=spent, journal_sha256=digest(content))
    if cloud is not None:
        metadata["openai"]["revision"] = revision
    return metadata, measured


def billed_calls(text, receipt, profiles):
    require(digest(text.encode()) == receipt["journal_sha256"], "Journal digest mismatch")
    rows = [json.loads(line) for line in text.splitlines()]
    require(len(rows) == receipt["calls"] and receipt["stop"] == "finished"
            and not receipt["unknown_reserve_nusd"] and not receipt["disabled"], "Incomplete collection")
    total = 0
    for i, row in enumerate(rows):
        profile = profiles[row["system"]]
        require(row["index"] == i and row["tier"] == profile["tier"] and row["model"] == profile["model"],
                f"Unexpected profile at call {i}")
        price = charge(row["tokens"], profile["rates_nusd"])
        require(row["cost_nusd"] == price <= profile["reserve_nusd"], f"Charge mismatch at call {i}")
        total += price
    require(total == receipt["cost_nusd"] and sum(r["trial"] for r in rows) == receipt["measured"]
            and Counter(r["status"] for r in rows) == receipt["statuses"], "Receipt mismatch")
    return rows


def combine(cases, systems, primary, corrections):
    measured = {key: {} for key in systems}
    warmups = Counter()
    failures = set()
    for r in primary:
        key, case = r["system"], r["id"]
        if not r["trial"]:
            require(case == "warmup" and r["status"] == "ok", "Unexpected warm-up")
            warmups[key] += 1
            continue
        require(r["trial"] == 1 and case not in measured[key], f"Duplicate observation {key}/{case}")
        if r["status"] != "ok":
            require(r["status"] == "invalid" and r.get("reason") == "malformed" and not r["items"],
                    "Unexpected failure")
            failures.add((key, case))
        measured[key][case] = r
    require(warmups == {key: len(WARMUPS) for key in systems}, "Warm-up coverage")
    require(failures == REPLACEMENTS and len(corrections) == len(failures), "Unexpected correction set")
    for r in corrections:
        key, case = r["system"], r["id"]
        require((key, case) in failures and r["trial"] == 1 and r["status"] == "ok", "Invalid replacement")
        measured[key][case] = r
        failures.remove((key, case))
    ids = {c["id"] for c in cases}
    require(all(rows.keys() == ids for rows in measured.values()), "Unpaired prompt matrix")
    return measured


def load():
    run = json.loads(checked(DATA / "run.json", RUN_SHA))
    files = {k: checked(DATA / k, sha) for k, sha in run["inputs"].items()}
    catalog = Catalog(json.loads(checked(DATA / "emojis.json.gz", run["catalog_sha256"])))
    cases, sources = panel(files, catalog)
    local = json.loads(files["local.json.gz"])
    require(local["freeze_sha256"] == run["freeze_sha256"] and local["native"]["revision"] == run["revision"],
            "Native plan drift")
    require(all(local["host"][k] == v for k, v in run["host"].items()), "Different client host")
    cloud = billed_calls(files["openai.jsonl.gz"], run["original_receipt"], run["profiles"])
    fixed = billed_calls(files["replacements.jsonl"], run["replacement_receipt"], run["profiles"])
    systems = [*local["native"]["systems"], *run["profiles"]]
    require(set(systems) == run["names"].keys() and len(systems) == 12, "Unexpected settings")
    calls = combine(cases, systems, local["attempts"] + cloud, fixed)
    billing = dict(prior_nusd=run["prior_nusd"], original_nusd=run["original_receipt"]["cost_nusd"],
                   replacement_nusd=run["replacement_receipt"]["cost_nusd"])
    billing["combined_nusd"] = sum(billing.values())
    billing["warmups_nusd"] = sum(r["cost_nusd"] for r in cloud if not r["trial"])
    billing["discarded_nusd"] = sum(r["cost_nusd"] for r in cloud if r["status"] != "ok")
    billing["measured_nusd"] = sum(r.get("cost_nusd", 0) for group in calls.values() for r in group.values())
    require(billing["prior_nusd"] + billing["warmups_nusd"] + billing["discarded_nusd"] +
            billing["measured_nusd"] == billing["combined_nusd"], "Charges do not reconcile")
    return Study(run, cases, sources, catalog, calls, billing)
