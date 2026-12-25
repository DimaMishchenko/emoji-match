import csv
import gzip
import io
import json
import sys
import tempfile
import unittest
from argparse import Namespace
from contextlib import redirect_stdout
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch

import benchmark
import run
from evidence import DATA, checked, load, read_bytes, read_run


def config(study, budget="1"):
    args = Namespace(model="test-model", tier="default", effort="low", max_usd=Decimal(budget),
                     rates=list(map(Decimal, ("2", "10", ".10", "2.50", "5"))))
    return run.plan(args, study)


def response(items):
    output = dict(type="output_text", text=json.dumps(dict(emojis=items)))
    return dict(model="test-model-2026-12-22", service_tier="default", status="completed",
                usage=dict(input_tokens=150, output_tokens=30, input_tokens_details=dict(cached_tokens=20)),
                output=[dict(type="reasoning"),
                        dict(type="message", role="assistant", status="completed", content=[output])])


class RunTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.study = load()

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.file = Path(temp.name) / "new.jsonl"

    def test_anthropic_replay_preserves_scores_charges_and_failed_responses(self):
        paths = sorted((DATA / "anthropic").glob("*.jsonl.gz"))
        result = benchmark.compare(self.study, paths)
        self.assertEqual(set(result["added"]), {
            "claude-haiku-5-5", "claude-sonnet-5-6", "claude-opus-5-6", "claude-fable-5-2",
        })
        self.assertEqual(sum(m["total_nusd"] for m in result["added"].values()), 1_839_445_300)
        self.assertEqual(sum(r["failures"] for r in result["scores"] if r["system"] in result["added"]), 3)
        self.assertEqual(benchmark.csv_bytes(result["scores"]),
                         (DATA.parent / "results" / "with-anthropic.csv").read_bytes())

    def test_anthropic_rejects_mismatched_response_billing_and_provider(self):
        lines = read_bytes(DATA / "anthropic" / "claude-sonnet-5-6.jsonl.gz").splitlines()
        for index, change in [(1, dict(model="other")), (1, dict(tier="priority")), (1, dict(speed="fast")),
                              (1, dict(cost_nusd=0)), (1, dict(stop_reason="max_tokens")), (0, dict(openai={}))]:
            with self.subTest(change=change):
                copy = lines.copy()
                copy[index] = json.dumps({**json.loads(copy[index]), **change}).encode()
                self.file.write_bytes(b"\n".join(copy))
                with self.assertRaises(ValueError):
                    read_run(self.study, self.file)

    def test_anthropic_picker_estimates_use_all_billed_searches(self):
        with gzip.open(DATA / "anthropic-picker.csv.gz", "rt", encoding="utf-8") as file:
            rows = list(csv.DictReader(file))
        expected = {"claude-haiku-5-5": (5, 1), "claude-sonnet-5-6": (129, 2)}
        self.assertEqual({r["system"] for r in rows}, expected.keys())
        for model, (cents, rejected) in expected.items():
            path = DATA / "anthropic" / (model + ".jsonl.gz")
            prices = read_run(self.study, path)[0]["anthropic"]["rates_nusd"]
            calls = [r for r in rows if r["system"] == model]
            self.assertEqual([r["id"] for r in calls], [i for i, _ in benchmark.schedule(self.study) if i != "warmup"])
            self.assertEqual(sum(r["result"] != "ok" for r in calls), rejected)
            for r in calls:
                self.assertEqual(int(r["cost_nusd"]), int(r["input_tokens"]) * prices["input"]
                                 + int(r["output_tokens"]) * prices["output"])
            self.assertEqual(round(sum(int(r["cost_nusd"]) for r in calls) / len(calls) / 10000), cents)

    def test_dry_run_never_connects(self):
        argv = ["run.py", "--model", "test-model", "--tier", "default", "--effort", "low",
                "--rates", "2", "10", ".10", "2.50", "5", "--max-usd", "1", "--out", str(self.file)]
        out = io.StringIO()
        with patch.object(sys, "argv", argv), redirect_stdout(out), patch("run.http.client.HTTPSConnection") as client:
            run.main()
            client.assert_not_called()
        data = json.loads(out.getvalue())
        self.assertEqual(data, dict(plan=config(self.study), calls=236, executed=False))
        self.assertFalse(self.file.exists())

    def test_only_prompts_go_to_the_provider(self):
        header, *work = benchmark.prompts(self.study)
        self.assertEqual(set(header), {"instructions", "locale", "schema", "panel_sha256", "max_output_tokens"})
        records = checked(DATA / "openai.jsonl.gz", self.study.run["inputs"]["openai.jsonl.gz"])
        original = [row["id"] for row in map(json.loads, records.splitlines()) if row["system"] == "sol_default"]
        self.assertEqual([r["id"] for r in work], original)
        for r in work:
            self.assertEqual(set(r), {"id", "query"})
            request = run.request_body(self.study.run, config(self.study)["openai"], r["query"])
            self.assertEqual(json.loads(request["input"]), {"locale": "en", "query": r["query"]})
            self.assertEqual(request["instructions"], header["instructions"])
            self.assertEqual(request["text"]["format"]["schema"], header["schema"])
            self.assertFalse(request["store"])
            self.assertEqual(set(request), {"input", "instructions", "model", "service_tier", "store",
                                            "text", "max_output_tokens", "reasoning"})

    def test_new_model_and_external_journal(self):
        calls = []

        def send(body):
            calls.append(body)
            return response(["🫍"] if len(calls) <= 4 else [])

        bill = run.collect(self.study, config(self.study), self.file, send, wait=lambda _: None)
        self.assertEqual(len(calls), 236)
        self.assertEqual(bill, 236 * 562000)
        external = self.file.with_name("external.jsonl")
        rows = [dict(system="local", panel_sha256=self.study.run["inputs"]["cases.csv"])]
        for c in reversed(self.study.cases):
            r = self.study.calls["e5"][c["id"]]
            rows.append(dict(id=c["id"], status="ok", items=r["items"], cost_nusd=0, elapsed_ns=r["elapsed_ns"]))
        external.write_text("".join(json.dumps(r) + "\n" for r in rows), encoding="utf-8")
        result = benchmark.compare(self.study, [self.file, external])
        key = "test-model-default-low"
        self.assertEqual(len(result["decisions"]), 14)
        self.assertEqual(len(result["pairs"]), 91)
        self.assertEqual(len(result["decisions"][key]), 232)
        scores = {r["system"]: r for r in result["scores"]}
        self.assertEqual(scores[key]["full"], 20)
        self.assertEqual(scores[key]["total_nusd"], 232 * 562000)
        self.assertEqual(result["added"][key]["warmup_nusd"], 4 * 562000)
        self.assertEqual(scores["e5"]["score"], scores["local"]["score"])
        self.assertEqual(scores["e5"]["rank"], scores["local"]["rank"])
        self.assertEqual(len(self.study.calls), 12)
        with self.assertRaises(FileExistsError):
            run.collect(self.study, config(self.study), self.file, send, wait=lambda _: None)
        self.assertEqual(len(calls), 236)
        target = self.file.with_suffix(".json")
        with redirect_stdout(io.StringIO()):
            benchmark.publish(result, target)
            with self.assertRaises(FileExistsError):
                benchmark.publish(result, target)
        self.assertEqual(json.loads(target.read_text(encoding="utf-8")), result)

    def test_cannot_import_a_partial_mislabeled_or_duplicate_run(self):
        run.collect(self.study, config(self.study), self.file, lambda _: response([]), wait=lambda _: None)
        header, *rows = map(json.loads, self.file.read_text(encoding="utf-8").splitlines())
        bad = [(dict(header, panel_sha256="changed"), rows), (header, rows[:-1]), (header, rows[1:]),
               (header, rows[:-1] + [rows[-2]])]
        for edit in (dict(cost_nusd=0), dict(elapsed_ns=-1), dict(model="unexpected"), dict(tier="fast"),
                     dict(status="error", items=["🚒"]), dict(status="unpriced"), dict(id="unknown")):
            bad.append((header, rows[:-1] + [dict(rows[-1], **edit)]))
        for info, entries in bad:
            self.file.write_text("\n".join(map(json.dumps, [info, *entries])), encoding="utf-8")
            with self.assertRaises(ValueError):
                read_run(self.study, self.file)

    def test_budget_and_unpriced_stop_before_another_call(self):
        for limit, reply, error in (("0.0141", response([]), "Budget stop"),
                                    ("1", dict(response([]), usage={}), "Unverified")):
            calls = []
            dest = self.file.with_name(limit + ".jsonl")

            def send(body):
                calls.append(body)
                return reply

            with self.assertRaisesRegex(ValueError, error):
                run.collect(self.study, config(self.study, limit), dest, send, wait=lambda _: None)
            self.assertEqual(len(calls), 1)
            with self.assertRaises(ValueError):
                read_run(self.study, dest)

    def test_usage_and_invalid_output(self):
        details = dict(cached_tokens=10, cache_write_tokens=40,
                       cache_write_tokens_details=dict(ttl_30m_tokens=16, ttl_12h_tokens=24))
        self.assertEqual(run.tokens_used(dict(input_tokens=100, output_tokens=25, input_tokens_details=details)),
                         dict(uncached=50, cached=10, output=25, write_30m=16, write_12h=24))
        catalog = self.study.catalog
        self.assertEqual(run.answer(response(["🫍", "🪊", "❤️"]), catalog), ("ok", ["🫍", "🪊", "❤️"]))
        self.assertEqual(run.answer(response(["free text"]), catalog), ("ok", ["[unsupported]"]))
        self.assertEqual(run.answer(response(["😃"] * 7), catalog), ("invalid", []))
        reply = response([])
        reply["output"][1]["content"] = [dict(type="refusal")]
        self.assertEqual(run.answer(reply, catalog), ("refused", []))
        reply["output"][1]["content"] = [dict(type="output_text", text='{"emojis":[],"emojis":[]}')]
        self.assertEqual(run.answer(reply, catalog), ("invalid", []))


if __name__ == "__main__":
    unittest.main()
