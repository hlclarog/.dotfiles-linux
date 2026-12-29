#!/usr/bin/env bash
# Exercise the manual Pi model migration only against disposable HOME directories.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
export UPGRADE_SCRIPT="$ROOT/scripts/upgrade-pi-models"
PYTHONDONTWRITEBYTECODE=1 python3 - <<'PY'
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import unittest

SCRIPT = Path(os.environ["UPGRADE_SCRIPT"])
MIGRATIONS = {
    "claude-bridge/claude-opus-5": "claude-bridge/claude-opus-5-6",
    "claude-bridge/claude-opus-5-5": "claude-bridge/claude-opus-5-6",
    "claude-bridge/claude-sonnet-5": "claude-bridge/claude-sonnet-5-6",
    "claude-bridge/claude-sonnet-5-5": "claude-bridge/claude-sonnet-5-6",
    "claude-bridge/claude-fable-5": "claude-bridge/claude-fable-5-2",
    "claude-bridge/claude-fable-5-1": "claude-bridge/claude-fable-5-2",
    "openai-codex/gpt-6-sol": "openai-codex/gpt-6.2-sol",
    "openai-codex/gpt-6.1-sol": "openai-codex/gpt-6.2-sol",
    "openai-codex/gpt-6-astra": "openai-codex/gpt-6.3-astra",
    "openai-codex/gpt-6.2-astra": "openai-codex/gpt-6.3-astra",
}
OLD, NEW = "claude-bridge/claude-opus-5", "claude-bridge/claude-opus-5-6"
UNTOUCHED = ("claude-bridge/claude-haiku-4-5", "claude-bridge/claude-sonnet-5-preview",
             "claude-bridge/claude-mythos-5-2", "openai-codex/gpt-6-luna",
             "openai-codex/gpt-6.1-terra", "openai-codex/gpt-5.6-sol")


class UpgradeTests(unittest.TestCase):
    def setUp(self):
        self.sandbox = tempfile.TemporaryDirectory(prefix="pi-models-upgrade-test-")
        self.addCleanup(self.sandbox.cleanup)
        self.root = Path(self.sandbox.name)
        self.home = self.root / "home"
        self.home.mkdir()
        self.target = self.home / ".pi/gentle-ai/profiles.json"

    def run_upgrade(self, *args):
        return subprocess.run(
            ["python3", str(SCRIPT), *args], cwd=self.root,
            env={**os.environ, "HOME": str(self.home), "PYTHONDONTWRITEBYTECODE": "1"},
            text=True, capture_output=True,
        )

    def registry(self, **overrides):
        return {"kind": "gentle-pi.agent_model_profiles", "version": 1,
                "profiles": {}, "active": "current", **overrides}

    def seed(self, registry):
        self.target.parent.mkdir(parents=True, exist_ok=True)
        self.target.write_bytes((json.dumps(registry, indent=2) + "\n").encode())
        return self.target.read_bytes()

    def backups(self):
        return list(self.target.parent.glob("profiles.json.backup-*"))

    def assert_no_leak(self, result):
        output = result.stdout + result.stderr
        for secret in (*MIGRATIONS, *MIGRATIONS.values(), "private-registry-value"):
            self.assertNotIn(secret, output)

    def test_all_49_exact_references_change_and_everything_else_survives(self):
        profiles = {}
        for name, count in (("current", 22), ("claude-full", 22), ("claude-full.autogen", 5)):
            profiles[name] = {
                f"role-{index}": {"model": OLD, "thinking": "max", "extra": [1, True]}
                for index in range(count)
            }
            profiles[name]["other-provider"] = {"model": "anthropic/claude-opus-5", "thinking": "low"}
            profiles[name]["similar-suffix"] = {"model": OLD + "-preview", "thinking": "off"}
        profiles["open-ai-full.autogen"] = {"orchestrator": {"model": "openai-codex/gpt-5", "thinking": "high"}}
        original = self.registry(profiles=profiles, active="claude-full.autogen",
                                 credential="private-registry-value", unrelated={"nested": [3, 2]})
        before = self.seed(original)
        result = self.run_upgrade()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("49", result.stdout)
        self.assert_no_leak(result)
        expected = json.loads(before)
        for profile in expected["profiles"].values():
            for role in profile.values():
                if role.get("model") == OLD:
                    role["model"] = NEW
        self.assertEqual(json.loads(self.target.read_bytes()), expected)
        self.assertEqual(stat.S_IMODE(self.target.stat().st_mode), 0o600)
        backups = self.backups()
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_bytes(), before)
        self.assertEqual(stat.S_IMODE(backups[0].stat().st_mode), 0o600)

        inode = self.target.stat().st_ino
        updated = self.target.read_bytes()
        again = self.run_upgrade()
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertIn("0", again.stdout)
        self.assertEqual((self.target.stat().st_ino, self.target.read_bytes()), (inode, updated))
        self.assertEqual(self.backups(), backups)
        self.assert_no_leak(again)

    def test_every_migration_changes_only_exact_references_across_profiles(self):
        # Three roles per superseded id, split across two profiles, plus ids
        # that must survive untouched (current, older, unrelated or similar).
        profiles = {"claude-medium": {}, "codex-high": {}}
        for index, old in enumerate(MIGRATIONS):
            for copy in range(3):
                name = "claude-medium" if copy < 2 else "codex-high"
                profiles[name][f"role-{index}-{copy}"] = {"model": old, "thinking": "high"}
        for index, model in enumerate(UNTOUCHED):
            profiles["codex-high"][f"keep-{index}"] = {"model": model, "thinking": "medium"}
        before = self.seed(self.registry(profiles=profiles, active="claude-medium"))
        result = self.run_upgrade()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"Updated {3 * len(MIGRATIONS)} model references", result.stdout)
        self.assert_no_leak(result)
        expected = json.loads(before)
        for profile in expected["profiles"].values():
            for role in profile.values():
                role["model"] = MIGRATIONS.get(role["model"], role["model"])
        self.assertEqual(json.loads(self.target.read_bytes()), expected)
        self.assertEqual(len(self.backups()), 1)

        again = self.run_upgrade()
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertIn("0", again.stdout)
        self.assertEqual(json.loads(self.target.read_bytes()), expected)
        self.assertEqual(len(self.backups()), 1)

    def test_no_old_reference_is_no_op_without_backup_or_reformat(self):
        before = self.seed(self.registry(profiles={"current": {"role": {
            "model": NEW, "thinking": "high"}}}))
        inode = self.target.stat().st_ino
        result = self.run_upgrade()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("0", result.stdout)
        self.assertEqual((self.target.stat().st_ino, self.target.read_bytes()), (inode, before))
        self.assertEqual(self.backups(), [])
        self.assert_no_leak(result)

    def test_cli_is_executable(self):
        self.assertTrue(SCRIPT.stat().st_mode & stat.S_IXUSR)

    def test_missing_registry_refused_without_creating_it(self):
        result = self.run_upgrade()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.target.exists())
        self.assert_no_leak(result)

    def test_if_present_skips_a_missing_registry_without_creating_it(self):
        result = self.run_upgrade("--if-present")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "No Pi profile registry; nothing to upgrade.\n")
        self.assertEqual(result.stderr, "")
        self.assertFalse(self.target.parent.exists())

    def test_if_present_upgrades_an_existing_registry(self):
        before = self.seed(self.registry(profiles={"current": {
            "role": {"model": OLD, "thinking": "max"}}}))
        result = self.run_upgrade("--if-present")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Updated 1 model references", result.stdout)
        self.assertEqual(json.loads(self.target.read_bytes())["profiles"]["current"]["role"]["model"], NEW)
        self.assertEqual([b.read_bytes() for b in self.backups()], [before])

    def test_if_present_still_refuses_a_malformed_registry(self):
        self.target.parent.mkdir(parents=True)
        self.target.write_bytes(b"{broken")
        result = self.run_upgrade("--if-present")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Upgrade refused", result.stderr)
        self.assertEqual(self.target.read_bytes(), b"{broken")
        self.assertEqual(self.backups(), [])

    def test_malformed_or_unsupported_registry_refused_without_backup(self):
        self.target.parent.mkdir(parents=True)
        invalid = [b"{broken", b'{"kind":"gentle-pi.agent_model_profiles","kind":"bad","version":1,"profiles":{},"active":"current"}',
                   b'{"kind":"gentle-pi.agent_model_profiles","version":1,"profiles":{},"active":"current","other":1e400}',
                   b'{"kind":"gentle-pi.agent_model_profiles","version":1,"profiles":{},"active":"current","other":NaN}',
                   json.dumps(self.registry(version=2)).encode(),
                   json.dumps(self.registry(version=True)).encode(),
                   json.dumps(self.registry(kind="wrong")).encode(),
                   json.dumps(self.registry(active=None)).encode(),
                   json.dumps(self.registry(profiles=[])).encode(),
                   json.dumps(self.registry(profiles={"current": []})).encode(),
                   json.dumps(self.registry(profiles={"current": {"role": "invalid"}})).encode(),
                   json.dumps(self.registry(profiles={"current": {"role": {"model": 5}}})).encode()]
        for before in invalid:
            with self.subTest(before=before[:70]):
                self.target.write_bytes(before)
                result = self.run_upgrade()
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(self.target.read_bytes(), before)
                self.assertEqual(self.backups(), [])
                self.assert_no_leak(result)

    def test_symlink_registry_refused_and_link_destination_untouched(self):
        self.target.parent.mkdir(parents=True)
        destination = self.root / "unrelated.json"
        before = (json.dumps(self.registry(profiles={"current": {
            "role": {"model": OLD, "thinking": "max"}}})) + "\n").encode()
        destination.write_bytes(before)
        self.target.symlink_to(destination)
        result = self.run_upgrade()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.target.is_symlink())
        self.assertEqual(destination.read_bytes(), before)
        self.assertEqual(self.backups(), [])
        self.assert_no_leak(result)

    def test_reject_every_argument_before_touching_registry(self):
        before = self.seed(self.registry(profiles={"current": {
            "role": {"model": OLD, "thinking": "max"}}}))
        for args in (("--help",), ("--force",), (str(self.root / "other"),), ("--",),
                     ("--if-present", "--if-present"), ("--if-present", "--force")):
            with self.subTest(args=args):
                result = self.run_upgrade(*args)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(self.target.read_bytes(), before)
                self.assertEqual(self.backups(), [])
                self.assert_no_leak(result)


    def test_if_present_refuses_an_unreadable_registry_directory(self):
        self.seed(self.registry(profiles={"current": {"role": {"model": OLD, "thinking": "max"}}}))
        self.target.parent.chmod(0)
        self.addCleanup(self.target.parent.chmod, 0o700)
        if os.access(self.target.parent, os.R_OK | os.X_OK):
            self.skipTest("running with privileges that bypass directory permissions")
        result = self.run_upgrade("--if-present")
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("Upgrade refused", result.stderr)

    def test_script_table_matches_spec_and_targets_are_final(self):
        import ast
        tree = ast.parse(SCRIPT.read_text())
        node = next(n for n in tree.body if isinstance(n, ast.Assign)
                    and any(getattr(t, "id", None) == "MIGRATIONS" for t in n.targets))
        keys = [ast.literal_eval(k) for k in node.value.keys]
        self.assertEqual(len(keys), len(set(keys)))
        self.assertEqual(ast.literal_eval(node.value), MIGRATIONS)
        self.assertFalse(set(MIGRATIONS.values()) & set(MIGRATIONS))

    def test_if_present_still_refuses_symlinks_including_dangling(self):
        self.target.parent.mkdir(parents=True)
        destination, missing = self.root / "unrelated.json", self.root / "missing.json"
        before = (json.dumps(self.registry(profiles={"current": {
            "role": {"model": OLD, "thinking": "max"}}})) + "\n").encode()
        destination.write_bytes(before)
        for link_to in (destination, missing):
            with self.subTest(link_to=link_to.name):
                self.target.symlink_to(link_to)
                result = self.run_upgrade("--if-present")
                self.assertEqual((result.returncode, result.stdout), (1, ""))
                self.assertIn("Upgrade refused", result.stderr)
                self.assertTrue(self.target.is_symlink())
                self.assertEqual(destination.read_bytes(), before)
                self.assertFalse(missing.exists())
                self.assertEqual(self.backups(), [])
                self.target.unlink()

    def test_rejected_arguments_exit_2_with_usage_even_without_registry(self):
        for args in (("--if-present", "--force"), ("--force",), ("--if-present", "--if-present"),
                     ("--if-present=1",), ("",), ("--", "--if-present")):
            with self.subTest(args=args):
                result = self.run_upgrade(*args)
                self.assertEqual((result.returncode, result.stdout), (2, ""))
                self.assertEqual(result.stderr, "Usage: upgrade-pi-models [--if-present]\n")
                self.assertFalse(self.target.parent.exists())

    def test_without_flag_missing_registry_is_refused_with_exit_1(self):
        result = self.run_upgrade()
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertEqual(result.stderr, "Upgrade refused: Registry is missing, unreadable or malformed; inspect it manually.\n")
        self.assertFalse(self.target.parent.exists())

    def test_repository_profile_snapshots_hold_no_superseded_id(self):
        config = SCRIPT.parent.parent / "config/pi"
        def strings(node):
            if isinstance(node, dict):
                for value in node.values(): yield from strings(value)
            elif isinstance(node, list):
                for value in node: yield from strings(value)
            elif isinstance(node, str):
                yield node
        for path in [*sorted(config.glob("*.json")), config / "agent/subagents.json"]:
            with self.subTest(path=path.name):
                self.assertFalse(set(strings(json.loads(path.read_text()))) & set(MIGRATIONS))
        settings = json.loads((config / "agent/settings.json").read_text())
        self.assertNotIn(f"{settings['defaultProvider']}/{settings['defaultModel']}", MIGRATIONS)

unittest.main(verbosity=2)
PY
