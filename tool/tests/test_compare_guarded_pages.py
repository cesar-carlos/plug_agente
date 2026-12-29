import unittest

from tool.benchmarks.compare_guarded_pages import compare


def report(timings=(100, 100, 100, 100)):
    return {
        "schema": 1, "runtime": "dart", "mode": "debug", "system": "Windows", "processors": 4,
        "results": [
            {"round": trial, "rows": size, "concurrency": clients,
             "samples_us": [us] * 100, "p50_us": us, "p95_us": us, "p99_us": us, "cpu_us_per_page": 30}
            for trial, us in enumerate(timings)
            for size in (250, 1000) for clients in (1, 2)
        ],
    }


class GuardedComparisonTest(unittest.TestCase):
    def test_requires_repeated_non_overlapping_slowdown(self):
        for timings, signal in [
            ((106, 107, 109, 108), "regression"),
            ((100, 110, 109, 112), "review"),
            ((105, 105, 105, 105), "observed"),
            ((100, 100, 100, 800), "observed"),
        ]:
            with self.subTest(timings=timings):
                rows = compare(report(), report(timings))
                self.assertEqual(len(rows), 16)
                for _, _, metric, _, _, _, status in rows:
                    self.assertEqual(status, signal if metric in ("p50_us", "p95_us") else "observed")

    def test_rejects_invalid_or_incompatible_reports(self):
        broken = report()
        broken["results"].pop()
        duplicate = report()
        duplicate["results"][0]["round"] = 2
        inconsistent = report()
        inconsistent["results"][0]["p99_us"] = 42
        invalid_cpu = report()
        invalid_cpu["results"][0]["cpu_us_per_page"] = float("nan")
        for candidate in [broken, duplicate, inconsistent, invalid_cpu, {**report(), "runtime": "other"}]:
            with self.assertRaises(ValueError):
                compare(report(), candidate)
