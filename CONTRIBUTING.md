# Contributing to Mobile Messenger

Thanks for considering a contribution. This is a work-in-progress iOS, web, and backend messaging project, **not a production-ready encrypted messenger**. Read the [release limitations](README.md#security-and-release-limits) before proposing changes.

## Before opening an issue or pull request

1. Read the [README](README.md), [roadmap](ROADMAP.md), and relevant [documentation](docs/README.md).
2. Search existing [issues](https://github.com/nepovtor/Mobile-Messenger-IOS/issues) and [pull requests](https://github.com/nepovtor/Mobile-Messenger-IOS/pulls) to avoid duplicates.
3. For exploitable security problems, follow [SECURITY.md](SECURITY.md); **do not** post vulnerabilities, private chats, phone numbers, access tokens, or credentials in a public issue.
4. Describe reproducible behavior and expected results. Include sanitized logs only.

Small, focused pull requests are easier to review. A proposal is not a commitment that it will be accepted.

## Development setup

Follow the [local development instructions](README.md#local-development). The components can be worked on separately:

- Backend: Node.js, npm, PostgreSQL, NestJS. Copy `server/.env.example` to a local **untracked** `server/.env` and configure local-only secrets.
- Web: React/TypeScript/Vite in `web/`; use a suitable Node.js version and `npm ci`.
- iOS: macOS, Xcode, and an iOS simulator; open `MobileMessengerIOS.xcodeproj` and use the `MobileMessengerIOS` scheme.

Do not upload populated environment files, certificates, provisioning profiles, production data, or screenshots that reveal personal details. Never reuse real production credentials in tests.

## Validation

Run checks related to the code you changed:

```bash
make verify-harness
make contract-check
Scripts/verify-production-security.sh
git diff --check
```

Backend, from `server/` after `npm ci`:

```bash
npm run format:check
npm run lint
npm test
npm run build
```

Web, from `web/` after `npm ci`:

```bash
npm run format:check
npm run lint
npm test
npm run build
```

For iOS, use `make test-ios` (or pass `SIMULATOR_ID=<UDID>` for a specific installed simulator). CI also runs the separate Matrix iOS–Web interoperability acceptance test. See the [QA verification guide](docs/QA_VERIFICATION.md) for safe reproduction, required checks, and what remains unverified. Report skipped checks honestly.

## Pull request expectations

- Explain the problem, your approach, and any related issue.
- Describe behavior changes for iOS, web, backend, and API contracts as applicable.
- Add or update tests, migration notes, and documentation when behavior changes.
- Note security/privacy implications, especially for authentication, location, media, and encryption.
- Provide screenshots only for changed user interfaces, with personal data removed.
- Avoid unrelated formatting changes or dependency upgrades in feature PRs.

**Encryption changes:** follow the [E2EE architecture and integration gates](docs/E2EE_ARCHITECTURE.md). Server-side envelope storage alone is **not** client E2EE; do not call the project secure or release-ready without protocol interoperability, identity verification, and the documented review criteria.

## License and contributions

Contributions to repository-owned code are intended to be made under the repository's [MIT license](LICENSE). Only contribute material you have the right to license; preserve notices for third-party code and assets. Contributors should verify license compatibility before adding dependencies or images.

Participating in the project means following the [Code of Conduct](CODE_OF_CONDUCT.md).

