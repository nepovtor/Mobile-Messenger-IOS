# Verification and release evidence

Run checks on the exact commit being reviewed, not merely a previous branch.
Use disposable test credentials and data; keep production configuration, private
messages, secrets and raw SDK logs outside CI and issue attachments.

## Quick regression checks (no Docker or Xcode)

From the repository root:

```bash
make verify-harness
make contract-check
Scripts/verify-production-security.sh
git diff --check
```

The harness suite exercises the simulator inventory selector with synthetic
inventories, PostgreSQL fixture readiness with a fake Docker command, and the
web audit gate with a fake npm command (requires Node.js, no install or registry
access). It catches the initialization-server race and rejects incomplete npm
audit responses without requiring a database or network. These are **harness
tests**, not database integration or real registry audit results.

## Standard platform checks

Install the locked dependencies independently in `server`, `web`, and
`oidc-bridge` with `npm ci`. CI uses Node 24 for server/web and Node 22 for
the OIDC bridge. Match those versions for reproduction. Never use
`npm audit fix --force` as a substitute for compatible upgrades and tests.

| Component | Commands (from component directory) |
| --- | --- |
| Server | `npm audit signatures`, `npm audit --omit=dev --audit-level=high`, `npm run format:check`, `npm run contract:check`, `npm run lint`, `npm test`, `npm run build` |
| Web | `npm audit signatures`, `npm run audit:security`, `npm run format:check`, `npm run contract:check`, `npm run lint`, `npm test`, `npm run build` |
| OIDC | `npm audit signatures`, `npm audit --omit=dev --audit-level=high`, `npm run format:check`, `npm run check`, `npm test` |

On macOS with Xcode and an installed iOS runtime:

```bash
make test-ios
# Optionally pin a known available simulator:
make test-ios SIMULATOR_ID=YOUR_SIMULATOR_UDID
xcodebuild -project MobileMessengerIOS.xcodeproj -scheme MobileMessengerIOS \
  -configuration Release -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

The selector never boots, creates, or erases a device unless explicitly invoked
with `--create-if-missing` on an empty inventory (used in CI). The actual test
runner launches the selected simulator. Use distinct simulator IDs and
DerivedData locations when running independent worktrees concurrently.

## Isolated integration checks

These commands require a local Docker daemon, locked dependencies, Python 3,
and pinned fixture images. Run from the repository root. They create temporary
loopback-only containers and generated credentials; they clean up their own
resources. Do not run against production.

```bash
Scripts/test-oidc-bridge.sh
Scripts/test-matrix-lifecycle.sh
node oidc-bridge/scripts/matrix-stack-smoke.mjs
Scripts/test-matrix-web-smoke.sh
python3 -m unittest discover -s ops/matrix-staging -p 'test_*.py'
```

The PostgreSQL-only policy test additionally requires a **disposable local**
PostgreSQL 16 instance accessible to a test user who can create/drop temporary
databases. Run `Scripts/test-e2ee-postgres.sh` only against that instance; CI
also runs clean/legacy migrations via `Scripts/migration-smoke.sh`.

The Docker fixtures wait for the **TCP** PostgreSQL listener before SQL or
migrations. The official image temporarily accepts Unix socket connections
during initialization, then stops that server. Waiting for that socket alone
can produce a false ready state. A timeout must fail the fixture before any
database migration starts.

## Real iOS ↔ JavaScript acceptance

The ordinary Xcode unit suite intentionally skips the real interoperability
test without a fixture. That skip is not cross-platform acceptance. Run the
separate acceptance script with an isolated Synapse and trusted fixture CA:

```bash
npm ci --prefix web
python3 -m venv .derivedData/interop-python
.derivedData/interop-python/bin/pip install matrix-synapse==1.162.0
SIMULATOR_ID="$(python3 Scripts/select-ios-simulator.py)"
.derivedData/interop-python/bin/python Scripts/run-matrix-interop.py --simulator "$SIMULATOR_ID"
```

The example uses the ignored DerivedData directory for the virtual environment;
use a temporary venv outside the repository if preferred. The optional `--web-only` validates the JavaScript fixture only;
it cannot substitute for the native Swift SDK test. The acceptance workflow runs
on pull requests to `main` and after pushes to `main`, because a PR result does
not prove the merged commit passes.

## Release record

A release candidate requires current evidence for ordinary iOS tests and Release
build, the real Swift–JavaScript interoperability workflow, backend/web/OIDC
checks and signature/audit gates, PostgreSQL migration and concurrency tests,
Matrix integration checks, secret scanning, and the production container scan.
CI also conditions CodeQL and dependency review on repository variables; when
these are skipped, record them as **not run** and verify separately before
release. Code quality checks do not constitute an independent security audit.
Complete [E2EE integration gates](E2EE_ARCHITECTURE.md) and the manual physical
device/App Store checks in [the release checklist](../AppStoreReleaseChecklist.md).

For each candidate record the commit SHA, workflow URLs, results (pass/fail/not
run), and manual validation details. Don't mark any unchecked item complete.

### Baseline snapshot (31 December 2026)

The documentation merge at `b36db236c2b6296cded5a757b0dcfa39457f9608` is
**not** a validated release candidate:

- [Main CI](https://github.com/nepovtor/Mobile-Messenger-IOS/actions/runs/53005733545):
  iOS, web, OIDC, migrations, container, and secret scan passed. The
  [server production dependency audit](https://github.com/nepovtor/Mobile-Messenger-IOS/actions/runs/53005733545/job/164122840116)
  failed with two high-severity findings; backend tests and build were not run
  in that job. The audit is a release gate even when tests pass.
- [PR #50 CI](https://github.com/nepovtor/Mobile-Messenger-IOS/actions/runs/53005669399)
  also failed an isolated OIDC/Matrix smoke test with a PostgreSQL connection
  terminated during startup.
- [PR #50 interop](https://github.com/nepovtor/Mobile-Messenger-IOS/actions/runs/53005669317)
  failed. There was no matching interop result for the main merge in the
  workflows reviewed on 1 January 2027.

These historical results motivate the current harness changes. They do not say
that subsequent commits have been verified or that production is ready.
