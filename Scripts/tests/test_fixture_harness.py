"""Fast regressions for CI-only helpers; no Docker, Xcode or network required."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("simulator", SCRIPTS / "select-ios-simulator.py")
simulator = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(simulator)


def iphone(name, udid, available=True):
    return {"name": name, "udid": udid, "isAvailable": available}


class SimulatorSelectionTests(unittest.TestCase):
    def test_newest_ios_only_then_preferred_device(self):
        inventory = {"devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-26-1": [iphone("iPhone 17 Pro", "old")],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-10": [
                iphone("iPhone 16", "sixteen"),
                iphone("iPhone 17", "seventeen"),
                iphone("iPhone 17 Pro", "unavailable", False),
                iphone("iPad", "tablet"),
            ],
            "com.apple.CoreSimulator.SimRuntime.watchOS-99-0": [
                iphone("iPhone 17 Pro", "invalid-platform"),
            ],
        }}
        runtime, selected = simulator.choose_device(inventory)
        self.assertTrue(runtime.endswith("26-10"))
        self.assertEqual(selected["udid"], "seventeen")

    def test_duplicate_device_names_are_deterministic(self):
        inventory = {"devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-26-1": [
                iphone("iPhone 17", "b"), iphone("iPhone 17", "a")
            ]
        }}
        self.assertEqual(simulator.choose_device(inventory)[1]["udid"], "a")

    def test_empty_inventory_is_not_accepted(self):
        self.assertIsNone(simulator.choose_device({"devices": {}}))

    def test_create_tries_compatible_model_after_newer_model_is_rejected(self):
        inventory = {
            "runtimes": [{
                "identifier": "com.apple.CoreSimulator.SimRuntime.iOS-18-0",
                "isAvailable": True, "platform": "iOS",
            }],
            "devicetypes": [
                {"identifier": "new-type", "name": "iPhone 17 Pro", "productFamily": "iPhone"},
                {"identifier": "old-type", "name": "iPhone 16", "productFamily": "iPhone"},
            ],
        }
        failed = subprocess.CompletedProcess([], 1, "", "Unsupported")
        success = subprocess.CompletedProcess([], 0, "created\n", "")
        with patch.object(simulator.subprocess, "run", side_effect=[failed, success]) as run:
            runtime, device = simulator.create_device(inventory)
        self.assertEqual(device, {"name": "iPhone 16", "udid": "created"})
        self.assertTrue(runtime.endswith("18-0"))
        self.assertEqual([call.args[0][-2] for call in run.call_args_list], ["new-type", "old-type"])

    def test_cli_reports_failure_without_creating_local_devices(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "xcrun"
            fake.write_text("#!/bin/sh\nprintf '%s\\n' '{\"devices\":{}}'\n")
            fake.chmod(0o755)
            result = subprocess.run(
                [sys.executable, str(SCRIPTS / "select-ios-simulator.py")],
                env={**os.environ, "PATH": f"{tmp}:{os.environ['PATH']}"},
                capture_output=True, text=True,
            )
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("No available iPhone simulator", result.stderr)


    def test_make_uses_selector_for_real_test_entry_point(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            fake_simctl = folder / "xcrun"
            fake_simctl.write_text(
                "#!/bin/sh\ncat " + str(folder / "inventory.json") + "\n"
            )
            fake_simctl.chmod(0o755)
            (folder / "inventory.json").write_text(json.dumps({"devices": {
                "com.apple.CoreSimulator.SimRuntime.iOS-26-1": [iphone("iPhone 17", "fixture-id")]
            }}))
            build = folder / "xcodebuild"
            build.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\n')
            build.chmod(0o755)
            env = {**os.environ, "PATH": f"{tmp}:{os.environ['PATH']}"}
            for variables, expected in [([], "fixture-id"), (["SIMULATOR_ID=explicit-id"], "explicit-id")]:
                with self.subTest(variables=variables):
                    result = subprocess.run(
                        ["make", "test-ios", "SIMULATOR_NAME=", "SIMULATOR_ID=", *variables],
                        cwd=SCRIPTS.parent, env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    args = result.stdout.splitlines()
                    self.assertEqual(args[args.index("-destination") + 1], "id=" + expected)
                    self.assertEqual(args[args.index("-derivedDataPath") + 1], str(SCRIPTS.parent / ".derivedData"))
                    self.assertIn("test", args)


class PostgresReadinessTests(unittest.TestCase):
    def setUp(self):
        self.sandbox = tempfile.TemporaryDirectory()
        self.addCleanup(self.sandbox.cleanup)
        self.root = Path(self.sandbox.name)
        # A socket-only readiness check would immediately succeed during
        # image initialization. TCP is unavailable until the final postmaster.
        fake_docker = self.root / "docker"
        fake_docker.write_text("""#!/bin/sh
echo "$*" >> "$CALLS"
case "$1" in
  run|rm) exit 0 ;;
  port) echo '127.0.0.1:54321'; exit 0 ;;
  exec)
    case " $* " in
      *' -h 127.0.0.1 -p 5432 '*) ;;
      *) exit 0 ;;
    esac
    count=$(grep -c '^exec ' "$CALLS")
    [ "$count" -ge "$READY_AFTER" ]
    exit $?
    ;;
  *) exit 97 ;;
esac
""")
        fake_docker.chmod(0o755)
        for name, source in [("sleep", "#!/bin/sh\nexit 0\n"), ("npm", '#!/bin/sh\necho "npm $*" >> "$CALLS"\nexit 93\n')]:
            path = self.root / name
            path.write_text(source)
            path.chmod(0o755)
        self.env = {
            **os.environ,
            "PATH": f"{self.root}:{os.environ['PATH']}",
            "CALLS": str(self.root / "calls"),
            "READY_AFTER": "3",
            "TMPDIR": str(self.root),
        }

    def calls(self):
        return (self.root / "calls").read_text().splitlines()

    def run_helper(self, *args):
        return subprocess.run(
            [str(SCRIPTS / "wait-for-test-postgres.sh"), *args],
            env=self.env, capture_output=True, text=True,
        )

    def test_waits_for_tcp_ready_instead_of_socket(self):
        result = self.run_helper("fixture", "messenger", "3")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(self.calls()), 3)
        for call in self.calls():
            self.assertEqual(call, "exec fixture pg_isready -h 127.0.0.1 -p 5432 -U postgres -d messenger -t 1")

    def test_timeout_fails_closed(self):
        self.env["READY_AFTER"] = "10"
        result = self.run_helper("fixture", "messenger", "2")
        self.assertEqual(result.returncode, 1)
        self.assertIn("did not become TCP-ready", result.stderr)
        self.assertEqual(len(self.calls()), 2)

    def test_invalid_arguments_do_not_call_docker(self):
        result = self.run_helper()
        self.assertEqual(result.returncode, 2)
        self.assertFalse((self.root / "calls").exists())

    def test_shell_fixtures_abort_before_migration_on_timeout(self):
        # Verify the actual shell entry points, not just the helper.
        self.env["READY_AFTER"] = "1000"
        for script in ("test-oidc-bridge.sh", "test-matrix-lifecycle.sh"):
            with self.subTest(script=script):
                (self.root / "calls").unlink(missing_ok=True)
                result = subprocess.run(
                    [str(SCRIPTS / script)], env=self.env,
                    capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn("did not become TCP-ready", result.stderr)
                calls = self.calls()
                self.assertEqual(sum(call.startswith("exec ") for call in calls), 60)
                self.assertFalse(any(call.startswith("npm ") for call in calls))
                self.assertTrue(calls[-1].startswith("rm -f "))


if __name__ == "__main__":
    unittest.main()
