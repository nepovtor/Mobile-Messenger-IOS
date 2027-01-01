"""Web audit gate tests without using the npm registry or installing packages."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

AUDIT_SCRIPT = Path(__file__).resolve().parents[1] / "audit-web-dependencies.mjs"


def audit_report(vulnerabilities=None):
    vulnerabilities = vulnerabilities or {}
    return {
        "auditReportVersion": 2,
        "vulnerabilities": vulnerabilities,
        "metadata": {"vulnerabilities": {"total": len(vulnerabilities)}},
    }


class WebAuditTests(unittest.TestCase):
    def run_audit(self, payload, status=0, *, raw=False):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            executable = folder / "npm"
            executable.write_text(
                "#!/bin/sh\n"
                "printf '%s\\n' \"$*\" > \"$AUDIT_ARGS\"\n"
                "printf '%s' \"$AUDIT_REPORT\"\n"
                "exit \"$AUDIT_STATUS\"\n"
            )
            executable.chmod(0o755)
            result = subprocess.run(
                ["node", str(AUDIT_SCRIPT)],
                capture_output=True,
                text=True,
                env={
                    **os.environ,
                    "PATH": f"{tmp}:{os.environ['PATH']}",
                    "AUDIT_ARGS": str(folder / "args"),
                    "AUDIT_REPORT": payload if raw else json.dumps(payload),
                    "AUDIT_STATUS": str(status),
                },
            )
            self.assertIn("--omit=dev", (folder / "args").read_text())
            self.assertIn("--audit-level=info", (folder / "args").read_text())
            return result

    def assert_rejected(self, payload, status=1, *, raw=False):
        result = self.run_audit(payload, status, raw=raw)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertNotIn("audit passed", result.stdout)
        return result

    def test_complete_clean_report_passes_only_with_successful_exit(self):
        valid = audit_report()
        result = self.run_audit(valid)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("audit passed", result.stdout)
        self.assert_rejected(valid, status=1)

    def test_registry_error_and_missing_report_never_pass(self):
        for payload in [
            {"error": {"code": "E503", "summary": "Registry unavailable"}},
            {},
            None,
            {"auditReportVersion": 2, "vulnerabilities": {}},
        ]:
            with self.subTest(payload=payload):
                self.assert_rejected(payload)
                self.assert_rejected(payload, status=0)

    def test_malformed_json_and_inconsistent_counts_fail(self):
        self.assert_rejected("{", raw=True)
        inconsistent = audit_report()
        inconsistent["metadata"]["vulnerabilities"]["total"] = 2
        self.assert_rejected(inconsistent, status=0)

    def test_any_production_finding_blocks_even_if_npm_exits_zero(self):
        for severity in ["low", "moderate", "high", "critical"]:
            with self.subTest(severity=severity):
                report = audit_report({"dependency": {"severity": severity}})
                self.assert_rejected(report)
                self.assert_rejected(report, status=0)

    def test_historical_router_exception_stays_closed(self):
        # The exception expired in August 2026 and is no longer approved.
        report = audit_report({
            "react-router": {"severity": "high", "via": [
                {"url": "https://github.com/advisories/GHSA-qwww-vcr4-c8h2"},
            ]},
        })
        self.assert_rejected(report)


if __name__ == "__main__":
    unittest.main()
