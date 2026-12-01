---
name: impeccable
description: Design, critique, audit, or polish the Flutter desktop interface, including layout, accessibility, theming, and interaction.
---

# Design the desktop interface

Adapted from [Impeccable](https://github.com/pbakaus/impeccable) for this
project's Flutter Linux app. Follow the user's brief and preserve existing
behavior and visual identity unless the user requests a redesign.

## Start with the task

- Inspect the affected screen, its states, and the existing theme and shared
  widgets. Follow `docs/page-template.md`, `docs/error-and-feedback-standard.md`,
  and the Flutter UI reference in the project code-patterns skill.
- Design for the user's task: make controls easy to find, show their current
  state, and explain errors and recovery in plain language. Apply the project's
  writing skill to all copy.
- Reuse Yaru components, theme values, and established interaction patterns.
  Consider keyboard navigation, focus, screen reader labels, text scaling,
  contrast, reduced motion, and both light and dark themes.
- Account for resizing, long labels, loading, unavailable hardware, errors,
  and recovery where they affect the requested screen. Avoid blocking the UI
  while hardware or service operations run.
- Keep refinements within the requested scope. For a redesign, establish the
  intended direction with the user and retain product facts and functionality.

## Review and verify

For a critique or audit, identify concrete findings with their location, user
impact, and a practical fix. Distinguish observed behavior from assumptions and
report checks that could not be performed. Consider accessibility, layout,
performance, theme consistency, and Linux desktop conventions as relevant.

For implementation, inspect the result at representative window sizes and in
both themes when the change warrants it. Use widget tests and native desktop or
hardware checks for the behavior each can establish; report what remains
unverified. Follow the project testing guidance for the appropriate checks.
