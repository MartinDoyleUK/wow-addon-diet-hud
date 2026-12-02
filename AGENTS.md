# Agent instructions: DietHUD

A World of Warcraft addon for **WoW: Forever** (client 1.60.1, TOC `Interface: 16001`, the modern Midnight engine). MIT licensed; the font keeps its own SIL Open Font License. Changes go through pull requests, and the `ci-ok` check must pass.

Durable lessons (which APIs return secrets, why the art is built the way it is, what was tried and failed) are in `docs/NOTES.md`: read it before a non-trivial change, and add a dated entry when you learn something lasting. Keep machine-specific details (local paths, account names) out of every committed file, commit message and pull request.

## Secret values

- Unit APIs return **secret values**, in and out of combat (see `docs/NOTES.md` for which). Addon code must not do arithmetic on them, compare them (including `== nil`), concatenate them, use them as table keys, or print them. Check with `ns.IsSecret(value)` (wraps `issecretvalue`) **before** any other test.
- Pass health and power values straight from the unit API to widget calls (`StatusBar:SetMinMaxValues`, `SetValue`, `FontString:SetFormattedText`, and `SetStatusBarColor` with a colour-curve result). Never read them back to compute something. `string.format` and `..` on a secret do not error but give a secret string, which only a widget can use.
- **Never print, log or save a secret value**, and never save one to SavedVariables. Diagnostics describe values in words (`secret`, `plain number`, `nil`).
- Run every event handler and slash command through `ns.Safe(context, fn, a, b)`, so each distinct error is printed once, not on every event.

## Install layout

- Only the `DietHUD/` subfolder is the addon: link or copy that folder, and nothing else, into the game's `Interface\AddOns`. Keep everything the game should not load (tools, docs) outside `DietHUD/`.
- **Never link the repository root, or put a `.git` inside `DietHUD/`.** The Battle.net launcher's permissions check walks the install folder, fails on git's read-only object files (*Permissions check failure (2118)*) and marks the game unplayable. Never create read-only files under `DietHUD/`.
- Do not touch other addons in `AddOns`, or the game's saved settings (`WTF`) while the game is running.
- Textures are 32-bit uncompressed TGA, power-of-two sizes, converted from the design pack (`docs/DietHUD_layers_v*.zip`) by `tools/import_design.py`. Never edit them by hand, and do not commit DHUD's original art.
- The design pack's README measures y **downwards** from screen centre; WoW measures it upwards. `HUD.lua` negates the pack's y values.
- `DietHUD/Fonts/OFL.txt` must ship with the font.
- `DietHUD/Slices.lua` and the `*_slice*` / `*_mask_*` textures are generated together by `tools/import_design.py`; regenerate, never hand-edit.

## Checking a change

- CI's `ci-ok` only checks that the addon's files compile under Lua 5.1 (`luac5.1 -p`) and that `tools/*.py` compiles; nothing can run the addon outside the game. So read the diff carefully, and test in game (`/reload`, `/diethud errors`).
- **An in-game check comes before merging** a change to how the HUD looks or behaves: a passing `ci-ok` says nothing about either.
- **Changing or deleting texture files while the game runs** makes any not-yet-cached texture draw as a solid green box until `/reload`. `/reload` after a texture change, and don't read a green box as a format problem until then.
- `/reload` picks up new and changed files, including a new addon folder (seen 2026-11-30). If a change does not show, a full client restart is the fallback.
