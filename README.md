# DietHUD

A spike of a DHUD-style HUD for **WoW: Forever** (client 1.60.1, TOC `16001`): curved arcs either side of the character.

The look comes from a Claude Design layer pack, `docs/DietHUD_layers_v2.zip` (its `README.md` is the spec).

- **Left:** player health (inner arc) and power (outer arc). A druid in a form also gets a thin **mana** arc inside the health arc.
- **Right:** target health and power, hidden with no target.
- **Health colour follows health %** along a five-stop ramp, red to orange to yellow to lime to green (a colour curve evaluated by the engine).
- **Power colour follows power type**, so a druid's arc and power text change with each form.
- Each arc has a dim track, a tinted fill, an additive sheen that covers only the filled part, and an outline. (The pack's 25/50/75% ticks are removed: they clashed with the dividers of the angled-edge slices.)
- **Text** under each side in Barlow Condensed SemiBold: health as current/maximum and percent, `1710 / 1710 (100%)` (or `DEAD`), power as current/maximum, `368 / 368`, in a lighter power colour, and druid mana the same way on a third line in a form. The target's power text is hidden when it is dead or an NPC using rage. Each side's **level and name** show below its values: yours under the druid mana line while that shows, the target's under the health text when it has no power text. The name is in its class colour (players) or by reaction (hostile red, neutral yellow, friendly green), grey when dead. The level comes first, as on most unit frames, in the game's difficulty colour (grey for trivial up to red), with `+` for an elite and `??` when it is too high to show.
- **Combo points:** a row of five pips in the middle of the screen, between the two sides and just under your character, while you use energy (Cat form, rogues): red for the first three points, yellow for the fourth, green for the fifth. 90% opacity in combat, 10% out of it.
- **Incoming heals** show on each health arc (yours and a friendly target's) as a paler extension of the fill above its edge. On your own arc both ends of it follow the arc's angle, like the fills; on the target's they are cut flat.
- **Key buffs and debuffs** as round icons along the outside of each arc, each spell in its own fixed place, chosen by your class. An icon shows only while its aura is up, with a countdown and a dark sweep for the time left. The lists, in order, are at the top of `DietHUD/Auras.lua`.
  - **Druid:** on your side Tiger's Fury, Clearcasting, Rejuvenation and Regrowth from the top down; on the target's side, from the top down, your own Rake, Rip, Faerie Fire, Demoralizing Roar, Moonfire and Pounce on it.
  - **Warlock:** on your side, from the top down, Shadow Trance (Nightfall's proc), Shadow Ward, Amplify Curse and the Voidwalker's Sacrifice, with Demon Armor (or Demon Skin) at the very bottom and your **Soulstone timer** above it: the stone's 30-minute cooldown, shown from when you use one on anybody until you can use another, then crossed out until you do. On the target's side, from the top down, your own Immolate, Corruption, a row of your curses fanning out from the arc (Weakness, Recklessness, Tongues, Exhaustion, the Elements, Shadow: the ones you know, in that order), a row of your banes below it (Agony, Doom, Havoc), Siphon Life and Shadow Vulnerability (Improved Shadow Bolt's proc); at the bottom, your crowd control (Fear, Howl of Terror, Death Coil, Banish or Enslave Demon).
  - **Demonic Brand** (warlock, with the Demonology talent): a larger icon in the middle of the screen, just under your character, while Searing Pain's brand is on the target. Its yellow number is how many of your demon's empowered attacks are left. While you are fighting an enemy target with your demon alive and there is no brand, it shows greyed and crossed out: time to cast Searing Pain.
  - **Every class:** the standing buffs at the bottom of your side, after your class's own (Mark of the Wild, then Thorns above it). Other classes get no target icons yet.
  - **Reminders:** an aura you maintain shows as a faded, crossed-out icon in its place while it is not up, if you know the spell: Demon Armor, Soulstone (nobody has yours and you could use one now), Immolate, Corruption, each curse and bane, and Siphon Life for a warlock, Mark of the Wild and Thorns for a druid. In the curse and bane rows, every icon is crossed out while none of that row is up; while one is up, the others are greyed with no cross. The target's reminders show only while it is alive and can be attacked. `remind = true` in `DietHUD/Auras.lua` marks which.
  - While you have a pet, your icons beside its arcs (the standing buffs at the bottom) move sideways, out past them, at the same height.
- **Pet bars:** while you have a pet, two arcs outside your power arc show its health (inner, coloured by the health ramp) and its power (outer, coloured by power type). They are 80% of your own bars' width and 40% of their length, along the bottom of your bars, with their lowest point level with your power arc's. Angled fill edges like your bars, with dividers while you have a target; no text.
- **Angled fill edges** on the health, power and mana arcs (both sides): each fill's moving edge follows the arc's angle instead of being cut flat. **While you have a target,** faint dividers also split each fill into 16 segments; with no target there are no dividers.
- **Cast bars:** yours is a thin arc just inside the mana arc while that shows (Bear and Cat), otherwise in the mana arc's place; the target's sits just inside its health arc. Gold for casts, which fill up; teal for channels, which drain. Shown only while casting.
- **Opacity:** 1.0 in combat, 0.8 out of combat with a target, otherwise 0.5 while you are recovering (your or your pet's health, power or mana changed in the last six seconds) and 0.2 once everything has settled. The bar graphics sit at 90% of that; the text does not. The combo pips have their own opacity (above).

It exists to prove the approach works under Forever's *secret values*: health and power APIs return opaque values (in and out of combat) that addon code cannot do maths on, compare or read back. Each arc is a vertical `StatusBar` with an arc-shaped texture, and values go straight from the unit API to widget calls: `SetMinMaxValues` / `SetValue` (which crops the texture), `SetFormattedText` for the text, and `SetStatusBarColor` with a colour from `UnitHealthPercent(unit, true, colourCurve)`.

Not built yet: config UI (which auras show is edited in `Auras.lua`), status icons (space reserved above each side), shortened large numbers (`12.3K`).

## Layout

| Path | What |
| --- | --- |
| `DietHUD/` | The addon itself; this folder is what the game loads. |
| `DietHUD/Core.lua` | Chat output, secret-value check, once-only error logging, `/diethud`. |
| `DietHUD/HUD.lua` | The arcs and their event handling. |
| `DietHUD/Auras.lua` | The buff and debuff icons (engine aura frames; no aura data is read in Lua). |
| `DietHUD/Diag.lua` | `/diethud diag`. |
| `DietHUD/Textures/` | Arc layers converted from the design pack: `*_track`, `*_fill` (tinted at runtime), `*_sheen` (additive), `frame_*` and `mana_frame_left`. |
| `DietHUD/Slices.lua` | Generated by `tools/import_design.py`: where each fill slice sits and when it fills, per bar. |
| `DietHUD/Fonts/` | Barlow Condensed SemiBold and its licence (SIL Open Font License; keep `OFL.txt` with the font). |
| `docs/DietHUD_layers_v2.zip` | The design pack: SVG and PNG layers plus the layout spec. |
| `tools/import_design.py` | Converts the design pack's PNGs to the TGAs in `DietHUD/Textures/`. |

Only `DietHUD/` is linked into the game, so the repository's `.git` stays outside the WoW install (see `AGENTS.md` for why that matters).

The repository is public on GitHub as [`MartinDoyleUK/wow-addon-diet-hud`](https://github.com/MartinDoyleUK/wow-addon-diet-hud). Pull requests run `ci-ok` (`.github/workflows/ci.yml`): a Lua 5.1 syntax check of the addon, a Python syntax check of `tools/`, and a check that `AGENTS.md` is the only agent instruction file.

## Install

Copy the `DietHUD/` folder into the game's `_forever_\Interface\AddOns\`. For development, link it instead, so edits are live after `/reload`. From Windows `cmd`:

```
mklink /J "<WoW folder>\_forever_\Interface\AddOns\DietHUD" "<this repository>\DietHUD"
```

Link only `DietHUD/`, never the repository root: the Battle.net launcher's permissions check fails on git's read-only files.

On this client `/reload` is enough, even for a brand-new addon folder: DietHUD (its Lua and its new textures) first loaded on a `/reload` with no restart. If a change ever doesn't show after `/reload`, fully restart the client.

## Food and drink macro

`/diethud feed` makes a character macro, `DietFeed`, to drag to your action bar. Out of combat DietHUD rewrites it as things change, so one press eats only while your health is below full, drinks only while your mana is, does both if both are, and does nothing if neither is. It skips whatever you are already eating or drinking. Holding Shift, or a right-click, uses both anyway.

DietHUD only rewrites a `DietFeed` macro whose second line is `#DietHUD` (the game ignores it) and whose other lines are ones it writes. Any other macro of that name is left alone, with a note in chat.

- **Which item:** the one that restores the most, conjured first on a tie. Well Fed food is used only when there is no plain food, and raw fish last. One item that restores both is used alone when you need both. Potions, bandages and percentage foods are not used.
- **"Below full" is a guess from regeneration,** because health and mana are secret: a bar that keeps changing is not full, and one quiet for four seconds is (longer for mana after a cast). There is no way to use a percentage such as 90%.
- **Life Tap** drops the water at once, on the assumption that it filled your mana. If it did not, the next tick of mana regeneration brings the water back.
- Tooltips are read in English only.

## Commands

| Command | Does |
| --- | --- |
| `/diethud diag` | Reports which unit APIs return secrets, whether widgets accept them, and which colour-curve APIs exist. Also reports what aura data is readable and whether the engine's own aura frames can be created and placed (groundwork for buffs and debuffs). Never prints a secret value. Run out of combat, it reruns itself 1.5 s after you next enter combat. Each run is saved to `DietHUDDB.diag`; the newest six are kept across reloads. |
| `/diethud feed` | Makes the `DietFeed` macro (one character macro slot) if it is missing, and says which food and water it would use and whether it thinks you are below full. |
| `/diethud errors` | Lists this session's errors with repeat counts. Each distinct error is printed to chat once only; its first stack is saved to `DietHUDDB.errors` (the last earlier session that had errors is kept in `DietHUDDB.previousErrors`). |

Saved runs are in `WTF\Account\<account>\SavedVariables\DietHUD.lua` after logging out or `/reload`.

## Updating textures from a new design pack

```
python3 tools/import_design.py [path/to/DietHUD_layers_vN.zip]
```

Needs ImageMagick's `convert` (used only to read and resample; the script writes the TGAs itself, because ImageMagick's TGA writer flips raw input upside down). Each bar's fill and sheen are cropped to that bar's span (the pack's per-bar insets), and every layer is resampled to 256 x 1024 so the game never depends on non-power-of-two support; the game stretches each texture back to its frame. If the pack's geometry changes, update the layout numbers at the top of `DietHUD/HUD.lua` and `BAR_CROP_PX` in the script to match. It also makes the deliberate departures from the pack: removes the frame ticks, moves the druid mana arc inside the health arc (remapping its art radially and redrawing its outline in the pack's style), adds the two cast bar lanes and the pet's two arcs (the bottom 40% of the bars' length, `PET_LENGTH`, each on its own canvas moved down so it fits; the shift and inset go into `DietHUD/Slices.lua`), and builds the angled-edge slices for health, power, mana and the pet's arcs: each fill cut into 16 wedges along radial lines, a mask per wedge with a slanted top edge, faint dividers drawn into the slices and into a second, "divided" version of each sheen (`DIVIDER_STRENGTH` sets their contrast), and `DietHUD/Slices.lua` with their placement. `/reload` to see the result.

## Licence

MIT (`LICENSE`), except the Barlow Condensed font in `DietHUD/Fonts/`, which keeps its SIL Open Font License (`DietHUD/Fonts/OFL.txt`). The bag scan in `DietHUD/Feed.lua` is adapted from AutoFeed, also MIT (`DietHUD/AutoFeed-LICENSE.txt`, which must ship with it).
