# Backforth / Slate & Ember

**Design intent:** a calm, legible everyday messenger with matte steel/slate
surfaces and a restrained warm copper accent. Messages have priority over
decoration. This revision defines the shared visual language for the web and
native iOS clients. It does not replace the existing Backforth app icon,
change protocol behavior, or certify security or release readiness.

## Source of truth

- [Semantic tokens](../Design/SlateEmber/tokens.json): documented light/dark
  colors, spacing, typography, radii, motion and touch sizes.
- [Design specimen](../Design/SlateEmber/preview.html): local, responsive visual
  reference using imaginary chat data. Open the HTML file from a checkout
  to compare both themes and compact/wide layouts; it does not use the backend,
  account storage or a network service.
- [Reference CSS](../Design/SlateEmber/preview-tokens.css) is generated from the
  manifest, not another independent palette.
- [Wordmark](../Design/SlateEmber/wordmark.svg) and
  [empty-conversation illustration](../Design/SlateEmber/empty-conversation.svg)
  are optional monochrome/copper supporting assets. Retain the app icon and
  associated platform/manifest assets already shipped in the repository.
  No new App Store icon, bundle identity or favicon is implied.

Run the dependency-free reference checks after updating tokens:

```bash
python3 Design/SlateEmber/validate.py
# If the token manifest changed, regenerate the reference CSS:
python3 Design/SlateEmber/validate.py --write
```

The local CSS/SwiftUI implementations may map the same semantic roles under
their own names. Do not add a theme selector to an incomplete implementation:
every reachable route must be legible and its interactive states checked
before presenting a new theme as supported.

## Color roles

| Role | Dark | Light | Usage |
| --- | --- | --- | --- |
| Canvas | `#11151A` | `#F5F4F1` | Root, message timeline |
| Sidebar | `#171C22` | `#FAF9F7` | Conversation navigation |
| Surface | `#20272F` | `#FFFFFF` | Header, panels and composer |
| Raised | `#26313C` | `#E8ECEF` | Inactive avatars, subtler nested controls |
| Separator | `#465463` | `#A8B0B8` | Decorative divider only |
| Control | `#141B22` | `#FFFFFF` | Editable fields |
| Control border | `#687887` | `#77848E` | Essential boundaries |
| Text | `#F1F3F4` | `#182027` | Body, heading and primary labels |
| Muted | `#AAB5C0` | `#52616E` | Metadata, secondary labels, placeholders |
| Action | `#E0A16D` | `#985425` | Main action, unread badge, focus accent |
| Action hover | `#F2BC8F` | `#81451E` | Hover/pressed contrast |
| Action ink | `#1C140E` | `#FFFFFF` | Text/icons on action fill |
| Selected surface | `#293A48` | `#E6EDF1` | Current conversation |
| Own bubble | `#2A485C` | `#DAEAF2` | Outgoing messages |
| Incoming bubble | `#20272F` | `#FFFFFF` | Incoming messages |

Semantic inks for info/success/warning/danger are separate from primary action
colors. A green dot, copper fill or lock illustration alone must never convey
a security claim or an important state. Every status also has explicit text
or a recognizable symbol and an accessibility label.

The reference validator enforces 4.5:1 on 20 text pairs (per mode) and 3:1
on five graphical pairs (per mode). The action pair is 8.21:1 dark and
5.79:1 light; essential control border is 3.82:1 dark and 3.84:1 light.
These computed palette values do not guarantee the final app has accessible
contrast: validate real components, overlays, opacity and disabled states.

## Composition and typography

- Use system fonts/SF on native iOS and system UI on web; no downloaded
  font dependency. Use 28pt/px for a display heading, 20 for a screen header,
  15–16 for body, and 12–13 for metadata. Use weight and scale, not uppercase
  tracking, for hierarchy. Keep time/counts tabular where supported.
- Work from a 4, 8, 12, 16, 24, 32 and 48 unit spacing scale. A control has
  a minimum 44pt/px touch area; label text may wrap and enlarge with Dynamic
  Type rather than relying on a fixed visual height.
- Controls have 12px/pt radii, surfaces 16, and message bubbles 18 with a
  visually restrained corner treatment. Do not make every panel a floating
  card. Use an opaque surface and separator instead of a frosted overlay.
- Icon-only controls have explicit accessible names and visible focus. An icon
  size of 18–22 units is independent of its 44-unit hit area. Decorative avatar
  initials and secondary glyphs should not duplicate a readable name.
- Restrict copper to an actionable highlight. Its repeated use for every
  heading or message would remove hierarchy. Keep accent fill and action ink
  separate, and semantic status colors independent from message delivery colors.
- Motion is limited to feedback/transition, ordinarily 120–180 ms; no
  decorative pulsing. Honor reduce-motion and increased-contrast settings.
  Menus respect Escape/back navigation and restore focus.

## Screen and state inventory

| Screen | Layout and behavior emphasis |
| --- | --- |
| Sign-in / registration / Telegram linking | Recognizable Backforth icon and short title, explicit persistent labels, numbered steps only when they clarify the real process. Pending/success/error states have stable layout, disabled controls explain prerequisites. Do not imply a login method that the backend has not configured. |
| Inbox / protected-room list | Search is prominent, readable names and previews, current selection with rail and semantic marker, unread count preserves full numeric value for assistive tech. Empty, no matches and loading are distinct. During refresh keep available data visible if correct for the current account. |
| Conversation | Header identifies room/contact and actual connection/security status; timeline readable at narrow width, outgoing/incoming alignment differs; sender, edits, time, receipts, pending and retry stay distinguishable. Own-message edit/delete disclosure is reachable by touch and keyboard. Stable composer resets correctly on room/account change. |
| New chat / contacts / group selection | Search, clear add action, no connection/empty states not confused with no contact; destructive or pending operations visually distinct from selection. Compact list retains minimum hit targets, large text wraps. |
| Profile / settings / devices | Section hierarchy, native/adaptive controls, clear labels for account sessions, sign-out, push and appearance options. Do not present a partially supported mode as complete. Keep safety/privacy actions explainable. |
| Map | Map is subordinate to explicit sharing state and recipient controls. Empty/stale/offline/no permission distinguished; no map motion just to decorate. Sharing claims track actual grants and permission state. |
| Protected messaging / SAS / recovery | Surface state using the security workflow's actual signals. No claim that delivery, green status or a lock proves encryption. Never replace identity verification, consent, or fail-closed restrictions with visual convenience. |
| Web administration / subscription / secondary routes | Reuse shell/type/control tokens and actual prices/statuses. Tables scroll predictably at narrow widths; values and errors remain readable. Do not use a redesign to suggest new entitlement or administrator access. |

## Cross-platform behavior

Web: at large widths, use a persistent conversation sidebar and flexible
thread panel (a third column only for existing content that genuinely needs
it). At widths below the layout breakpoint use a single focused panel with
a clear back action, safe-area aware composer and independent scrolling.
Prevent body overflow, don't clip focus rings, keep inputs at least 16px on
mobile Safari and avoid fixed bubble widths for long words/media. Keep
native browser and keyboard affordances.

iOS: continue using SwiftUI/navigation semantics, dynamic system text and
semantic adaptive foreground/background roles. The app's normal/back/large
title navigation and safe areas remain native; custom rows preserve Dynamic
Type, VoiceOver, 44pt touch size and interaction semantics. Use
separate adaptive action foreground and fill instead of reusing a bright
tint underneath white text.

## Review checklist (required before calling the refresh complete)

1. Build and test from the actual app entry points. Check web 320, 390, 768,
   1280/1440 CSS pixels and both claimed themes; verify keyboard Tab/Escape
   and visible focus. Check iOS small/large phone, iPad if supported, native
   light/dark, Dynamic Type at accessibility sizes and VoiceOver.
2. Walk sign-in/verification, chat list, active chat/composer, message actions,
   settings and all remaining reachable routes with only synthetic accounts.
   Include empty/error/loading/reconnect, long text and media, unread,
   failed delivery/retry and disabled controls.
3. Verify no secret values, personal data, actual session or production
   endpoints appear in screenshots or fixtures. Do not upload or deploy
   automatically.
4. Verify status semantics against existing application contracts; no
   change should hide a security gate, bypass required confirmation or
   infer success from visual design. Unverified functionality remains
   unverified.
5. Record concrete evidence and any unsupported paths. The static specimen
   and palette checks are design reference evidence, not end-to-end
   validation or an accessibility certification.
