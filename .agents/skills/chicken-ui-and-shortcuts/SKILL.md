---
name: chicken-ui-and-shortcuts
description: >-
  Architecture, AppKit XIB layout rules, PersistentServer serialization traps,
  and keyboard shortcut dispatch patterns in Chicken Fork. Use when editing
  Connections dialog XIBs, ServerDataViewController, PersistentServer
  preferences, MyApp/KeyEquivalentManager keyboard shortcuts, or
  Localizable.xcstrings.
---

# Chicken Fork UI, Persistence & Shortcut Patterns

Use this guide when modifying the Connections dialog, persisted server settings, app-wide keyboard shortcuts, or localized resources.

## 1. `PersistentServer` Serialization Trap

* `-[PersistentServer propertyDict]` constructs an initial `NSMutableDictionary` via `dictionaryWithObjectsAndKeys:` that includes `_sshHost` and `_sshUser`. Because either value can be `nil`, `dictionaryWithObjectsAndKeys:` stops at the first `nil` argument.
* **Rule**: Never add new persisted keys inside `dictionaryWithObjectsAndKeys:`. Always add them afterward using `[propertyDict setObject:... forKey:...]`.
* Mirror new persisted properties in:
  * `-[PersistentServer initFromDictionary:]` (with safe defaults when missing for backward compatibility),
  * `-[ServerBase init]` (default values), and
  * `-[ServerBase copyServer:]` (so standalone `New Connection…` with **Save Server** checked preserves all configured properties).

## 2. Connections Dialog XIB & Autosaved Window Sizing

* **Fixed-frame + hardcoded Y layout**: `ServerDisplay.xib` uses `fixedFrame="YES"` and `-[ServerDataViewController layoutForProtocol:]` hardcodes absolute Y origins for both VNC and RDP controls.
  * When adding rows above the bottom separator (`id="19"`), shift all controls above the separator up in **both** `ServerDisplay.xib` and `layoutForProtocol:`, update the `nextKeyView` Tab chain, and increase `ConnectionDialog.xib` `minSize` and box heights to match.
* **Autosaved frame clipping**: `RFBConnectionManager` restores an autosaved window frame under `"login"`. Clamp the restored frame in `-[RFBConnectionManager wakeup]` to `>= [window minSize]` so existing users do not get clipped controls when the minimum dialog size grows.
* **Inline rename preservation**: The left `Servers` table's server-name column supports inline editing (`setObjectValue:`). Never append metadata into the name column—add a separate non-editable `NSTableColumn` (`shouldEditTableColumn:` returning `NO`).
* **Default host & SSH tunnel auto-fill**:
  * `-[ServerBase init]` defaults `_host` to `@""` (not `"localhost"`) so new connections never accidentally connect to the local Mac's VNC server; `ServerDisplay.xib` shows the `"server address"` placeholder.
  * Enabling **Tunnel over SSH** (`-[ServerBase setSshTunnel:YES]`) when `_host` is empty sets `_host = @"localhost"` and `_sshHost = @""` (non-nil empty string keeps the checkbox enabled while leaving the SSH host field empty and focused for user input).
  * `ServerDataViewController` tracks `hostAutoFilledLocalhost` so unchecking **Tunnel over SSH** reverts Host back to `@""` if it was auto-filled and not manually edited since.
  * `-[ServerDataViewController connectToServer:]` validates non-empty Host (when `EDIT_ADDRESS` is supported) and non-empty SSH host (when tunneling is enabled), calling `NSBeep()` and focusing the empty field instead of attempting a doomed connection.

## 3. App-Wide Keyboard Shortcut Dispatch (`MyApp` & `KeyEquivalentManager`)

* **Remote session modifier cleanup & KeyUp matching**:
  * In `kConnectionWindowFrontmostScenario`, `-[MyApp sendEvent:]` intercepts `NSEventTypeKeyDown` / `NSEventTypeKeyUp` before AppKit menus.
  * Whenever a shortcut is handled inside an active session, call `[[[rfbView delegate] eventFilter] clearAllEmulationStates]` so held modifiers (`⌘`/Win) do not remain stuck on the remote host, and swallow the matching `NSEventTypeKeyUp` by `[anEvent keyCode]` (more reliable than `charactersIgnoringModifiers` if modifiers are released first).
* **Canonical key & modifier normalization**:
  * Mask modifiers strictly to `NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift` (ignoring `CapsLock` and `NumericPad`).
  * Promote uppercase menu equivalents (such as `Redo` `"Z"`) to lowercase + explicit `NSEventModifierFlagShift`.
  * When resolving Shift+digit events (e.g. `⌘⇧1` producing `"!"`), wrap `[event charactersByApplyingModifiers:0]` in a standalone `if (@available(macOS 10.15, *))` statement—never combine `@available` with `&&`, which triggers `-Wunsupported-availability-guard`.
* **Non-connection window guards**:
  * Do not intercept shortcuts when recording a shortcut (`ConnectionShortcutRecorderView.isRecording` or `KeyEquivalentTextView`), when a modal or sheet is active (`[NSApp modalWindow]` or `[[NSApp keyWindow] isSheet]`), on key repeats (`[anEvent isARepeat]`), or when `KeyEquivalentManager` has an active menu shortcut for the combo.
* **Hidden/busy dialog connection fallback**:
  * Do not invoke `-[ServerDataViewController connectToServer:]` when the Connections dialog is hidden or already connecting (`[mServerCtrler isConnecting]`)—`ConnectionWaiter` attaches error sheets to the dialog window. Fall back to `DockConnection` with duplicate-connect checking via `-[AppDelegate hasPendingDockConnectionForServer:]`.

## 4. Legacy Objective-C Headers & Localization

* **Nullability warnings**: Legacy headers in `cotvnc/Source/` do not wrap declarations in `NS_ASSUME_NONNULL_BEGIN` / `NS_ASSUME_NONNULL_END`. Adding `nullable` or `_Nonnull` to a single method in an un-audited header triggers `-Wnullability-completeness` warnings across the rest of that header. Omit nullability specifiers in legacy headers, and wrap new headers in `NS_ASSUME_NONNULL_BEGIN` / `NS_ASSUME_NONNULL_END`.
* **String catalog**: Keep `cotvnc/Resources/Localizable.xcstrings` alphabetically ordered with translations across all 5 active locales (`en`, `fr`, `it`, `ja`, `uk`), and validate JSON integrity after edits:
  ```sh
  python3 -m json.tool cotvnc/Resources/Localizable.xcstrings > /dev/null
  ```
