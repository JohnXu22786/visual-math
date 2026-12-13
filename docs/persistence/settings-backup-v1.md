# Visual Math app settings backup, version 1

The example app exports a ZIP archive containing `manifest.json` and one
versioned `.vm` drawing document per entry under `drawings/`. The manifest has
`format: "visual-math-settings-backup"`, integer `version: 1`, the app settings
(`language`, `theme`, and `mathematicalInput`), and a `drawings` list containing
each document's name and ZIP path. Drawing contents retain the existing `.vm`
format unchanged.

Import validates the archive version, settings values, entry paths, and every
drawing before showing the restore confirmation. Existing documents are never
overwritten; a conflicting restored drawing is saved with the first available
`(restored N)` suffix. The user confirms restore before any data changes.

The Settings page also offers a two-step confirmation before deleting all saved
drawings and resetting language, theme, and math input settings. Desktop uses
the platform file dialogs. Android and iOS use the native share sheet to save or
share the ZIP. On web, import uses the browser upload picker and export
downloads the ZIP.
