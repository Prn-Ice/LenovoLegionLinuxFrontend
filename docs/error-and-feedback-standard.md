# Error and feedback standard

Use [`app_shell_components.dart`](../lib/core/widgets/app_shell_components.dart) and [`app_error_dialog_test.dart`](../test/core/widgets/app_error_dialog_test.dart) as the reference for errors, confirmations, copy feedback, and state updates.

## Feedback rules by situation

| Situation | Presentation |
| --- | --- |
| Action failed or work is blocked | Modal error dialog (`AppPageBody.errorMessage` or `showAppErrorDialog`) |
| Risky, disruptive, or persistent change | Confirmation dialog (`confirmPrivilegedAction`) before dispatch |
| Routine, reversible hardware toggle | Dispatch directly; Polkit prompts only if no helper session is active |
| Routine write succeeded | Show the confirmed readback state in the control—no banner or toast |
| Text copied to clipboard | Change the button in place to `Copied` with a check icon (revert if clipboard fails) |
| File save or export finished | Let the platform file dialog confirm the destination |
| Background reading unavailable | Show `—` or a brief inline note beside the affected value |

Never use `SnackBar`, `ScaffoldMessenger`, floating banners, toast overlays, or inline error boxes that shift page layout.

## What an error dialog must say

Answer these questions in order:

1. **What failed?** Specific, plain-language title—never a raw exception.
2. **Did anything change?** State whether the requested write took effect (do not claim nothing changed if earlier steps in a multi-step action already ran).
3. **Why did it fail?** State the known cause without guessing.
4. **How to recover?** Concrete, verified steps (include platform-specific snippets such as NixOS `security.polkit.enable = true;` only when relevant).
5. **What did the system report?** Put selectable raw output under `Technical details` with a `Copy details` action.

## Dialog wiring and `AppFailure`

Pass `state.errorMessage` (or typed `AppFailure`) into `AppPageBody`. `AppErrorDialogListener` opens one real modal route per new error, queues distinct subsequent errors instead of stacking modals, and stays open until explicitly dismissed. Pass `onErrorDismissed` when a Bloc needs to acknowledge only the dismissed failure. Ensure every error has a single presentation owner (for example, Lighting and Automation own RGB dialogs on their pages, while the navigation shell handles RGB failures elsewhere).

Propagate `AppFailure` from repositories through Bloc state so dialogs select recovery steps by `AppFailureKind` (such as `AppFailureKind.helperSetup` for missing `libexec/legion-control-helper`, `legion_cli`, Polkit, or `systemd` sessions) rather than matching message text.

## Copyable content, accessibility, and sizing

- Wrap dialog content in `SelectionArea`, render commands/paths/logs in monospace with intact indentation, and provide keyboard-reachable copy buttons.
- Use real modal routes with an explicit title and close button so focus, keyboard dismissal, and screen readers follow desktop conventions (do not rely on color or icon alone).
- Make long dialog bodies scrollable while keeping action buttons reachable, use theme-relative colors for light and dark mode, and verify zero layout overflow down to `420 × 500` compact windows.
