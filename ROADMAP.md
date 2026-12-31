# Development roadmap

This document describes work remaining, **not promised features or release dates**. The [README](README.md) and [documentation index](docs/README.md) are the sources for implemented behavior and known security limitations. Items below are not evidence that a feature is complete.

## Release blockers

- [ ] Implement and validate client-side E2EE for supported messaging flows.
- [ ] Demonstrate iOS/web protocol interoperability, device identity verification, and safe session/key lifecycle.
- [ ] Review encrypted attachments, media, multi-device recovery, and migration from legacy plaintext flows.
- [ ] Complete the security review and exit criteria in [E2EE architecture](docs/E2EE_ARCHITECTURE.md).
- [ ] Complete the required checks in the [App Store release checklist](AppStoreReleaseChecklist.md) and [production security deployment](docs/SECURITY_DEPLOYMENT.md).

## Quality and maintainability

- [ ] Expand automated regression coverage for authentication, realtime reconnect, attachments, and permissions.
- [ ] Exercise deployment, backup/restore, and incident-response guides against representative test environments.
- [ ] Improve contributor-friendly reproduction steps and redacted diagnostic examples.
- [ ] Validate supported iOS simulators, browsers, and backend upgrade compatibility before releases.

## How to help

Browse [open issues](https://github.com/nepovtor/Mobile-Messenger-IOS/issues) and read [CONTRIBUTING.md](CONTRIBUTING.md) before proposing a change. Proposals should clearly state dependencies and measurable acceptance criteria. Maintainers may reorder or decline work.

There is **no public launch date**. Until all documented release gates are satisfied, do not treat the repository as a production-safe private messenger.

