# cowwai GUI acceptance

Build the integrated menu bar app with `scripts/build-app.sh`. From this checkout, pass the resulting bundle to the preparation command.

```bash
Tools/Acceptance/prepare.sh .build/cowwai.app
```

Preparation prints the paths to the signed `cowwai Acceptance.app` and `cowwai-acceptance` executable. Use the printed command from a terminal on an unlocked macOS 13+ desktop. The terminal or driver needs Accessibility and event posting access, and the prepared cowwai copy needs its own Accessibility grant. Reuse the prepared path for retries.

cowwai runs as an accessory app. Its split-window icon in the macOS menu bar opens the command menu. The button is labeled “cowwai” for Accessibility. Reopening the app reuses the running process and its native status item.

If the menu bar is hidden, move the pointer to the top of the display. A crowded menu bar may leave the cowwai item unavailable. Use a display with more room, or use the system keyboard shortcut for focusing status menus when macOS exposes cowwai there. [Apple’s menu bar guide](https://support.apple.com/guide/mac-help/whats-in-the-menu-bar-mchlp1446/mac)

The driver first tries Accessibility on the status item owned by the staged cowwai PID. A physical click requires a system hit test of the same on-screen item and PID. When macOS offers neither route, menu-dependent cases report `NOT_RUN`.

Open Safari on the current desktop. Quit any running cowwai instance and dismiss any existing dialogs before starting. Leave the mouse and keyboard idle during the run. The driver opens two new Safari windows in the same running Safari process and loads temporary documents served over loopback HTTP with editable fields. A separate AppKit process supplies two ordinary companion windows. The fixtures need enough room on the primary display to expose part of each Safari editor.

| Case | Checks |
| --- | --- |
| A1 | Create and name two groups from cowwai’s command menu. Assign a Safari window and an AppKit companion to each. Remove Safari B, type into it while group A stays selected, then reassign B. |
| A2 | Click Safari B and A, then switch back and forth with the registered group hotkeys. Check that the corresponding companion rises above the other one, that all four frames survive the switches, and that each typed marker appears only in the focused Safari editor. |
| A3 | Activate Safari via the Dock and native Command-Tab. Compare the selected group against independently observed AX focus notifications. Exercise rapid A → B → A and complete a local Safari prompt while testing a group hotkey. The log records which activation routes produced an explicit window event. |
| A5 sample | Apply left and right halves through the status menu, check the shared boundary and keyboard input to both AppKit windows, then restore both original frames. |

The isolated cowwai copy uses `local.cowwai.WindowManager.Acceptance`. The driver resets that preferences domain and enables cowwai’s experimental desktop identification for the focus-driven cases. If the current desktop cannot be identified, the driver records which cases were blocked. Full tiling coverage and the other native desktop cases follow the [macOS acceptance guide](../../docs/guides/acceptance.md).

The run prints case results, fixture PIDs and window IDs, geometry and focus evidence, and a cleanup result. Exit status `0` means all targeted cases and cleanup passed, `1` means an assertion or cleanup failed, and `2` means at least one targeted case was blocked. Dependency failures mark downstream cases `NOT_RUN`. AX calls, UI waits, and permission blockers are bounded. The driver leaves any system permission prompt for the host operator to handle.

The driver records Safari’s pre-existing AX windows and layer-zero WindowServer IDs, including off-screen windows. For each fixture it verifies a newly focused AX window and a fresh WindowServer ID before navigating. Cleanup rechecks both identities before closing fixture windows and verifies the pre-existing identities are still present. It terminates the prepared cowwai process and companion and removes the isolated preferences, recovery file, and local documents. Ctrl-C runs cleanup. Keep the prepared binaries for a rerun, or remove the preparation directory after acceptance.

For Finder acceptance, open the prepared bundle from Finder, check the status icon and permissions, then reopen the same bundle to check that it still has a single status item. Quit that copy before starting `cowwai-acceptance --finder-host --groups-only`. At the driver’s prompt, open the printed bundle in Finder within 30 seconds. The driver waits for the prepared bundle ID and exact path, then uses that process’s status item for A1–A3.

Use `--terminal-host` to launch the staged executable directly from an authorized terminal. With neither host flag, the driver requests launch through Launch Services. Use `--groups-only` to run A1–A3.

Use `--a1-only` to reproduce the membership case on its own. In a full group run, A1 restores both groups before the shortcut and dialog cases.

Use `--a3-only` to set up both groups and run the activation, rapid switch, and prompt checks. The `FOCUS` log records the prompt’s AX roles and modal attributes before the group shortcut.

Prepare Wave 2 with `Tools/Acceptance/Wave2/prepare.sh .build/cowwai.app`. A4 and the menu-dependent A5 checks use the same status item on the current desktop. The `a5-drag-away` case starts directly with its window fixtures.
