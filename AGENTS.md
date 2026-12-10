# Chicken Fork Project Rules

## Localization (Mandatory)
- Every new or modified user-facing UI string (labels, buttons, alerts, placeholders, tooltips, menu items, error messages) **must** be localized into all 5 supported languages: English (`en`), French (`fr`), Italian (`it`), Japanese (`ja`), and Ukrainian (`uk`).
- Add string entries in alphabetical order in `cotvnc/Resources/Localizable.xcstrings` (or the relevant `.xcstrings` catalog for XIB strings) and validate JSON integrity after editing:
  ```sh
  python3 -m json.tool cotvnc/Resources/Localizable.xcstrings > /dev/null
  ```

## Legacy Objective-C Headers
- Legacy headers in `cotvnc/Source/` do not use `NS_ASSUME_NONNULL_BEGIN` / `NS_ASSUME_NONNULL_END`. Do not add `nullable` or `_Nonnull` to individual methods in un-audited headers (triggers `-Wnullability-completeness` warnings).
