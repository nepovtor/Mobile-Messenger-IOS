import { spawnSync } from "node:child_process";

const result = spawnSync(
  "npm",
  ["audit", "--omit=dev", "--audit-level=info", "--json"],
  {
    cwd: new URL("../web/", import.meta.url),
    encoding: "utf8",
  },
);

if (
  result.error ||
  result.signal ||
  !Number.isInteger(result.status) ||
  !result.stdout
) {
  console.error("Unable to run the web dependency audit.");
  process.exit(1);
}

let report;
try {
  report = JSON.parse(result.stdout);
} catch {
  console.error("npm audit did not return valid JSON.");
  process.exit(1);
}

// npm can return valid JSON containing only an error from the registry. That
// is not an audit report and must never look like zero vulnerabilities.
const vulnerabilities = report?.vulnerabilities;
const total = report?.metadata?.vulnerabilities?.total;
if (
  report?.error ||
  report?.auditReportVersion !== 2 ||
  !vulnerabilities ||
  typeof vulnerabilities !== "object" ||
  Array.isArray(vulnerabilities) ||
  !Number.isSafeInteger(total) ||
  total < 0 ||
  Object.keys(vulnerabilities).length !== total
) {
  console.error("npm audit did not return a complete vulnerability report.");
  process.exit(1);
}

// The historical React Router exception expired in August 2026. There are no
// currently approved exceptions. Preserve the strict production dependency gate
// regardless of external npm configuration or an unexpectedly successful exit.
if (total > 0) {
  console.error(
    `Unapproved web dependency findings: ${Object.entries(vulnerabilities)
      .map(([name, finding]) => `${name} (${finding?.severity ?? "unknown"})`)
      .join(", ")}`,
  );
  process.exit(1);
}

if (result.status !== 0) {
  console.error("npm audit failed despite reporting no vulnerabilities.");
  process.exit(1);
}

console.log("Web production dependency audit passed.");
