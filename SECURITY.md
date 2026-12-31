# Security policy

## Project status

Mobile Messenger is under development. **No production-ready encrypted messaging release is claimed or supported.** Client-side end-to-end encryption (E2EE), protocol interoperability, and identity verification have not passed the documented release gates. Read [Security and release limits](README.md#security-and-release-limits) and the [E2EE integration gates](docs/E2EE_ARCHITECTURE.md).

## Reporting a vulnerability

**Do not publish exploitable vulnerabilities in a public issue or pull request.**

1. If this repository exposes GitHub's **Report a vulnerability** option under its Security tab, use that private channel.
2. Otherwise, contact the repository maintainer through their [GitHub profile](https://github.com/nepovtor) to arrange a private reporting channel **before sharing sensitive technical details**.
3. Provide a clear reproduction, affected component/commit, realistic impact, and mitigations if known. Use synthetic test accounts and redact logs.

Do not include real user information, secret keys, passwords, phone numbers, private conversations, credentials, or live authentication tokens. Do not test against systems or accounts you do not own or have permission to assess.

This document does not promise a response or resolution deadline, a bug bounty, or that private vulnerability reporting is enabled.

## Supported versions

There is no declared stable production release or security-support window. The `main` branch is active development, not a supported security release.

For public, non-sensitive bugs and feature requests, use the [issue tracker](https://github.com/nepovtor/Mobile-Messenger-IOS/issues).

For project-specific security design and deployment constraints, see [docs/README.md](docs/README.md).

