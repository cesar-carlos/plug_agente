import contextlib
import io
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tool.ci.check_implementation_index import Index
from tool.ci.related_checks import (
    Analysis, Edit, Plan, coverage_summary, dart_edit, flutter_results, parse_dart,
)


class DartAnalysisTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.parsed = parse_dart({
            "a": "String f(int x) => g('a b', x);",
            "format": '/// note\nString f(int x,) => g("a b", x,);',
            "literal": "String f(int x) => g('ab', x);",
            "nullable": "String f(int? x) => g('a b', x);",
            "guard": "int f(int x) { if (x > 1) throw Error(); return x; }",
            "limit": "int f(int x) { if (x >= 1) throw Error(); return x; }",
            "failure": "int f(int x) { if (x > 1) throw Exception(); return x; }",
            "record": "const v = (1,);",
            "value": "const v = (1);",
            "invalid": "int f( => 1;",
            "empty": "",
            "version": "// @dart=3.10\nconst v = (1);",
            "test": "import 'package:plug_agente/x.dart';\n// import 'package:plug_agente/y.dart';",
            "flow": """void f(bool a, bool b) {
  if (a &&
      b) {
    log(
      value: a,
    );
  }
  final selected = a
      ? 1
      : 2;
  return;
}""",
        })

    def edit(self, before, after):
        return dart_edit(self.parsed[before], self.parsed[after])

    def test_optional_commas_doc_comments_and_equivalent_quotes_are_cosmetic(self):
        self.assertEqual(self.edit("a", "format"), Edit())

    def test_record_comma_language_version_and_invalid_syntax_cannot_disappear(self):
        for before in ("record", "version", "invalid"):
            with self.subTest(before=before):
                self.assertTrue(self.edit(before, "value").roles)

    def test_roles_come_from_changed_nodes_and_deletions_have_no_new_lines(self):
        for before, after, role in [("a", "literal", "result"), ("a", "nullable", "signature"),
                                    ("guard", "limit", "branch"), ("guard", "failure", "failure")]:
            with self.subTest(after=after):
                self.assertIn(role, self.edit(before, after).roles)
                self.assertEqual(self.edit(before, after).lines, {1})
        self.assertEqual(self.edit("a", "empty").lines, set())
        self.assertTrue(self.edit("a", "empty").roles)

    def test_imports_exclude_comments(self):
        self.assertEqual(self.parsed["test"]["imports"], ["package:plug_agente/x.dart"])

    def test_arguments_in_a_branch_are_not_conditions(self):
        kinds = self.edit("empty", "flow").kinds
        self.assertEqual(kinds[2], "condition")
        self.assertEqual(kinds[3], "condition")
        self.assertEqual(kinds[5], "argument")
        self.assertEqual(kinds[8], "condition")
        self.assertNotEqual(kinds[9], "condition")


class MutationTests(unittest.TestCase):
    def test_mutants_are_single_edits_to_selected_numeric_comparisons(self):
        from tool.ci.mutations import select_sites, variants

        path = "lib/x.dart"
        source = """// 😀 > and != should not match
bool check(int? a, int b) => a != null && a >= b &&
    b == 2;
const flag = 1 < 2 && true;
bool other(int x) => x > 0 && x != 2;
"""
        sites = select_sites({path: source}, {path: {1, 2, 4}})
        self.assertEqual([(s.line, s.original, s.replacement) for s in sites], [(2, ">=", ">"), (3, "==", "!=")])
        control = variants({path: source}, sites, "abc", None)[path]
        mutant = variants({path: source}, sites, "abc", 1)[path]
        self.assertEqual(mutant, control.replace("b == 2", "b != 2"))
        self.assertIn("a >= b", mutant)
        self.assertIn("x > 0 && x != 2", mutant)

    def test_repeated_assertion_requires_changed_outcome_in_the_failing_test(self):
        from tool.ci.mutations import Run, classify

        test = ("test/x_test.dart", "rejects oversize")
        other = ("test/y_test.dart", "rejects oversize")
        baseline = Run({test: "F", other: "F"}, {})
        killed = Run({test: "T", other: "F"}, {test: "test/x_test.dart:7"})
        passed = Run({test: "T", other: "F"}, {})
        unrelated = Run(passed.traces, {other: "test/y_test.dart:7"})
        self.assertEqual(classify(baseline, killed, killed)[0], "detected")
        self.assertEqual(classify(baseline, passed, passed)[0], "survived")
        self.assertEqual(classify(baseline, baseline, baseline)[0], "unchanged")
        missed = Run({test: "", other: ""}, {})
        self.assertEqual(classify(missed, missed, missed)[0], "unreached")
        truncated = Run({test: "FF", other: "F"}, {})
        self.assertEqual(classify(baseline, truncated, truncated)[0], "inconclusive")
        for first, second in [(None, None), (killed, None), (killed, passed), (unrelated, unrelated),
                              (killed, Run(killed.traces, {test: "test/x_test.dart:8"})),
                              (Run({test: "T"}, {}), Run({test: "T"}, {}))]:
            self.assertEqual(classify(baseline, first, second)[0], "inconclusive")

    def test_injected_failures_do_not_imply_ordinary_detection(self):
        from tool.ci.mutations import Run, classify

        fault = ("test/x_test.dart", "[fault injection] invalid owner")
        ordinary = ("test/z_test.dart", "ordinary")
        original = Run({fault: "F", ordinary: "F"}, {})
        isolated = Run({fault: "T", ordinary: "F"}, {fault: "5:2"})
        mixed = Run({fault: "T", ordinary: "T"}, {fault: "5:2", ordinary: "6:3"})
        self.assertEqual(classify(original, isolated, isolated), ("defensive", fault))
        self.assertEqual(classify(original, mixed, mixed), ("detected", ordinary))

    def test_stream_requires_completed_matching_tests_and_real_assertions(self):
        from tool.ci.mutations import read_run

        path = "test/x_test.dart"
        root = Path.cwd()
        events = [
            {"type": "suite", "suite": {"id": 1, "path": str(root / path)}},
            {"type": "testStart", "test": {"id": 2, "suiteID": 1, "name": "sample"}},
            {"type": "print", "testID": 2, "messageType": "print", "message": "nonce:0:T"},
            {"type": "error", "testID": 2, "isFailure": True, "error": "Expected: true",
             "stackTrace": "package:matcher  expect\ntest/x_test.dart 5:2  main.<fn>"},
            {"type": "testDone", "testID": 2, "result": "failure", "hidden": False, "skipped": False},
            {"type": "done", "success": False},
        ]

        def read(rows):
            return read_run("\n".join(map(json.dumps, rows)), 1, root, {path}, "nonce", 0)

        self.assertEqual(read(events).traces, {(path, "sample"): "T"})
        self.assertIsNone(read(events[:-1]))
        self.assertIsNone(read([*events[:2], events[3], events[2], *events[4:]]))
        for index, update in [(3, {"isFailure": False}), (3, {"stackTrace": "TimeoutException"}),
                              (4, {"hidden": True}), (4, {"skipped": True}), (5, {"success": True})]:
            changed = events.copy()
            changed[index] = {**events[index], **update}
            self.assertIsNone(read(changed))


class DirectionTests(unittest.TestCase):
    def test_injected_probe_cannot_override_a_survivor_or_an_unstable_ordinary_run(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, Stop, isolated_candidates

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        pair = Pair(decision, 0, "F-", "TT", None)
        stop = Stop(decision.path, 0, 0, 1, 1, 0, 1, (0, 6), "T", pair=pair)
        key = "test/a_test.dart", "ordinary"
        injected = "test/b_test.dart", "[fault injection] invalid grant"
        decision.observe(1, key[1], {"F-", "TT"})
        decision.observe(2, injected[1], {"F-", "TT"})
        baseline = {(0, key[0]): Run({key: "B0FDF"}, {})}
        faults = {(0, injected[0]): Run({injected: "B0T1TDTB0FDF"}, {})}
        masked = {(0, key[0]): Run({key: "B0FX1FDF"}, {})}
        survived = {(0, key[0]): Run({key: "B0FX1TDT"}, {})}
        detected = {(0, key[0]): Run({key: "B0FX1TDT"}, {key: "4:9"})}
        candidates = isolated_candidates([stop], baseline, masked, masked, faults)
        self.assertEqual(candidates[0][0][2].fault_test, injected[1])
        for first, repeat in [(survived, survived), (detected, detected), (masked, survived)]:
            self.assertFalse(isolated_candidates([stop], baseline, first, repeat, faults))

    def test_masked_direction_only_accepts_a_paired_fault_in_the_same_control(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, fault_pair, isolated_witness, selected_names

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        pair = Pair(decision, 0, "F-", "TT", None)
        ordinary = "test/x_test.dart", "ordinary"
        injected = ordinary[0], "[fault injection] invalid grant"
        decision.observe(1, ordinary[1], {"F-", "TT"})
        decision.observe(2, injected[1], {"F-"})
        decision.observe(3, injected[1], {"TT"})
        self.assertIsNone(fault_pair(pair))
        decision.observe(4, injected[1], {"F-", "TT"})
        fault = fault_pair(pair)
        self.assertEqual(fault.fault_test, injected[1])
        self.assertIsNone(fault_pair(fault))
        control = Run({ordinary: "B0FDF", injected: "B0T1TDTB0FDF"}, {})
        self.assertEqual(selected_names(control, fault), {injected[1]})
        absent = Run({ordinary: "B0T1TDT", injected: "B0FDF"}, {})
        self.assertFalse(selected_names(absent, fault))
        for change, expected in [("B0FX1TDT", "TT"), ("B0FX1FDF", None)]:
            trial = Run({ordinary: "B0FDF", injected: "B0T1TDT" + change}, {injected: "4:7"})
            self.assertEqual(isolated_witness(control, trial, trial, fault, injected), expected)

    def test_single_invocation_needs_repeatable_assertion_and_unchanged_prefix_and_peers(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, invocation_target, isolated_witness

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        pair = Pair(decision, 0, "TT", "F-", None)
        key = "test/a_test.dart", "receipt"
        peer = key[0], "other"
        prefix = "B0T1FDFB0FDF"
        control = Run({key: prefix + "B0T1TDT", peer: "B0FDF"}, {})
        target = invocation_target(control, key, pair)
        self.assertEqual(target, (2, 2))
        changed = prefix + "B0TXDF"

        def trial(trace, other="B0FDF", location="4:9"):
            return Run({key: trace, peer: other}, {key: location} if location else {})

        good = trial(changed)
        self.assertEqual(isolated_witness(control, good, good, pair, key), "F-")
        for bad in [trial("B0TXDF"), trial("B0T1TDTB0FDFB0TXDF"), trial(changed + "B0TXDF"),
                    trial(changed, other=""), trial(changed, location=None), trial(prefix + "B0T1TDT")]:
            self.assertIsNone(isolated_witness(control, bad, bad, pair, key))
        self.assertIsNone(isolated_witness(control, good, trial(changed, location="4:10"), pair, key))

    def test_alternative_continuation_requires_an_observed_compatible_decision_flip(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, isolated_witness

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, ["||", 1, 2]]))
        decision.observe(1, "ordinary", {"F--", "TFT", "TFF"})
        pair = Pair(decision, 0, "F--", "TFT", None)
        key = "test/a_test.dart", "ordinary"
        control = Run({key: "B0FDF"}, {})
        alternative = Run({key: "B0FX1TDT"}, {key: "7:9"})
        masked = Run({key: "B0FX1F2FDF"}, {key: "7:9"})
        self.assertIsNone(isolated_witness(control, alternative, alternative, pair, key))
        decision.observe(2, "another", {"TT-"})
        self.assertEqual(isolated_witness(control, alternative, alternative, pair, key), "TT-")
        self.assertIsNone(isolated_witness(control, masked, masked, pair, key))

    def test_one_scoped_witness_cannot_hide_another_selected_tests_missing_trace(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, evaluate_pair

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        pair = Pair(decision, 1, "TF", "TT", None)
        first = "test/x_test.dart", "first"
        second = "test/x_test.dart", "second"
        control = Run({first: "B0T1FDF", second: "B0FDFB0T1FDF"}, {})
        for failures in ({}, {first: "3:1"}):
            for missing in ("", "B0FDF", "B0T1FXDT"):
                with self.subTest(failures=failures, missing=missing):
                    trial = Run({first: "B0T1FXDT", second: missing}, failures)
                    self.assertEqual(evaluate_pair(control, trial, trial, pair, scoped=True)[0], "inconclusive")

    def test_two_directions_share_one_evaluation_and_keep_null_guard(self):
        from tool.ci.mcdc import instrument_decisions
        from tool.ci.short_circuit_mutations import instrument, select_stops

        path = "lib/x.dart"
        code = "int hits = 0; bool f(String? s, int n) => s != null && (++hits > n || s.isEmpty);"
        sources, targets = {path: code}, {path: {1}}
        guards = "bool g(dynamic x) => x is int && x is! String && x == null && x.isSuccess() && x.isError();"
        parsed = parse_dart({**sources, "guards": guards}, probes=True)
        self.assertEqual(parsed.pop("guards")["decisions"][0]["guardBypass"], ["T", "F", "F", "T", "F"])
        with contextlib.redirect_stdout(io.StringIO()) as messages, patch(
            "tool.ci.mcdc.parse_dart", return_value=parsed
        ), patch(
            "tool.ci.short_circuit_mutations.parse_dart", return_value=parsed
        ):
            _, decisions = instrument_decisions(sources, targets, "abc")
            decision = decisions[0]
            decision.observe(1, "ordinary", set(decision.paths))
            stops = select_stops(sources, targets, decisions, bidirectional=True)
            self.assertEqual([(s.index, s.force) for s in stops],
                             [(0, "F"), (1, "T"), (1, "F"), (2, "T"), (2, "F")])
            decision.ambiguous = True
            self.assertFalse(select_stops(sources, targets, decisions, bidirectional=True))
        self.assertIn("F->T protected guard", messages.getvalue())
        self.assertIn("no reliable pair", messages.getvalue())
        probe = instrument(sources, stops, "abc")[path] + """
void main() {
  for (final choice in [-1, 0, 1, 2, 3, 4]) {
    activeabc_0 = choice == 0;
    activeabc_1 = choice == 1;
    activeabc_2 = choice == 2;
    activeabc_3 = choice == 3;
    activeabc_4 = choice == 4;
    hits = 0;
    print([f(null, 0), f('x', 0), f('x', 5), f('', 5), hits]);
  }
  activeabc_4 = false;
  activeabc_1 = true;
  remainingabc_1 = 2;
  hits = 0;
  print([f('x', 9), f(null, 0), f('x', 0), f('x', 9), f('x', 9), hits]);
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            sample = Path(tmp) / "check.dart"
            sample.write_text(probe, encoding="utf-8")
            result = subprocess.run([shutil.which("dart") or "dart", str(sample)], cwd=tmp,
                                    capture_output=True, encoding="utf-8", check=True)
        self.assertEqual([s for s in result.stdout.splitlines() if s.startswith("[")], [
            "[false, true, false, true, 3]", "[false, false, false, false, 0]",
            "[false, true, true, true, 3]", "[false, false, false, true, 3]",
            "[false, true, true, true, 3]", "[false, true, false, false, 3]",
            "[false, false, true, true, false, 4]",
        ])

    def test_reopening_a_branch_needs_real_continuation_and_the_expected_decision(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, evaluate_pair

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        pair = Pair(decision, 0, "F-", "TT", None)
        key = "test/x_test.dart", "ordinary"
        before = Run({key: "B0FDF"}, {})
        def status(trace, fails=True):
            trial = Run({key: trace}, {key: "3:1"} if fails else {})
            return evaluate_pair(before, trial, trial, pair)[0]

        self.assertEqual(status("B0FX1TDT"), "detected")
        self.assertEqual(status("B0FX1TDT", False), "survived")
        self.assertEqual(status("B0FX1FDF", False), "masked")
        for trace in ("B0FX1FDF", "B0FXDT", "B0T1TDT", "B0FX1FDT"):
            self.assertEqual(status(trace), "inconclusive")
        self.assertEqual(status("B0FX1FDFB0FX1TDT", False), "inconclusive")

    def test_defensive_reverse_still_requires_a_paired_fault_injection(self):
        from tool.ci.mcdc import Decision, assess, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import directions, evaluate_pair

        decision = Decision("lib/x.dart", 1, [], paths_for(["||", 0, 1]))
        fault = "test/x_test.dart", "[fault injection] mismatched"
        decision.observe(1, "ordinary", {"FF", "FT"})
        decision.observe(2, fault[1], {"FF", "T-"})
        reverse, forward = directions(decision, 0, assess(decision, 0))
        self.assertEqual((reverse.source, reverse.target), (forward.target, forward.source))
        before = Run({fault: "B0F1FDFB0TDT"}, {})
        trial = Run({fault: "B0FXDT"}, {fault: "4:5"})
        self.assertEqual(evaluate_pair(before, trial, trial, reverse), ("defensive", fault))
        self.assertEqual(evaluate_pair(before, trial, trial, forward)[0], "inconclusive")
        unpaired = Run({fault: "B0F1FDF"}, {})
        self.assertEqual(evaluate_pair(unpaired, trial, trial, reverse)[0], "inconclusive")

    def test_scoped_mutation_leaves_other_tests_unchanged_even_at_the_same_site(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, evaluate_pair, selected_names

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        pair = Pair(decision, 1, "TF", "TT", None)
        ordinary = "test/x_test.dart", "ordinary"
        fault = "test/x_test.dart", "[fault injection] invalid"
        before = Run({ordinary: "B0T1FDF", fault: "B0T1FDF"}, {})
        self.assertEqual(selected_names(before, pair), {ordinary[1]})
        trial = Run({ordinary: "B0T1FXDT", fault: "B0T1FDF"}, {ordinary: "2:8"})
        self.assertEqual(evaluate_pair(before, trial, trial, pair, scoped=True), ("detected", ordinary))
        for trace in ("B0T1FXDT", "", "B0FDF"):
            drift = Run({**trial.traces, fault: trace}, trial.failures)
            self.assertEqual(evaluate_pair(before, drift, drift, pair, scoped=True)[0], "inconclusive")


class PairMutationTests(unittest.TestCase):
    def test_secondary_short_circuit_failure_cannot_supply_the_strict_witness(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, evaluate_pair

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", ["||", 0, 1], 2]))
        pair = Pair(decision, 2, "FTT", "FTF", None)
        run = "test/x_test.dart", "run"
        validate = "test/x_test.dart", "validate"
        baseline = Run({run: "B0T2TDT", validate: "B0F1T2TDT"}, {})
        paths = {run: "B0T2TXDF", validate: "B0F1T2TXDF"}
        both = Run(paths, {run: "9:7", validate: "9:7"})
        self.assertEqual(evaluate_pair(baseline, both, both, pair), ("detected", validate))
        partial = Run(paths, {run: "9:7"})
        self.assertEqual(evaluate_pair(baseline, partial, partial, pair)[0], "inconclusive")
        drift = Run({**paths, run: "B0F1T2TXDF"}, both.failures)
        self.assertEqual(evaluate_pair(baseline, drift, drift, pair)[0], "inconclusive")

    def test_pair_selection_respects_negation_and_requires_an_ordinary_reference(self):
        from tool.ci.mcdc import Decision, assess, paths_for
        from tool.ci.short_circuit_mutations import select_pair

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, ["!", 1]]))
        decision.observe(1, "normal", {"TF", "TT"})
        strict = select_pair(decision, 1, assess(decision, 1))
        self.assertEqual((strict.source, strict.target), ("TF", "TT"))
        decision.observe(2, "[fault injection] guard", {"F-", "TF"})
        guard = assess(decision, 0)
        pair = select_pair(decision, 0, guard)
        self.assertEqual((pair.source, pair.target), ("F-", "TF"))
        decision.ambiguous = True
        self.assertIsNone(select_pair(decision, 1, assess(decision, 1)))
        decision.ambiguous = False
        decision.examples.clear()
        self.assertIsNone(select_pair(decision, 0, guard))

    def test_strict_detection_needs_the_actual_pair_in_the_failing_test(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, evaluate_pair

        decision = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        pair = Pair(decision, 1, "TT", "TF", None)
        test = "test/a_test.dart", "ordinary"
        control = Run({test: "B0T1TDT"}, {})

        def trial(trace, assertion="6:4"):
            return Run({test: trace}, {test: assertion})

        mutant = trial("B0T1TXDF")
        self.assertEqual(evaluate_pair(control, mutant, mutant, pair), ("detected", test))
        for bad in ["B0T1TDF", "B0T1TXDT", "B0F1TXDF", "B0T1FXDF", "B1TXDF", "B0T1TXDFB"]:
            self.assertEqual(evaluate_pair(control, trial(bad), trial(bad), pair)[0], "inconclusive")
        self.assertEqual(evaluate_pair(control, mutant, trial("B0T1TXDF", "6:7"), pair)[0], "inconclusive")
        passed = Run(mutant.traces, {})
        self.assertEqual(evaluate_pair(control, passed, passed, pair)[0], "survived")
        injected = "test/a_test.dart", "[fault injection] foreign"
        both = Run({**control.traces, injected: "B0T1TDT"}, {})
        traces = {**mutant.traces, injected: "B0T1TXDF"}
        mixed = Run(traces, {**mutant.failures, injected: "8:2"})
        self.assertEqual(evaluate_pair(both, mixed, mixed, pair), ("detected", test))
        only_fault = Run(traces, {injected: "8:2"})
        self.assertEqual(evaluate_pair(both, only_fault, only_fault, pair)[0], "inconclusive")
        unproven = Run({**mutant.traces, injected: "B0T1TDT"}, mixed.failures)
        self.assertEqual(evaluate_pair(both, unproven, unproven, pair)[0], "inconclusive")

    def test_defensive_detection_requires_local_control_and_never_becomes_ordinary(self):
        from tool.ci.mcdc import Decision, paths_for
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import Pair, evaluate_pair

        decision = Decision("lib/x.dart", 1, [], paths_for(["||", 0, 1]))
        fault = "test/x_test.dart", "[fault injection] foreign ID"
        ordinary = "test/x_test.dart", "ordinary"
        pair = Pair(decision, 0, "T-", "FF", fault[1])
        before = Run({fault: "B0F1FDFB0TDT"}, {})
        mutant = Run({fault: "B0F1FDFB0TX1FDF"}, {fault: "7:3"})
        self.assertEqual(evaluate_pair(before, mutant, mutant, pair), ("defensive", fault))
        other = "test/x_test.dart", "[fault injection] history"
        decision.observe(7, other[1], {"T-", "FF"})
        combined = Run({**before.traces, other: "B0TDTB0F1FDF"}, {})
        both = Run({**mutant.traces, other: "B0TX1FDF"}, {**mutant.failures, other: "11:4"})
        self.assertEqual(evaluate_pair(combined, both, both, pair)[0], "defensive")
        for key in [ordinary, fault]:
            control = Run({key: "B0TDT"}, {})
            changed = Run({key: "B0TX1FDF"}, {key: "7:3"})
            self.assertEqual(evaluate_pair(control, changed, changed, pair)[0], "inconclusive")


class ShortCircuitTests(unittest.TestCase):
    def test_interleaved_queries_must_complete_in_their_own_frame(self):
        from tool.ci.short_circuit_mutations import Stop, observe

        path = "test/r_test.dart"
        root = Path.cwd()
        site = Stop("lib/r.dart", 2, 0, 1, 1, 0, 5, (0, 12), "F", scope=0)

        def read(end):
            messages = ["g2@8:B", "s0@8:T", "g2@9:B", "s0@9:T", "g2@9:DF", end]
            rows = [
                {"type": "suite", "suite": {"id": 1, "path": str(root / path)}},
                {"type": "testStart", "test": {"id": 4, "suiteID": 1, "name": "queries"}},
                *[{"type": "print", "messageType": "print", "testID": 4, "message": "abc:" + msg}
                  for msg in messages],
                {"type": "testDone", "testID": 4, "result": "success", "hidden": False, "skipped": False},
                {"type": "done", "success": True},
            ]
            return observe(root, path, "\n".join(map(json.dumps, rows)), 0, "abc", 0, site)

        self.assertEqual(read("g2@8:DT").traces[(path, "queries")], "BTDTBTDF")
        self.assertIsNone(read("g2@10:DT"))

    def test_exported_controls_do_not_collide_between_libraries(self):
        from tool.ci.short_circuit_mutations import Stop, instrument

        sources = {path: "bool f(bool a, bool b) => a && b;" for path in ("lib/a.dart", "lib/b.dart")}
        stops = [Stop(p, i, 0, 1, 27, 26, 27, (26, 32), "F") for i, p in enumerate(sources)]
        copies = instrument(sources, stops, "abc")
        self.assertIn("activeabc_0", copies["lib/a.dart"])
        self.assertNotIn("activeabc_0", copies["lib/b.dart"])

    def test_requires_a_changed_decision_after_the_same_operand_was_reached(self):
        from tool.ci.short_circuit_mutations import compare_trace

        self.assertEqual(compare_trace("BTDT", "BTXDF", "F"), "flipped")
        self.assertEqual(compare_trace("BFDFBTDT", "BFDFBTXDT", "F"), "masked")
        self.assertEqual(compare_trace("BDF", "BDF", "T"), "inactive")
        for before, after in [("BTDT", "BFXDF"), ("BTDT", "BTDF"), ("BTDT", "BTX"),
                              ("BFDT", "BFXDF"), ("BTDT", "BBTXDFDT"), ("BDF", "BXDT")]:
            self.assertIsNone(compare_trace(before, after, "F"))

    def test_partial_pairs_choose_only_the_stopping_side_and_skip_numeric_mutants(self):
        from tool.ci.mcdc import instrument_decisions
        from tool.ci.short_circuit_mutations import instrument, select_stops

        path = "lib/x.dart"
        code = "bool f(String? s, int n) => s == null || (s.isNotEmpty && n > 2 && n.isOdd);"
        sources, targets = {path: code}, {path: {1}}
        parsed = parse_dart(sources, probes=True)
        with patch("tool.ci.mcdc.parse_dart", return_value=parsed), patch(
            "tool.ci.short_circuit_mutations.parse_dart", return_value=parsed
        ):
            _, decisions = instrument_decisions(sources, targets, "abc")
            decision = decisions[0]
            decision.observe(1, "normal", set(decision.paths))
            stops = select_stops(sources, targets, decisions)
            self.assertEqual([(s.index, s.force) for s in stops], [(0, "T"), (1, "F")])
            decision.coupled = True
            self.assertEqual(select_stops(sources, targets, decisions), [])
        probe = instrument(sources, stops, "abc")[path] + """
void main() {
  for (final choice in [-1, 0, 1]) {
    activeabc_0 = choice == 0;
    activeabc_1 = choice == 1;
    print([f(null, 3), f('a', 3), f('', 4)]);
  }
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            sample = Path(tmp) / "check.dart"
            sample.write_text(probe, encoding="utf-8")
            result = subprocess.run([shutil.which("dart") or "dart", str(sample)], cwd=tmp,
                                    capture_output=True, encoding="utf-8", check=True)
        self.assertEqual([s for s in result.stdout.splitlines() if s.startswith("[")],
                         ["[true, true, false]", "[true, true, true]", "[true, false, false]"])

    def test_only_stable_assertions_on_changed_decisions_are_evidence(self):
        from tool.ci.mutations import Run
        from tool.ci.short_circuit_mutations import evaluate

        key = "test/x_test.dart", "validate"
        original = Run({key: "BTDT"}, {})
        caught = Run({key: "BTXDF"}, {key: "3:4"})
        masked = Run({key: "BTXDT"}, {})
        passed = Run({key: "BTXDF"}, {})
        self.assertEqual(evaluate(original, caught, caught, "F"), ("detected", key))
        self.assertEqual(evaluate(original, passed, passed, "F"), ("survived", key))
        self.assertEqual(evaluate(original, masked, masked, "F")[0], "masked")
        for run in [None, passed, Run(caught.traces, {key: "3:5"})]:
            self.assertEqual(evaluate(original, caught, run, "F")[0], "inconclusive")
        unrelated = Run(masked.traces, caught.failures)
        self.assertEqual(evaluate(original, unrelated, unrelated, "F")[0], "inconclusive")


class IndependenceTests(unittest.TestCase):
    def test_same_test_evidence_prefers_one_fixture_but_cannot_upgrade_skipped_values(self):
        from tool.ci.mcdc import Decision, assess, paths_for

        case = Decision("lib/x.dart", 1, [], paths_for(["&&", 0, 1]))
        case.observe(1, "same title", {"F-"})
        case.observe(2, "same title", {"TT"})
        self.assertIsNone(assess(case, 0).shared_test)
        case.observe(3, "controlled", {"F-"})
        case.observe(3, "controlled", {"TT"})
        self.assertEqual(assess(case, 0).shared_test, "controlled")
        self.assertEqual(assess(case, 0).status, "short-circuit")

    def test_structural_limit_distinguishes_one_and_two_incomplete_traces(self):
        from tool.ci.mcdc import Decision, assess, paths_for

        paths = paths_for(["&&", ["||", 0, 1], 2])
        case = Decision("lib/x.dart", 1, [], paths, dict.fromkeys(paths, "case"))
        first, second, third = [assess(case, i) for i in range(3)]
        self.assertEqual((first.status, first.skipped_sides, first.strict_possible), ("short-circuit", 2, False))
        self.assertEqual((second.status, second.skipped_sides, second.strict_possible), ("short-circuit", 1, False))
        self.assertEqual((third.status, third.skipped_sides, third.strict_possible), ("strict", 0, True))
        # Both observed traces bypass the middle operand. A stronger pair
        # exists in the tree but has not run yet.
        case.examples = {"T-T": "one", "T-F": "two"}
        self.assertEqual(assess(case, 2).status, "short-circuit")
        self.assertTrue(assess(case, 2).strict_possible)

    def test_injected_evidence_requires_a_complete_pair_in_the_same_test(self):
        from tool.ci.mcdc import Decision, assess, paths_for

        case = Decision("lib/x.dart", 1, [], paths_for(["||", 0, 1]), {"FF": "normal", "FT": "normal"})
        fault = "[fault injection] wrong owner"
        case.observe(11, fault, {"T-"})
        case.observe(12, fault, {"FF"})
        self.assertEqual(assess(case, 0).status, "candidate")
        case.observe(11, fault, {"FF"})
        self.assertEqual(assess(case, 0).status, "defensive")
        self.assertEqual(assess(case, 1).status, "strict")
        self.assertNotIn("T-", case.examples)
        case.observe(17, "ordinary", {"T-"})
        self.assertEqual(assess(case, 0).status, "short-circuit")
        case.coupled = True
        self.assertEqual(assess(case, 0).status, "unknown")

    def test_coupled_or_ambiguous_inputs_do_not_create_missing_test_claims(self):
        from tool.ci.mcdc import Decision, paths_for, report

        self.assertEqual(paths_for(["&&", 0, ["!", 1]]), {"F-": "F", "TT": "F", "TF": "T"})
        for flag in ("ambiguous", "coupled"):
            case = Decision("lib/x.dart", 1, [[1, 1, 0, 1], [1, 6, 5, 6]],
                            paths_for(["&&", 0, 1]), {"F-": "example"})
            setattr(case, flag, True)
            with contextlib.redirect_stdout(io.StringIO()) as output:
                report({0: case}, details=False)
            self.assertIn("0 candidates, 2 unknown", output.getvalue())

    def test_interleaved_invocations_have_distinct_evidence_and_skipped_values_never_merge(self):
        from tool.ci.condition_outcomes import successful_markers

        events = [{"type": "print", "messageType": "print", "testID": 7, "message": "abcd:2" + event}
                  for event in ["@1:B", "@2:B", "@2:0F", "@2:DF", "@1:0T", "@1:DT"]]
        events += [{"type": "testDone", "testID": 7, "result": "success"}, {"type": "done", "success": True}]
        self.assertEqual(successful_markers("\n".join(map(json.dumps, events)), "abcd", {2}), [
            (7, "7", 2, ["B", "0T", "DT"]), (7, "7", 2, ["B", "0F", "DF"]),
        ])

    def test_only_fully_observed_pairs_establish_unique_cause(self):
        from tool.ci.mcdc import classify

        paths = {"F--": "F", "TT-": "T", "TFT": "T", "TFF": "F"}
        seen = {"F--", "TT-", "TFT", "TFF"}
        self.assertEqual(classify(paths, seen, 0)[0], "short-circuit")
        self.assertEqual(classify(paths, seen, 1)[0], "short-circuit")
        self.assertEqual(classify(paths, seen, 2)[0], "strict")
        # A different result caused by B cannot prove C. A skipped C
        # cannot supply the missing true value either.
        self.assertEqual(classify(paths, seen - {"TFT"}, 2), ("candidate", ("TFF", "TFT")))
        self.assertEqual(classify(paths, set(), 2)[0], "unknown")

    def test_rejects_incomplete_interleaved_and_impossible_decisions(self):
        from tool.ci.mcdc import traces

        paths = {"T-": "T", "FT": "T", "FF": "F"}
        self.assertEqual(traces(["B", "0T", "DT", "B", "0F", "1F", "DF"], paths), {"T-", "FF"})
        for messages in [
            "B 0T", "B 0F DT", "B 0T DF", "0T DT", "B 0T 1T DT", "B 0F B 0T DT 1F DF",
            "B 0F 0F 1T DT", "B 0T DT B 0F", "B 1F 0F DF",
        ]:
            with self.subTest(messages=messages):
                self.assertIsNone(traces(messages.split(), paths))

    def test_instrumented_dart_records_actual_order_promotions_and_nested_decisions(self):
        from tool.ci.mcdc import instrument_decisions

        code = """bool f(String? s, bool b) => s != null && (b || s.isEmpty);
int g(String? s) => s == null || s.isEmpty ? 0 : s.length;
const skip = true && false;
bool repeated(bool a) => a && !a;
void main() {
  print([f(null, true), f('a', true), f('a', false), g('ok')]);
}
"""
        p = "lib/x.dart"
        copies, decisions = instrument_decisions({p: code}, {p: {1, 2, 3, 4}}, "abcd")
        self.assertEqual(len(decisions), 3)
        self.assertTrue(decisions[2].coupled)
        self.assertFalse(decisions[0].coupled)
        self.assertEqual(decisions[0].paths, {"F--": "F", "TT-": "T", "TFT": "T", "TFF": "F"})
        with tempfile.TemporaryDirectory() as tmp:
            sample = Path(tmp) / "sample.dart"
            sample.write_text(copies[p], encoding="utf-8")
            result = subprocess.run([shutil.which("dart") or "dart", str(sample)], cwd=tmp,
                                    capture_output=True, encoding="utf-8", check=True)
        self.assertEqual(result.stdout.splitlines(), [
            "abcd:0:B", "abcd:0:0F", "abcd:0:DF",
            "abcd:0:B", "abcd:0:0T", "abcd:0:1T", "abcd:0:DT",
            "abcd:0:B", "abcd:0:0T", "abcd:0:1F", "abcd:0:2F", "abcd:0:DF",
            "abcd:1:B", "abcd:1:0F", "abcd:1:1F", "abcd:1:DF",
            "[false, true, false, 2]",
        ])


class PlanTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()

    def create(self, path):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.touch()

    def test_probes_preserve_promotion_and_short_circuit_and_ignore_non_boolean_sites(self):
        from tool.ci.condition_outcomes import instrument

        code = """int calls = 0;
bool check(String? s) => s != null && s.length > ++calls;
int length(String? s) => s == null ? 0 : s.length;
const flag = 1 < 2;
int fallback(int? n) => n ?? 2;
int select(int n) => switch(n) { _ => 2 };
bool matches(Object? x) { if (x case int _) return true; return false; }
void main() {
  print([check(null), check('abcd'), check('a'), calls, length(null), length('a')]);
}
"""
        path = "lib/example.dart"
        with contextlib.redirect_stdout(io.StringIO()) as output:
            sources, sites = instrument({path: code}, {path: set(range(2, 8))}, "abcd")
        self.assertIn("no supported predicate at 4,5,6,7", output.getvalue())
        self.assertEqual(list(sites.values()), [(path, 2, 26), (path, 2, 39), (path, 3, 26)])
        sample = self.root / "example.dart"
        sample.write_text(sources[path], encoding="utf-8")
        result = subprocess.run([shutil.which("dart") or "dart", str(sample)], cwd=self.root,
                                capture_output=True, encoding="utf-8", check=True)
        self.assertEqual(result.stdout.splitlines(), [
            "abcd:0:F", "abcd:0:T", "abcd:1:T", "abcd:0:T", "abcd:1:F", "abcd:2:T", "abcd:2:F",
            "[false, true, false, 2, 0, 1]",
        ])

    def test_outcomes_require_exact_markers_from_visible_passing_tests_in_a_complete_run(self):
        from tool.ci.condition_outcomes import observations

        events = [
            {"type": "print", "testID": i, "message": msg, "messageType": "print"}
            for i, msg in enumerate(["abcd:0:T", "abcd:0:F", "abcd:0:F", "old:0:F", "prefix abcd:0:F",
                                     "abcd:1:F", "abcd:99:T", "abcd:0:F"])
        ]
        events.extend({"type": "testDone", "testID": i, "result": "success", "skipped": i == 1,
                       "hidden": i == 2} for i in range(7))
        def read():
            return observations("\n".join(map(json.dumps, events)), "abcd", {0, 1, 2})
        self.assertIsNone(read())
        events.append({"type": "done", "success": True})
        self.assertEqual(read(), {0: {"T"}, 1: {"F"}, 2: set()})
        events[-1]["success"] = False
        self.assertIsNone(read())

    def test_probes_skip_lines_with_da_and_missing_files_even_with_branch_counters(self):
        report = "SF:lib/x.dart\nDA:1,1\nDA:2,0\nBRDA:3,0,0,1\nBRDA:4,0,0,0\nend_of_record"
        lines = {"lib/x.dart": {1, 2, 3, 4, 5}, "lib/missing.dart": {1}}
        kinds = {"lib/x.dart": {1: "condition", 2: "condition", 3: "condition", 4: "comparison", 5: "argument"},
                 "lib/missing.dart": {1: "condition"}}
        with contextlib.redirect_stdout(io.StringIO()):
            targets = coverage_summary(lines, report, self.root, kinds)
        self.assertEqual(targets, {"lib/x.dart": {3, 4}})

    def test_frequent_tokens_do_not_spread_one_edit_over_unchanged_lines(self):
        old = [[token, i, "result"] for i in range(1, 151) for token in ["return", "0", ";"]]
        new = old.copy()
        new[151] = ["1", 51, "result"]
        self.assertEqual(dart_edit({"tokens": old}, {"tokens": new}).lines, {51})

    def test_insertion_with_shared_prefix_does_not_charge_the_unchanged_next_line(self):
        def rows(*names):
            return {"tokens": [[token, i, "branch"] for i, name in enumerate(names, 1)
                               for token in ["if", "(", name, ")", "return", ";"]]}
        edit = dart_edit(rows("ready", "done"), rows("ready", "busy", "done"), [(range(0), range(2, 3))])
        self.assertEqual(edit.lines, {2})

    def test_missing_file_has_no_coverage_evidence_even_when_another_basename_matches(self):
        report = "SF:./lib/x.dart\nDA:1,1\nDA:2,0\nSF:lib/other/y.dart\nDA:8,1"
        with contextlib.redirect_stdout(io.StringIO()) as output:
            coverage_summary({"lib/x.dart": {1, 2, 3}, "lib/y.dart": {8}}, report, self.root)
        self.assertIn("1 hit, 1 missed, 2 unmeasured", output.getvalue())
        self.assertIn("lib/y.dart: no line data", output.getvalue())

    def test_branch_counts_stay_separate_from_line_counts_and_unknown_outcomes(self):
        report = """SF:lib/x.dart
DA:1,1
BRDA:1,0,0,0
BRDA:2,0,0,2
BRDA:3,0,0,-
BRDA:3,0,1,0
BRDA:4,0,0,0
BRDA:12,0,0,0
end_of_record
SF:./lib/x.dart
BRDA:4,0,0,1
BRDA:5,0,0,1
BRDA:5,0,1,0
"""
        with contextlib.redirect_stdout(io.StringIO()) as output:
            coverage_summary({"lib/x.dart": {1, 2, 3, 4, 5, 6}}, report, self.root, details=True)
        summary = output.getvalue()
        self.assertIn("1 hit, 0 missed, 5 unmeasured", summary)
        self.assertIn("3 positive, 3 zero, 1 unknown on 5/6 changed lines", summary)
        self.assertIn("lib/x.dart: zero branch counters at 1,3,5", summary)
        self.assertNotIn("100%", summary)

    def test_absent_branch_counters_leave_decision_coverage_unknown(self):
        report = "SF:lib/x.dart\nDA:5,2\nBRDA:9,0,0,0\nend_of_record"
        with contextlib.redirect_stdout(io.StringIO()) as output:
            coverage_summary({"lib/x.dart": {5}}, report, self.root)
        self.assertIn("Outcomes unknown", output.getvalue())
        self.assertNotIn("zero branch counters at", output.getvalue())

    def test_detailed_coverage_distinguishes_syntax_from_results_without_guessing_hits(self):
        new = {"tokens": [["import", 1, "directive"], ["if", 2, "branch"], ["throw", 3, "failure"],
                          ["return", 4, "result"], ["}", 5, "syntax"]]}
        edit = dart_edit({"tokens": []}, new)
        report = "SF:lib/x.dart\nDA:2,1\nDA:4,0\nend_of_record\nDA:3,1"
        with contextlib.redirect_stdout(io.StringIO()) as output:
            coverage_summary({"lib/x.dart": edit.lines}, report, self.root, {"lib/x.dart": edit.kinds}, details=True)
        self.assertIn("1 hit, 1 missed, 3 unmeasured", output.getvalue())
        self.assertIn("1 missed (lines: 4)", output.getvalue())
        self.assertIn("delimiters 5 | directive 1 | failure 3", output.getvalue())

    def test_edit_inside_multiline_literal_still_requires_review(self):
        a = {"tokens": [['"before"', 1, "result"]]}
        b = {"tokens": [['"after"', 1, "result"]]}
        edit = dart_edit(a, b, [(range(2, 3), range(2, 3))])
        self.assertTrue(edit.roles)
        self.assertFalse(edit.lines)

    def test_one_task_combines_mirror_index_and_changed_direct_imports_without_duplicates(self):
        index = Index()
        files = ["test/x_test.dart", "test/related_test.dart", "test/focused_test.dart", "test/other_test.dart"]
        for path in [*files, "lib/x.dart"]:
            self.create(path)
        for key, path in [("x", files[2]), ("other", files[3])]:
            index.tasks[key] = f"| {key} | code | [check](../../../{path}) | guide |"
            index.tables[key] = "docs/implemente/index/topic.md"
        analysis = Analysis(sources={"lib/x.dart": {"x", "other"}})
        parsed = {p: {"imports": ["../lib/x.dart"], "tokens": []} for p in files[:2]}
        parsed.update({"lib/x.dart": {"tokens": [["x", 1, "result"]]}, "base:lib/x.dart": {"tokens": []}})
        with patch("tool.ci.related_checks.parse_dart", return_value=parsed):
            analysis.compare(self.root, object(), set(files[:2]))
        analysis.edits["lib/x.dart"] = Edit({"result"}, {1})
        plan = analysis.plan(self.root, index, "x")
        self.assertEqual(plan.tasks, {"x"})
        self.assertEqual(plan.details, ["  lib/x.dart [result]"])
        self.assertEqual(plan.flutter, set(files[:3]))
        self.assertEqual(plan.lines, {"lib/x.dart": {1}})
        with self.assertRaises(ValueError):
            analysis.plan(self.root, index, "missing")

    def test_no_automatic_live_installer_or_arbitrary_markdown_commands(self):
        plan = Plan()
        excluded = {"test/integration/hub_test.dart", "test/foo_live_test.dart",
                    "tool/updater/test_install.py", "tool/run.sh", "test/other;cmd_test.dart"}
        for path in excluded | {"tool/tests/test_one.py"}:
            self.create(path)
            plan.add(self.root, path)
        self.assertEqual(plan.manual, excluded)
        self.assertEqual(plan.python, {"tool/tests/test_one.py"})
        self.assertFalse(plan.flutter)

    def test_flutter_failure_skip_or_incomplete_stream_is_not_a_pass(self):
        done = json.dumps({"type": "done", "success": True})
        passed = json.dumps({"type": "testDone", "result": "success"})
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertTrue(flutter_results(passed + "\n" + done))
            self.assertFalse(flutter_results(passed))
            for flag in ("hidden", "skipped"):
                skipped = json.dumps({"type": "testDone", "result": "success", flag: True})
                self.assertFalse(flutter_results(skipped + "\n" + done))
            self.assertFalse(flutter_results(passed + '\n{"type":"done","success":false}'))

    def test_coverage_uses_only_measured_changed_lines_and_merges_duplicate_records(self):
        report = "SF:lib\\x.dart\nDA:1,0\nDA:2,0\nDA:3,3\nSF:lib/x.dart\nDA:1,2\nSF:lib/y.dart\nDA:4,1"
        with contextlib.redirect_stdout(io.StringIO()) as output:
            coverage_summary({"lib/x.dart": {1, 2, 4}}, report, self.root)
        self.assertIn("1 hit, 1 missed, 1 unmeasured", output.getvalue())
        self.assertIn("first: 2", output.getvalue())
