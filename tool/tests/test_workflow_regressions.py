from pathlib import Path
import unittest

import yaml

from tool.ci.validate_ci_configuration import collect_unittest_modules, validate_configuration

ROOT = Path(__file__).resolve().parents[2]


def workflow(name):
    return yaml.safe_load((ROOT / ".github/workflows" / name).read_text(encoding="utf-8"))


class WorkflowRegressionTests(unittest.TestCase):
    def test_release_prepares_in_parallel_and_requires_both_gates(self):
        jobs = workflow('release.yml')['jobs']
        for name in ('quality', 'build'):
            self.assertEqual(jobs[name]['needs'], 'prepare')
            self.assertNotIn('concurrency', jobs[name])
            self.assertEqual(jobs[name]['steps'][0]['with']['ref'], '${{ needs.prepare.outputs.commit }}')
        publish = jobs['publish']
        self.assertEqual(set(publish['needs']), {'prepare', 'quality', 'build'})
        self.assertNotIn('if', publish)  # default success() rejects a failed prerequisite
        self.assertFalse(any('flutter' in step.get('uses', '') or
                             'build_installer.py' in step.get('run', '') for step in publish['steps']))
        names = [step['name'] for step in publish['steps']]
        for gate in ('Require matching tested and built source', 'Verify prepared installer digest',
                     'Reject stale preparation before publication', 'Require coordinated persona-v2 acceptance'):
            self.assertLess(names.index(gate), names.index('Commit version bump'))
        download = next(step for step in publish['steps'] if 'download-artifact@' in step.get('uses', ''))
        self.assertEqual(download['with']['name'], 'prepared-installer-${{ github.run_id }}-${{ github.run_attempt }}')

    def test_release_keeps_bundle_and_native_validation_before_artifact_handoff(self):
        steps = workflow('release.yml')['jobs']['build']['steps']
        names = [step['name'] for step in steps]
        for gate in ('Verify installed bundle startup and data access probes', 'Validate generated installer',
                     'Test native updater contracts', 'Check dependency and SDK generated files'):
            self.assertLess(names.index(gate), names.index('Preserve prepared installer'))
        upload = steps[names.index('Preserve prepared installer')]
        self.assertNotIn('if', upload)
        self.assertEqual(upload['with']['if-no-files-found'], 'error')
        tag_check = steps[names.index('Verify existing release tag source')]
        self.assertEqual(tag_check['if'], '${{ !inputs.dry_run }}')

    def test_release_ci_and_preflight_use_same_flutter_version(self):
        versions = []
        for name in ('release.yml', 'release-preflight.yml', 'flutter_ci.yml'):
            for job in workflow(name)['jobs'].values():
                for step in job.get('steps', []):
                    if 'flutter-action@' in step.get('uses', ''):
                        versions.append(step['with'].get('flutter-version'))
        self.assertEqual(set(versions), {'3.50.4'})

    def test_flutter_analysis_checks_the_index_before_installing_flutter(self):
        steps = workflow("flutter_ci.yml")["jobs"]["analyze"]["steps"]
        setup = next(i for i, step in enumerate(steps)
                     if step.get("uses", "").startswith("subosito/flutter-action@"))
        commands = [step.get("run", "") for step in steps[:setup]
                    if not step.get("continue-on-error") and "if" not in step]
        self.assertIn("tool.tests.test_implementation_index",
                      collect_unittest_modules("\n".join(commands)))
        self.assertIn("python3 tool/ci/check_implementation_index.py",
                      "\n".join(commands).splitlines())
        self.assertIn("tool.tests.test_documentation_impact",
                      collect_unittest_modules("\n".join(commands)))
        installed = next(i for i, step in enumerate(steps) if "flutter pub get" in step.get("run", ""))
        self.assertIn("tool.tests.test_related_checks", collect_unittest_modules(
            "\n".join(step.get("run", "") for step in steps[installed + 1:]
                      if not step.get("continue-on-error") and "if" not in step)))
        review = next(step for step in steps[installed + 1:] if "check_documentation_impact" in step.get("run", ""))
        self.assertIn("--semantic", review["run"])
        self.assertIn("github.event.pull_request.base.sha", review["env"]["BASE"])
        self.assertIn("github.event.before", review["env"]["BASE"])
        self.assertIn('--base "$BASE"', review["run"])
        self.assertFalse(review.get("continue-on-error"))
        self.assertEqual(steps[0]["with"]["fetch-depth"], 0)

    def test_linux_flutter_jobs_prepare_native_window_and_odbc_dependencies(self):
        required = {"pkg-config", "libgtk-3-dev", "libx11-dev", "libxi-dev", "unixodbc-dev"}
        for filename in ("flutter_ci.yml", "transport-benchmark.yml"):
            for name, job in workflow(filename)["jobs"].items():
                if not job["runs-on"].startswith("ubuntu-"):
                    continue
                steps = job["steps"]
                get = next((i for i, step in enumerate(steps) if "flutter pub get" in step.get("run", "")), None)
                if get is None:
                    continue
                with self.subTest(workflow=filename, job=name):
                    packages = set()
                    for step in steps[:get]:
                        command = step.get("run", "")
                        if "apt-get install" in command:
                            packages.update(command.split("apt-get install", 1)[1].split())
                    self.assertFalse(required - packages, f"Missing native dependencies: {sorted(required - packages)}")

    def test_flutter_shards_cover_the_suite_and_keep_the_required_check(self):
        jobs = workflow("flutter_ci.yml")["jobs"]
        shards = jobs["test-shard"]
        indices = shards["strategy"]["matrix"]["shard"]
        self.assertEqual(indices, list(range(len(indices))))
        self.assertGreater(len(indices), 1)
        self.assertFalse(shards["strategy"]["fail-fast"])
        command = next(step["run"] for step in shards["steps"] if step["name"] == "Test")
        from tool.ci.run_flutter_shard import shard_command
        self.assertIn("python3 tool/ci/run_flutter_shard.py", command)
        files = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT / "test").rglob("*_test.dart") if p.is_file())
        covered = []
        for index in indices:
            args = shard_command(ROOT, len(indices), index)
            self.assertEqual(args[:5], ["flutter", "test", "--no-pub", "--exclude-tags", "live || slow || perf"])
            self.assertTrue(args[5:])
            covered.extend(args[5:])
        self.assertEqual(sorted(covered), files)
        with self.assertRaises(ValueError):
            shard_command(ROOT, len(indices), len(indices))
        self.assertIn("--total-shards=${{ strategy.job-total }}", command)
        self.assertIn("--shard-index=${{ matrix.shard }}", command)
        self.assertEqual(jobs["test"]["needs"], "test-shard")
        self.assertEqual(jobs["test"]["if"], "always()")
        self.assertIn('test "${{ needs.test-shard.result }}" = success', jobs["test"]["steps"][0]["run"])

    def test_expensive_benchmark_runs_only_in_a_separate_manual_workflow(self):
        ci = workflow('flutter_ci.yml')
        benchmark = workflow('transport-benchmark.yml')
        # PyYAML's YAML 1.1 loader reads the unquoted GitHub key `on` as True.
        self.assertEqual(set(benchmark[True]), {'workflow_dispatch'})
        self.assertNotIn('transport-benchmark', ci['jobs'])
        self.assertNotEqual(benchmark['concurrency']['group'], ci['concurrency']['group'])
        commands = [step.get('run', '') for job in ci['jobs'].values()
                    for step in job.get('steps', [])]
        self.assertFalse(any('prepare_transport_comparison.py' in command or
                             'run_benchmark_suite.py' in command for command in commands))

    def test_transport_benchmark_uses_locked_baseline_and_requires_comparison_success(self):
        steps = workflow('transport-benchmark.yml')['jobs']['transport-benchmark']['steps']
        comparison = next(step for step in steps if step.get('id') == 'transport-comparison')
        self.assertNotIn('--hosted-baseline-revision', comparison['run'])
        suite = next(step for step in steps if step['name'] == 'Run transport benchmark suite')
        self.assertIn("steps.transport-comparison.outcome == 'success'", suite['if'])
        artifacts = next(step for step in steps if step['name'] == 'Upload benchmark artifacts')
        self.assertEqual(artifacts['if'], 'always()')

    def test_feed_publication_does_not_install_unused_flutter_dependencies(self):
        steps = workflow("update-appcast.yml")["jobs"]["update-appcast"]["steps"]
        self.assertFalse(any("flutter-action" in step.get("uses", "") or
                             "flutter pub get" in step.get("run", "") for step in steps))

    def test_ci_workflows_do_not_duplicate_lint_or_unit_test_modules(self):
        sources = [(ROOT / ".github/workflows" / name).read_text(encoding="utf-8")
                   for name in ("flutter_ci.yml", "workflow-sanity.yml")]
        modules = [set(collect_unittest_modules(source)) for source in sources]
        self.assertFalse(modules[0] & modules[1])
        self.assertIn("tool.release.test_publish_release", modules[0])
        self.assertIn("tool.tests.test_validate_ci_configuration", modules[1])
        self.assertEqual(sum(source.count("go install github.com/rhysd/actionlint/") for source in sources), 1)
        self.assertEqual(sum(source.count("node --test tool/ci/test_scheduled_workflow_alert.cjs") for source in sources), 1)

    def test_feed_tests_run_signing_suite_once_and_reject_failures_and_skips(self):
        for name in ("update-appcast.yml", "validate-appcast.yml"):
            with self.subTest(workflow=name):
                commands = [step.get("run", "") for job in workflow(name)["jobs"].values()
                            for step in job.get("steps", [])]
                self.assertEqual(sum(command.count("tool.appcast.test_appcast_signing") for command in commands), 1)
                tests = next(command for command in commands if "tool.appcast.test_appcast_signing" in command)
                self.assertIn("set -euo pipefail", tests)
                self.assertIn("tee", tests)
                self.assertIn("grep -q 'skipped='", tests)
                self.assertIn("exit 1", tests)

    def test_payload_binding_regressions_run_on_windows_without_skip_acceptance(self):
        job = workflow("flutter_ci.yml")["jobs"]["iss-syntax"]
        self.assertEqual(job["runs-on"], "windows-2022")
        step = next(step for step in job["steps"] if step["name"] == "Validate isolated installer payload bindings")
        for module in ("tool.updater.test_lifecycle_payload", "tool.updater.test_isolated_lifecycle_paths",
                       "tool.updater.test_isolated_windows_lifecycle", "tool.updater.test_isolated_windows_fixture"):
            self.assertIn(module, step["run"])
        self.assertIn("skipped=", step["run"])
        self.assertIn("$LASTEXITCODE -ne 0", step["run"])

    def test_all_workflow_unittest_modules_are_available(self):
        self.assertEqual(validate_configuration(ROOT), [])

    def test_simulation_skips_every_publication_step(self):
        steps = workflow("release.yml")["jobs"]["publish"]["steps"]
        publication_steps = [step for step in steps if step["name"] in
                             {"Commit version bump", "Generate signed updater manifest", "Verify manifest and publish release"}]
        self.assertEqual(len(publication_steps), 3)
        for step in publication_steps:
            with self.subTest(step=step["name"]):
                self.assertEqual(step["if"], "${{ !inputs.dry_run }}")
        self.assertEqual(workflow("release.yml")["jobs"]["publish-appcast"]["if"], "${{ !inputs.dry_run }}")

    def test_native_contract_tests_fail_if_no_tests_are_registered(self):
        for name in ("release.yml", "flutter_ci.yml"):
            jobs = workflow(name)["jobs"]
            commands = [step["run"] for job in jobs.values() for step in job.get("steps", [])
                        if "ctest " in step.get("run", "")]
            self.assertTrue(commands, name)
            for command in commands:
                with self.subTest(workflow=name):
                    self.assertIn("--no-tests=error", command)
                    self.assertIn("--output-junit", command)

    def test_main_mutations_are_queued_in_the_same_group(self):
        for name, job in (("release.yml", "publish"), ("update-appcast.yml", "update-appcast")):
            with self.subTest(workflow=name):
                concurrency = workflow(name)["jobs"][job]["concurrency"]
                self.assertEqual(concurrency["group"], "plug-main-mutation")
                self.assertEqual(concurrency["queue"], "max")
                self.assertFalse(concurrency["cancel-in-progress"])

    def test_windows_debug_bundle_prepares_native_engine_once(self):
        steps = workflow("flutter_ci.yml")["jobs"]["windows-helper-smoke"]["steps"]
        preparations = [step for step in steps if "prepare_package_native.py --github-env" in step.get("run", "")]
        self.assertEqual(len(preparations), 1)

    def test_release_retries_preserve_rollout_and_validate_the_effective_percentage(self):
        caller = workflow("release.yml")["jobs"]["publish-appcast"]
        self.assertTrue(caller["with"]["preserve_existing_rollout"])
        job = workflow("update-appcast.yml")["jobs"]["update-appcast"]
        self.assertEqual(job["outputs"]["rollout_percentage"], "${{ steps.appcast.outputs.rollout_percentage }}")
        update = next(step for step in job["steps"] if step["name"] == "Update appcast.xml")
        self.assertIn("--preserve-existing-rollout", update["run"])
        self.assertEqual(update["env"]["PRESERVE_EXISTING_ROLLOUT"], "${{ inputs.preserve_existing_rollout }}")
        validate = next(step for step in job["steps"] if step["name"] == "Validate appcast.xml")
        self.assertIn('steps.appcast.outputs.rollout_percentage', validate["run"])

    def test_alerts_use_tested_logic_and_serialize_issue_updates(self):
        alert = workflow("scheduled-workflow-alert.yml")
        self.assertEqual(alert["concurrency"]["queue"], "max")
        self.assertFalse(alert["concurrency"]["cancel-in-progress"])
        script = alert["jobs"]["alert-on-consecutive-failures"]["steps"][-1]["with"]["script"]
        self.assertIn("./tool/ci/scheduled_workflow_alert.cjs", script)

    def test_python_shell_can_import_manifest_verification_from_the_workspace(self):
        steps = workflow("windows-installation-validation.yml")["jobs"]["installation"]["steps"]
        verification = next(step for step in steps if "from tool.updater.manifest import verify" in step.get("run", ""))
        self.assertEqual(verification["env"]["PYTHONPATH"], "${{ github.workspace }}")


if __name__ == "__main__":
    unittest.main()
