# Backforth redesign acceptance

The visual fixture at `Scripts/qa-web-visual.py` drives the **built browser
application**, not a recreated mockup. It uses an isolated browser context and
synthetic names, test phone numbers, chats, messages and codes. Every API and
WebSocket call is handled by the test fixture; requests outside the test origin
are blocked and recorded. No production or personal conversation data is used.

## Browser acceptance

Requirements: Node 22/24 and locked web dependencies (`npm ci --prefix web`),
Python 3 with Playwright, and Chromium. Use Playwright-managed Chromium or pass
an already installed binary with `--chromium /path/to/chromium`.

From the repository root:

```bash
python3 Scripts/qa-web-visual.py \
  --out /tmp/backforth-visual-after --port 43817 --require-themes
```

Run the separate Matrix entry/fail-closed fixture against the same build:

```bash
python3 Scripts/qa-web-visual.py \
  --out /tmp/backforth-visual-after --port 43817 \
  --skip-build --protected-only --widths 390 1440 --require-themes
```

The normal command builds with explicit loopback-only API/WebSocket endpoints,
serves the production SPA from its ignored `web/dist` directory, and launches
headless Chromium. `--skip-build` is only for an already-built fixture with the
same port. Never deploy the fixture bundle. Screenshots and JSON reports must
be outside the checkout; do not include them in a production build.

The default matrix covers **320, 390, 768 and 1440 CSS px**, dark and light
system settings, mobile back navigation, desktop split view, long chat names
and unbroken messages. It verifies:

- Real login UI: keyboard focus, mock code request, invalid-code feedback,
  successful verification and navigation.
- Chat list, contact tab, client search, selection and visible composer.
- No horizontal clipping of visible interactive controls; inspect all
  screenshots as well, because bounding box checks do not prove design quality.
- In dark 390/1440 cases: Shift+Enter creates a line break; Enter submits;
  simulated server rejection exposes retry; retry uses the original
  idempotency key and acknowledges delivery. Verify keyboard Escape returns
  focus from message actions, then edit and delete the same persisted message.
- Sampled effective text contrast for visible login/input and conversation text
  (normal text 4.5:1, large text 3:1). These samples cannot replace an
  accessibility audit of gradients, focus/disabled states and every screen.
- System theme distinction and the visible theme control override/reload
  persistence when `--require-themes` is enabled.
- Matrix config failure never falls back to legacy conversations. Retry enters
  the protected locked screen with a synthetic Matrix descriptor, without
  requesting keys, opening a real homeserver or loading legacy chat history.

The suite fails by default on a functional or visual finding, unknown backend
route, page error, or attempted external request. `--report-only` is for
historical baselines and collecting screenshots of known failures; it is not
release acceptance. The report records the exact commit and each case's
findings, sampled contrast, effective theme and unexpected requests.

## Native iOS acceptance on macOS

The web fixture does not run SwiftUI, does not test UIKit safe areas, and does
not test the Matrix SDK protocol with an actual homeserver. Keep the existing
real interop and native XCTest gates enabled. Run the exact redesign commit
with the installed iPhone simulator and an isolated DerivedData directory:

```bash
make verify-harness
make contract-check
make test-ios SIMULATOR_ID=YOUR_SIMULATOR_UDID
xcodebuild -project MobileMessengerIOS.xcodeproj -scheme MobileMessengerIOS \
  -configuration Release -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

Capture actual app screenshots and record pass/fail separately for:

| Screen or state | Native acceptance |
| --- | --- |
| Login, invalid/missing/expired code | Keyboard and content do not cover submit; visible error/help; VoiceOver labels; focus order |
| Chat list, long names and unread count | Search, selection, dynamic type, no truncated control; accessible unread status |
| Conversation & composer | Incoming/outgoing/edited/failed states; text, image, audio; stable retry; safe areas and keyboard; long unbroken strings |
| Navigation and profile | Back gesture/button, tab switches, profile edit/logout, permission-denied states |
| Protected workspace | Locked state, invalid secret, verification and recovery messaging, no fallback or key exposure |
| Appearance | Light/dark/system, accessibility text sizes, increased contrast, reduced motion, portrait and narrow/landscape widths |

Use only simulator/test accounts and synthetic data. At least one small iPhone
and one standard/large iPhone should be tested. Check VoiceOver, keyboard,
large Dynamic Type, reduce motion and light/dark using actual OS settings or
disposable sim overrides, not a personal device without permission. Archive
testing status honestly if a native runtime is unavailable.

Record the exact candidate SHA, simulator model/OS, build/test counts, screenshot
paths, and any limitations. See [QA verification](QA_VERIFICATION.md) for CI and
release evidence, including real Swift–JavaScript Matrix interoperability,
production dependency audits, and PostgreSQL integration.
