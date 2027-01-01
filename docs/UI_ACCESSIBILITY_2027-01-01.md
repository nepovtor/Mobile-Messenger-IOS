# Backforth presentation and accessibility pass

This is an incremental UI pass, not a redesign or a security-release claim.
The web palette uses opaque slate/steel surfaces and a warm copper accent for
primary actions, focus, and selected conversations; iOS retains its native
adaptive surfaces and existing filled-control accent.

## Interaction and evidence

- Web message edit/delete actions are a visible disclosure on touch and desktop,
  with a 44×44 CSS-pixel target, expanded state, Escape and focus restoration.
  No message transport or deletion policy is changed. Captions, long words,
  image bounds and voice controls are constrained at small widths.
- Chat-list current selection and exact unread count are exposed to assistive
  technology; visual counts above 99 are compact. Errors use alert semantics,
  loading decorations are hidden, and busy buttons expose their state.
- Form controls preserve mobile input sizing, keyboard focus is visible, and
  high-contrast/reduced-motion preferences are respected. The profile
  disclosure supports Escape and restores focus.
- iOS message receipts have explicit localized VoiceOver labels; semantic status
  inks adapt to light/dark surfaces. Shared button styles maintain minimum touch
  size and pressed contrast; contact/profile rows allow additional text space at
  accessibility sizes, and decorative avatar/status glyphs are hidden from
  assistive technology.
- Automated web tests cover disclosure interaction, keyboard focus, unread
  counts, status semantics and the core token contrast ratios. An isolated
  headless browser fixture with synthetic messages and real components was
  checked at 320, 390, and 1440 CSS pixels; there was no horizontal document
  overflow, and message-action targets measured 44×44. The actual login route
  rendered at 390 px with an isolated local API endpoint, no user data.
- iOS changed view source was SDK-typechecked against minimal app-model stubs
  and the actual MessageStatus enum; full iOS simulator/device interaction and
  VoiceOver walkthrough are separate integration checks.

No real accounts, sessions, messages, production endpoints or device settings
were changed during these checks.
