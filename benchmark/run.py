import argparse
import datetime
import http.client
import json
import os
import re
import sys
import time
from decimal import Decimal, InvalidOperation
from pathlib import Path

from benchmark import compare, publish, schedule
from evidence import RATE_KEYS, charge, check_budget, load, nonnegative, require, reservation, unique_keys, verify_service

NANO = 1_000_000_000


def decimal(value):
    try:
        return Decimal(value)
    except InvalidOperation:
        raise argparse.ArgumentTypeError("Expected a decimal amount") from None


def scaled(value, factor):
    require(value.is_finite() and 0 <= value <= 10_000 and value * factor == int(value * factor),
            "Use nonnegative prices with whole nano-dollar precision")
    return int(value * factor)


def plan(args, study):
    require(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]{0,95}", args.model), "Invalid model ID")
    rates = {k: scaled(v, 1000) for k, v in zip(RATE_KEYS, args.rates, strict=True)}
    key = "-".join(filter(None, (args.model, args.tier, args.effort)))
    config = dict(model=args.model, tier=args.tier, effort=args.effort, rates_nusd=rates,
                  max_nusd=scaled(args.max_usd, NANO))
    check_budget(0, reservation(config, study.run), config["max_nusd"])
    return dict(system=key, name=key, panel_sha256=study.run["inputs"]["cases.csv"], openai=config)


def request_body(run, config, query):
    body = dict(model=config["model"], service_tier=config["tier"], store=False, instructions=run["prompt"],
                max_output_tokens=run["max_output_tokens"],
                input=json.dumps({"locale": run["ui_locale"], "query": query}, ensure_ascii=False, separators=(",", ":")),
                text={"format": {"type": "json_schema", "name": "emoji_generation",
                                 "strict": True, "schema": run["schema"]}})
    if config["effort"]:
        body["reasoning"] = {"effort": config["effort"]}
    return body


def tokens_used(usage):
    details = usage.get("input_tokens_details") or {}
    cached = details.get("cached_tokens", 0)
    written = details.get("cache_write_tokens", 0)
    writes = details.get("cache_write_tokens_details") or {}
    short = writes.get("ttl_30m_tokens", 0)
    long = writes.get("ttl_12h_tokens", written - short)
    require(all(map(nonnegative, (usage["input_tokens"], cached, written, short, long)))
            and short + long == written, "Inconsistent input usage")
    return dict(uncached=usage["input_tokens"] - cached - written, cached=cached,
                write_30m=short, write_12h=long, output=usage["output_tokens"])


def answer(reply, catalog):
    try:
        require(reply["status"] == "completed" and not reply.get("error"), "Incomplete response")
        message, = [p for p in reply["output"] if p["type"] != "reasoning"]
        require(message["type"] == "message" and message["role"] == "assistant"
                and message["status"] == "completed", "Unexpected message")
        part, = message["content"]
        if part["type"] == "refusal":
            return "refused", []
        require(part["type"] == "output_text", "Unexpected output")
        value = json.loads(part["text"], object_pairs_hook=unique_keys)
        require(isinstance(value, dict) and value.keys() == {"emojis"}, "Unexpected response schema")
        return "ok", catalog.sanitize(value["emojis"])
    except (ValueError, KeyError, TypeError, RecursionError):
        return "invalid", []


def post(connection, key, body):
    headers = {"Content-Type": "application/json", "Authorization": "Bearer " + key}
    data = json.dumps(body, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    connection.request("POST", "/v1/responses", data, headers)
    response = connection.getresponse()
    require(response.status == 200, f"HTTP {response.status}")
    raw = response.read(1_048_577)
    require(len(raw) <= 1_048_576, "Response too large")
    return json.loads(raw, object_pairs_hook=unique_keys)


def collect(study, header, path, send, wait=time.sleep):
    config = header["openai"]
    rates = config["rates_nusd"]
    reserve = reservation(config, study.run)
    spent = 0
    ready = 0
    revision = None
    with path.open("x", encoding="utf-8", buffering=1) as journal:
        config["started_utc"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        print(json.dumps(header), file=journal)
        for case, query in schedule(study):
            check_budget(spent, reserve, config["max_nusd"])
            body = request_body(study.run, config, query)
            wait(max(0, ready - time.monotonic_ns()) / NANO)
            ready = time.monotonic_ns() + study.run["gap_ns"]
            start = time.perf_counter_ns()
            try:
                reply = send(body)
                status, items = answer(reply, study.catalog)
                elapsed = time.perf_counter_ns() - start
                tier = "fast" if reply["service_tier"] == "priority" else reply["service_tier"]
                revision = verify_service(config, reply["model"], tier, revision)
                tokens = tokens_used(reply["usage"])
                price = charge(tokens, rates)
            except (OSError, http.client.HTTPException, TypeError, KeyError, AttributeError, ValueError, RecursionError):
                print(json.dumps(dict(id=case, status="unpriced", reserve_nusd=reserve)), file=journal)
                raise ValueError(f"Stopped on {case}. Unverified reply or usage. Check billing before retrying.") from None
            spent += price
            row = dict(id=case, status=status, items=items, elapsed_ns=elapsed, cost_nusd=price,
                       model=revision, tier=tier, tokens=tokens)
            print(json.dumps(row, ensure_ascii=False), file=journal)
            require(price <= reserve, "Usage exceeded the request reserve")
            require(case != "warmup" or status == "ok", "Warm-up failed")
    return spent


def main():
    parser = argparse.ArgumentParser(description="Plan one new OpenAI setting. Network calls require --execute.")
    parser.add_argument("--model", required=True)
    parser.add_argument("--tier", choices=("default", "fast", "ultrafast"), default="default")
    parser.add_argument("--effort", choices=("none", "minimal", "low", "medium", "high", "xhigh"))
    parser.add_argument("--rates", type=decimal, nargs=5, required=True,
                        metavar=("INPUT", "OUTPUT", "CACHED", "WRITE_30M", "WRITE_12H"), help="USD per million tokens")
    parser.add_argument("--max-usd", required=True, type=decimal)
    parser.add_argument("--out", type=Path, help="New journal file ending in .jsonl")
    parser.add_argument("--execute", action="store_true", help="Make paid requests with OPENAI_API_KEY")
    args = parser.parse_args()
    try:
        study = load()
        header = plan(args, study)
        if not args.execute:
            print(json.dumps(dict(plan=header, calls=len(list(schedule(study))), executed=False), indent=2))
            return
        require(args.out and args.out.suffix == ".jsonl", "Supply --out with a new .jsonl file")
        key = os.environ.get("OPENAI_API_KEY", "").strip()
        require(key.startswith("sk-") and all(33 <= ord(c) <= 126 for c in key), "Set OPENAI_API_KEY")
        args.out.parent.mkdir(parents=True, exist_ok=True)
        client = http.client.HTTPSConnection("api.openai.com", timeout=study.run["timeout_seconds"])
        try:
            spent = collect(study, header, args.out, lambda body: post(client, key, body))
        finally:
            client.close()
        print(f"Recorded {args.out} including warm-ups. Estimated USD {spent / NANO:.9f}", file=sys.stderr)
        publish(compare(study, [args.out]), None)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
