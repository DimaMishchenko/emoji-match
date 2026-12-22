import json
import random
import unicodedata
import unittest
from collections import Counter
from dataclasses import replace
from pathlib import Path

import benchmark
from evidence import DATA, REPLACEMENTS, billed_calls, checked, combine, digest, load
from scoring import Observation, analyze, cluster_samples, grade, price_order, rank, score, summarize


def sample(key, slot=1, ns=100, fee=0, group="g"):
    return Observation(key, group, [], [], 11 - slot if slot else 0, ns, fee, "original")


class ScoringTests(unittest.TestCase):
    def test_only_accepted_position_counts(self):
        for slot, points in enumerate((0, 100, 90, 80, 70, 60, 50)):
            for ms, fee in ((0, 0), (1, 10**8), (10**12, 0), (10**12, 10**7)):
                self.assertEqual(summarize([sample("a", slot, ms, fee)])["score"], points)

    def test_equal_weight_and_full_denominator(self):
        self.assertEqual(score([10, 0, 5]), 50)
        self.assertEqual(score([0, 0]), 0)
        self.assertAlmostEqual(score([10] * 211 + [9] + [0] * 20), 91.33620689655)
        for credits in ([], [-1], [1], [4], [11], [True], [9.5]):
            with self.assertRaises(ValueError):
                score(credits)

    def test_whole_cent_limit_handles_rounding(self):
        for fee, cents in [(0, 0), (1, 1), (27000, 27), (27001, 28), (53122, 54), (253176, 254)]:
            row = summarize([sample("a", fee=fee)])
            self.assertEqual(row["minimum_budget_cents"], cents)
            self.assertAlmostEqual(row["cost_per_10000"], fee / 100000)

    def test_tied_rank_and_dominance_are_independent(self):
        systems = {k: k for k in "abcdef"}
        rows = {k: [sample("a", slot, 10, cost)] for k, slot, cost in
                [("a", 1, 30), ("b", 1, 50), ("c", 2, 20), ("d", 3, 10), ("e", 4, 10), ("f", 4, 40)]}
        order = rank(systems, rows)
        self.assertEqual([r["rank"] for r in order], [1, 1, 3, 4, 5, 5])
        self.assertEqual([r["system"] for r in order if r["best_at_price"]], ["a", "c", "d"])
        self.assertEqual([r["system"] for r in price_order(order)], list("decafb"))
        self.assertEqual([r["alternative"] for r in order], ["", "a", "", "", "d", "a"])
        with self.assertRaises(ValueError):
            rank(systems, {**rows, "a": []})

    def test_resampling_recalculates_denominators(self):
        rows = [sample("a"), sample("b", 0), sample("c", 3, group="h")]
        rng = random.Random(42)
        distributions = cluster_samples({"a": rows, "b": rows}, 100, 42)
        self.assertEqual(distributions["a"], distributions["b"])
        for value in distributions["a"]:
            draws = rng.choices(["g", "h"], k=2)
            reconstructed = [row for group in draws for row in rows if row.group == group]
            self.assertAlmostEqual(summarize(reconstructed)["score"], value)
        with self.assertRaises(ValueError):
            cluster_samples({"a": rows, "b": rows[::-1]}, 1, 42)


class EvidenceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.study = load()
        cls.systems = cls.study.run["names"]
        cls.data = analyze(cls.study)
        cls.raw = cls.data["grouped"]
        cls.credits = [
            dict(system=k, id=r.id, group=r.group, phase=r.phase, full=int(r.units == 10), useful=int(r.units > 0),
                 later_rank=11 - r.units if 0 < r.units < 10 else 0, credit=r.units / 10,
                 elapsed_ns=r.elapsed_ns, cost_nusd=r.cost_nusd)
            for k, rows in cls.raw.items() for r in rows
        ]

    def test_grade_examples(self):
        def points(items, rule="open", ideal="🌈", status="ok"):
            case = dict(rule=rule, ideal=[ideal] if rule != "empty" else [],
                        usable=["❤️"] if rule == "open" else [], avoid=["🚫"])
            return grade(case, dict(status=status, items=items), self.study.catalog)[1]

        self.assertEqual(points(["🌞", "❤️", "🌈"]), 9)
        self.assertEqual(points(["🌈", "🚫"]), 0)
        self.assertEqual(points(["🌈", "🌈"]), 0)
        self.assertEqual(points(["🌈", "bad"]), 0)
        self.assertEqual(points(["🌈", "❤"]), 0)
        self.assertEqual(points(["🌞", "🌈"], "only"), 0)
        self.assertEqual(points(["🌈"], "only"), 10)
        self.assertEqual(points(["👍🏿"], ideal="👍"), 10)
        self.assertEqual(points(["👍🏻", "👍🏿"], ideal="👍"), 0)
        self.assertEqual(points(["👍🏻"], "only", "👍🏿"), 0)
        self.assertEqual(points(["👍🏿"], "only", "👍🏿"), 10)
        self.assertEqual(points([]), 0)
        self.assertEqual(points([], "empty"), 10)
        self.assertEqual(points(["🌈"], "empty"), 0)
        self.assertEqual(points([], "empty", status="error"), 0)
        with self.assertRaises(ValueError):
            points(["🌈"] * 7)

    def test_catalog_support_does_not_depend_on_python_unicode_version(self):
        catalog = self.study.catalog
        self.assertEqual(len(catalog.base), 3963)
        for emoji in catalog.base:
            case = dict(rule="open", ideal=[catalog.base[emoji]], usable=[], avoid=[])
            other = "🌈" if emoji == "😀" else "😀"
            first = grade(case, dict(status="ok", items=catalog.sanitize([emoji])), catalog)
            second = grade(case, dict(status="ok", items=catalog.sanitize([other, emoji])), catalog)
            self.assertEqual((first[1], second[1]), (10, 9), emoji)

    def test_provenance_and_pair_integrity(self):
        cases = self.study.cases
        keys = ["".join(i for i in unicodedata.normalize("NFKC", c["query"].casefold()) if i.isalnum()) for c in cases]
        self.assertEqual(len(set(keys)), 232)
        self.assertNotIn("", keys)
        pairs = Counter((c["pair"], c["cluster"]) for c in cases if c["pair"])
        self.assertEqual((len(pairs), set(pairs.values())), (74, {2}))
        self.assertEqual(len({c["source"] for c in cases if c["panel"] == "Public cues"}), 30)
        for c in cases:
            self.assertFalse(any(g in c["query"] for g in self.study.catalog.base))
            self.assertEqual(c["url"], self.study.sources[c["source"]]["url"])

    def test_corrections_only_replace_discarded_calls(self):
        source = self.study.calls
        primary = [dict(system=k, id="warmup", trial=0, status="ok") for k in source for _ in range(4)]
        fixes = []
        for k, cases in source.items():
            for case, r in cases.items():
                if (k, case) in REPLACEMENTS:
                    fixes.append(r)
                    r = dict(r, status="invalid", reason="malformed", items=[])
                primary.append(r)
        self.assertEqual(combine(self.study.cases, source, primary, fixes), source)
        for original, replacements in ((primary, fixes[:-1]), (primary, fixes[:3] + fixes[:1]),
                                       (primary + [primary[-1]], fixes), (primary[:-1], fixes)):
            with self.assertRaises(ValueError):
                combine(self.study.cases, source, original, replacements)

    def test_scores_and_intervals_are_invariant_to_time_and_billing(self):
        artificial = {k: [replace(r, cost_nusd=10**11 - r.cost_nusd, elapsed_ns=10**15 - r.elapsed_ns) for r in rows]
                      for k, rows in self.raw.items()}

        def score_map(records):
            return {r["system"]: (r["score"], r["rank"]) for r in rank(self.systems, records)}

        self.assertEqual(score_map(self.raw), score_map(artificial))
        self.assertEqual(cluster_samples(artificial, 400), cluster_samples(self.raw, 400))
        self.assertNotEqual(price_order(rank(self.systems, self.raw))[0]["name"],
                            price_order(rank(self.systems, artificial))[0]["name"])

    def test_original_credit_and_spending(self):
        values = self.credits
        self.assertEqual(len({(r["system"], r["id"]) for r in values}), 2784)
        later = [r for r in values if r["later_rank"]]
        self.assertEqual(len(later), 73)
        self.assertEqual(len({r["id"] for r in later}), 52)
        self.assertEqual(sum(r["phase"] == "correction" for r in values), 4)
        self.assertEqual(sum(r["cost_nusd"] for r in values), 2_415_685_600)
        self.assertEqual(self.study.billing["combined_nusd"], 5_062_344_800)

    def test_receipt_requires_matching_tier_and_usage(self):
        run = self.study.run
        receipt = run["replacement_receipt"]
        rows = (DATA / "replacements.jsonl").read_text(encoding="utf-8").splitlines()
        first = json.loads(rows[0])
        for change in (dict(tier="unexpected"), dict(cost_nusd=first["cost_nusd"] + 1),
                       dict(tokens=dict(first["tokens"], output=-1))):
            text = "\n".join([json.dumps({**first, **change}), *rows[1:]])
            with self.assertRaises(ValueError):
                billed_calls(text, dict(receipt, journal_sha256=digest(text.encode())), run["profiles"])

    def test_price_steps_across_every_cent(self):
        scores = self.data["scores"]
        seen = []
        for cents in range(4300):
            eligible = [r for r in scores if r["total_nusd"] * 100 * 10000 <= cents * r["n"] * 10**9]
            best = min(eligible, key=lambda r: (-r["score"], r["total_nusd"]))
            self.assertTrue(best["best_at_price"])
            if not seen or seen[-1][0] != best["system"]:
                seen.append((best["system"], cents))
        self.assertEqual(seen, [(s["system"], s["minimum_budget_cents"]) for s in self.data["steps"]])
        self.assertEqual(seen, [("e5", 0), ("luna_default", 27), ("luna_fast", 54), ("terra_default", 254), ("sol_default", 546)])

    def test_ties_and_full_panel_interpretation(self):
        scores = self.data["scores"]
        self.assertEqual([r["rank"] for r in scores], [1, 1, 3, 3, 5, 6, 7, 8, 9, 10, 11, 12])
        self.assertEqual([round(r["score"], 2) for r in scores],
                         [91.34, 91.34, 90.91, 90.91, 89.61, 85.04, 82.16, 67.33, 66.98, 30.43, 27.8, 21.98])
        self.assertEqual([round(r["cost_per_10000"], 2) for r in scores],
                         [5.46, 42.04, 16.37, 20.87, 10.94, 2.53, 5.12, .53, .27, 0, 0, 0])
        self.assertEqual(len(self.data["pairs"]), 66)
        first = self.data["pairs"][0]
        self.assertEqual((first["first"], first["second"]), ("sol_default", "astra_fast"))
        self.assertEqual((first["first_ahead"], first["second_ahead"], first["equal"]), (4, 4, 224))
        self.assertEqual((round(first["lower_95"], 2), round(first["upper_95"], 2)), (-2.38, 2.45))
        middle = next(r for r in self.data["pairs"] if r["first"] == "sol_default" and r["second"] == "terra_default")
        self.assertEqual((round(middle["lower_95"], 2), round(middle["upper_95"], 2)), (1.67, 11.03))
        self.assertEqual(middle["first_ahead"] + middle["second_ahead"], 27)

    def test_subgroups_and_reconciliations(self):
        for s in self.data["scores"]:
            for field in ("panel", "origin", "rule"):
                rows = [r for r in self.data["splits"] if r["dimension"] == field and r["system"] == s["system"]]
                self.assertEqual(len({r["selection"] for r in rows}), len(rows))
                for key in ("n", "full", "partial", "useful", "missed", "total_nusd", "credit_tenths"):
                    self.assertEqual(sum(r[key] for r in rows), s[key])
        self.assertEqual(len(self.data["multiple_pairs"]), 66)
        multi = {r["system"]: r for r in self.data["multiple"]}
        for k, expected, useful in (("luna_default", 87.44, 79), ("terra_default", 95.22, 86), ("sol_default", 97.67, 88)):
            self.assertEqual((round(multi[k]["score"], 2), multi[k]["useful"], multi[k]["n"]), (expected, useful, 90))

    def test_exact_published_tables(self):
        tables = {"scores": self.data["scores"], "by-price": price_order(self.data["scores"]),
                  "pairs": self.data["pairs"], "credits": self.credits, "budgets": self.data["steps"],
                  "breakdowns": self.data["splits"], "multiple": self.data["multiple"],
                  "multiple-pairs": self.data["multiple_pairs"]}
        actual = {name + ".csv": digest(benchmark.csv_bytes(rows)) for name, rows in tables.items()}
        self.assertEqual(actual, self.study.run["results"])
        for name in ("cases.csv", "sources.csv"):
            self.assertEqual(digest((DATA / name).read_bytes()), self.study.run["inputs"][name])

    def test_evidence_tampering_is_detected(self):
        with self.assertRaisesRegex(ValueError, "Unexpected evidence"):
            checked(DATA / "cases.csv", digest(b"different"))

    def test_checked_in_results_match_offline_replay(self):
        directory = Path(__file__).resolve().parent / "results"
        replay = benchmark.compare(self.study, [])
        self.assertEqual(benchmark.csv_bytes(replay["scores"]), (directory / "scores.csv").read_bytes())
        self.assertEqual(replay, json.loads((directory / "results.json").read_bytes()))


if __name__ == "__main__":
    unittest.main()
