# Notes

Durable things learned while building DietHUD. Newest last.

## 2026-11-30: spike set-up

- **Forever's TOC suffix is `_Camelot`.** Multi-flavour addons ship `*_Camelot.toc` files with `## Interface: 16001` (EnhanceQoL and Plater do). DietHUD only targets Forever, so a plain `DietHUD.toc` is enough.
- **Forever-aware addons (EnhanceQoL, Plater) already use the Midnight secret-value API**: `issecretvalue`, `canaccessvalue`, `issecrettable`, `C_CurveUtil.CreateCurve` / `CreateColorCurve`, `UnitHealthPercent(unit, usePredicted, curve)`, `CurveConstants.ScaleTo100`, `Enum.LuaCurveType`, `SetAlphaFromBoolean`, `C_StringUtil`. They guard each one, so presence in their code does not prove presence in this client; `/diethud diag` checks.
- **The repository's `.git` must stay out of the game folder**, which is why only `DietHUD/` is linked (see `AGENTS.md`).
- **`/reload` loads a brand-new addon folder on this client.** The assumption was that a new folder needs a full restart; DietHUD, textures included, loaded on the first `/reload` after it was linked, with no errors.

## 2026-11-30: first `/diethud diag` results (client 1.60.1.71139, open world, no instance)

- **Secrets apply out of combat too.** The out-of-combat run and the run 1.5 s into combat were identical, so nothing should assume values are plain out of combat.
- **Secret:** `UnitHealth`, `UnitHealthMissing`, `UnitHealthPercent`, `UnitGetTotalAbsorbs`, `UnitGetIncomingHeals`, `UnitPower`, `UnitPowerMissing`, `UnitPowerPercent` for both player and target; `UnitHealthMax` and `UnitPowerMax` **only for the target** (plain for the player).
- **Plain:** `UnitExists`, `UnitIsDeadOrGhost`, `UnitAffectingCombat`, `UnitCanAttack`, `UnitReaction`, `UnitName`, `UnitLevel`, `UnitClass`, `UnitPowerType` (so colour by power type and show/hide by target are safe).
- **Widgets accept secrets:** `FontString:SetText` and `SetFormattedText("%d", secret)` accept them (`GetText` then returns a secret); `StatusBar:SetMinMaxValues` / `SetValue` accept them (`GetValue` returns a secret). In Lua, `string.format` and `..` with a secret **do not error**: they return a secret string. Text on the arcs is therefore possible; measuring or comparing it is not.
- **Colour curves exist and work:** `C_CurveUtil` has `CreateColorCurve`, `CreateCurve`, `EvaluateColorFromBoolean`, `EvaluateColorValueFromBoolean`, `EvaluateGameCurve`; `CurveConstants` has `Reverse`, `ReverseTo100`, `ScaleTo100`, `ZeroToOne`; `Enum.LuaCurveType` has `Cosine`, `Cubic`, `Linear`, `Step`. `UnitHealthPercent("player", true, colourCurve)` returns a colour object with secret components, and `StatusBar:SetStatusBarColor(colour:GetRGB())` accepts them.
- **Widget helpers present:** `SetAlphaFromBoolean` (StatusBar and Texture), `SetVertexColorFromBoolean` (Texture), and `HasSecretValues` / `HasSecretAspect` / `IsPreventingSecretValues`. All eight secret helper globals exist, plus `C_Secrets`, `secretwrap` and `dropsecretaccess`.
- No errors in either run, or in the HUD during the fight; all four arcs tracked correctly in combat.

## 2026-11-30: colour and text added

- **Health colour by percentage** uses `C_CurveUtil.CreateColorCurve` (red 0, yellow 0.5, green 1) through `UnitHealthPercent(unit, true, curve)`, then `SetStatusBarColor(colour:GetRGB())`, as proven by the first diag.
- **Text** uses `SetFormattedText("%d%%", UnitHealthPercent(unit, true, CurveConstants.ScaleTo100))` for health and `SetFormattedText("%d", UnitPower(...))` for power. The diag now also probes whether `AbbreviateNumbers`, `AbbreviateLargeNumbers` and `BreakUpLargeNumbers` accept a secret, and lists `C_StringUtil`, for shortening large numbers later.

## 2026-12-01: design pack v2 applied

- **The pack's coordinates are y-down** (its status icons sit "above" at y -184 to -164, and the text at +245 to +285 is below the canvas at +222), so `HUD.lua` negates them.
- **The per-bar insets are done by cropping the art, not with `SetTexCoord`.** A StatusBar rewrites its texture's coordinates as it fills, so the README's `SetTexCoord` suggestion would not stick. `tools/import_design.py` crops 19 px (health) and 7 px (power) from the top and bottom of each fill and sheen, and `HUD.lua` insets those StatusBars by 9.5 and 3.5 units. A composited check put the 50% fill cut exactly on the 50% tick.
- **Every layer is resampled to 256 x 1024.** The pack is 256 x 768, which is not a power of two, and the cropped fills are 730 and 754 px tall. It is not proven that this client needs power-of-two textures, but the stretch costs nothing because the game maps each texture onto its frame anyway. The cost is size: 18 uncompressed TGAs of 1 MB each.
- **Barlow Condensed SemiBold** came from `google/fonts` (`ofl/barlowcondensed`), with its `OFL.txt`.
- **Child frames always draw above their parent**, so the outline and text sit on an overlay frame 3 levels above the side frame, above the fill (+1) and sheen (+2) StatusBars.
- **Druid mana** relies on the player's `UnitPowerMax(player, Mana)` being plain (the first diag showed this) to decide whether to show the arc. The value itself goes straight to the bar.
- **Not built from the pack:** the combo point pips, the cast lane and the status icon slots.
- **Swapping texture files while the game runs shows solid green boxes.** The old `arc_*` textures were deleted while the game was running. The left side kept drawing from memory, but the target side reloads its textures each time it reappears, found the files gone, and drew the whole right canvas as the green missing-texture placeholder until `/reload`. Not a bug in the build. After changing textures, `/reload` before judging them.
- **In-game confirmation of the colour curve and text** (same screenshot, previous build): at 76% health the player's arc was lime, which is right for the old green-yellow-red curve, and `76%` / `72` rendered under it. So `SetFormattedText("%d%%", <secret percent>)` works.

## 2026-12-01: angled fill edge (experiment) and combo points

- **ImageMagick's TGA writer flips images upside down.** It marks rows as bottom-left origin but writes them top first. The arc art is symmetric top to bottom, so the first v2 textures were upside down without it showing. `tools/import_design.py` now uses ImageMagick only to read and resample, and writes the TGAs itself in the format the first placeholders proved in game.
- **How the angled edge works.** A StatusBar can only cut flat, and the addon cannot read the value to place an angled cut. So the player's health fill is cut into 16 wedges along radial lines through the circle centre. Each wedge is its own StatusBar covering only its rows, fed the health percentage over its own range, with a mask pinned to the top of its fill. Each mask's slanted edge follows the radial line at the middle of its wedge. A full wedge's top is radial in the art itself, so wedges meet along radial seams.
  - The edge for a value is the radial line whose highest point across the band sits on the flat cut: the outer corner above the circle's centre line, the inner corner below it. So the angled edge never needs to show anything above the cut.
  - Each wedge also takes 1.5 units of pixels below its lower seam, so it overdraws the wedge beneath and texture filtering cannot open a hairline at the seam. Wedge boxes are padded with transparent rows to 64 px, so the slice art is used pixel for pixel.
  - Offline simulation against the ideal radial edge: 5 to 22 of 22,676 solid pixels differ at most values, and 98 near 6%, where the fixed mask angle is furthest from the true angle (at most 1.6 units, at the very ends).
  - **Unproven:** whether Forever lets a mask be pinned to a fill whose size comes from a secret value. `/diethud diag` now reports this.
- **Combo points** use one StatusBar per pip spanning (index - 1) to index, fed the combo count, so a pip is empty or full without Lua comparing the (possibly secret) count. The diag now reports whether `UnitPower(player, ComboPoints)` is secret.

## 2026-12-01: deliberate departures from the pack

- **Frame ticks removed.** The 25/50/75% ticks clashed with the dividers between the angled-edge slices. `remove_ticks` rebuilds the rows around each tick from the same radius a little further along the arc, where the frame is only the band's outline.
- **Druid mana moved inside the health arc,** from radius 598-606 to 549-557 units, with the pack's 3-unit gap. This takes the cast lane the pack reserved at 551-557; a cast bar will need its own place. The fill, track and sheen are remapped radially, keeping each point's angle so the ends stay on the shared end line. The outline is redrawn by `draw_outline` in the pack's style, because the pack's version is clipped at the canvas edge, and those clipped ends would land inside the canvas once moved. The drawer matches the pack's own mana outline to 0.3% RMSE. The mana inset is now 15.5 units (31 px).
- **Combo points moved to the player's side,** at the pack's pip positions measured from the left canvas's outer edge. They sit outside the power arc, in the space the mana arc used to have.

## 2026-12-01: cast bar, and slices and dividers on every bar

- **Cast bar.** It is driven by `UnitCastingDuration` / `UnitChannelDuration` duration objects passed to `StatusBar:SetTimerDuration`, the pattern EnhanceQoL's Forever castbars use, so the cast times never pass through Lua. Every cast event just re-reads `UnitChannelInfo` / `UnitCastingInfo`, so a failed second attempt during a cast leaves the running bar alone. It has two lanes: `cast_inner` (540-546 units, inside the mana arc, used while mana shows) and `cast_outer` (551-557, the pack's original cast lane, otherwise).
  - At radius 540 the arc's ends cross the canvas's inner edge, so `cast_inner` is drawn on its own canvas shifted 16 units inwards (`BAR_SHIFT` in `HUD.lua`, the third `THIN_BARS` value in the script).
  - The cast bar is **not sliced**: `SetTimerDuration` drives one StatusBar's whole range, so it cannot be split across slices.
- **Slices and dividers on every bar.** Health and power on both sides and the mana arc are sliced. Their power fills use `UnitPowerPercent(unit, powerType, false, CurveConstants.ScaleTo100)`, the call EnhanceQoL makes. The segment dividers first seen on the health experiment were never drawn on purpose. They are now drawn into the fill (darkened 30%, `DIVIDER_STRENGTH`) and the sheen (alpha dimmed by the same amount), 1 unit wide, just below each seam, so their contrast is set rather than accidental.
  - If whatever made the original dividers visible is still there in game, the health arc could show them doubled; check that first if the dividers look heavier than expected.
- **Right-side art is not an exact mirror of the left** (about 2,800 pixels differ per layer, probably grain and antialiasing), so each side is sliced from its own art. The slice boxes come out identical, so `Slices.lua` keeps one placement per bar.
- **Texture weight:** about 190 files and 42 MB, mostly 1 MB uncompressed TGAs. Fine locally (git compresses them to a few MB); worth shrinking (smaller masks, or BLP) before any release.

## 2026-12-01: fainter dividers, target cast bar

- **Dividers lightened** from 30% to 12% darkening (`DIVIDER_STRENGTH = 0.12`): the aim is "just a hint".
- **Target cast bar** in the `cast_outer` lane (551-557 units) on the right, just inside the target's health arc. The art is the left lane mirrored. It uses the same duration-object mechanism and events as the player's, registered for both units; a newly selected target is checked for a cast already in progress.

## 2026-12-01: dividers too strong when faded, and why

- **The cause: overlapping slices.** Each slice overdrew 1.5 units of the slice below its seam, so that strip was drawn twice. At full opacity that changes nothing, but faded (bar opacity 0.36 with no target), two translucent layers stack to 0.59, a bright line at every seam. That strip was also most of the "segment dividers" first seen on the health experiment, which is why they looked accidental.
- **The fix: no overlap** (`SLICE_OVERLAP_UNITS = 0`), so every pixel is drawn once, and the dividers are centred on the seams. A simulation with per-slice bilinear downscaling (0.7x) showed the dividers keep the same strength from faded (0.36) to targeting (0.72).
  - Even at `DIVIDER_STRENGTH = 0`, the seams show as a faint hairline, because filtering at the slice edges lets a little track through. So the drawn divider is set to 0.1, a hint on top of that.

## 2026-12-01: dividers are light lines again, on purpose

- The **light** dividers (the old overlap strip, which read as a lighter line) were preferred to the dark ones that removing the overlap left: the dark ones are the filtering hairline plus the darkening.
- **Dividers are now white lines drawn into the sheen** (`DIVIDER_GLOW = 0.2`, across the band's width). The game adds the sheen on top of the fill, so the line is lighter than the fill at any opacity, and because nothing is drawn twice it scales with the HUD's fade. The fill itself is no longer darkened.
- **The sheen is now sliced with the fill**, with the same masks, so its highlight and the dividers follow the angled edge and never show past the fill. That is 16 more StatusBars per sliced bar.
- Simulated with per-slice filtering at 0.36, 0.72 and 0.9 opacity: the same light line at each. A trace of the dark filtering hairline can still show where the light line is thinnest.

## 2026-12-01: dividers only with a target

- In game, removing the slice overlap left dark notches at the seams (seen in a screenshot), stronger than the simulation predicted. Most likely the masks' approximate angle trims the corner of each full slice, and the overlap had been covering that. The light-line version did not hide them.
- **The decision: no dividers with no target, and the original dividers with one.** So the textures are back, byte for byte, to the version preferred at targeting opacity (1.5-unit overlap, 12% darkening, sheen dimmed at the seams). HUD.lua now shows a sliced bar's slices and its "divided" sheen only while a target exists, and otherwise its plain fill and plain sheen. The plain fill has no seams, so a faded HUD has no bright lines.
- **Trade-off:** with no target the fill's moving edge is flat again (the plain fill is cut by a horizontal line). The angled edge comes back with the dividers.

## 2026-12-02: second `/diethud diag`, combo row, incoming heals

- **Diag results** (out of combat, and 1.5 s into a fight with a hostile target):
  - `AbbreviateNumbers`, `AbbreviateLargeNumbers` and `BreakUpLargeNumbers` all accept a secret and return a secret, so `12.3K`-style text is possible.
  - A mask pinned to a secret-filled bar is accepted (and the angled edge works in game).
  - `UnitPower(player, ComboPoints)` is **plain**. The pips still feed it to StatusBars, which costs nothing.
  - Cast duration APIs and `StatusBar:SetTimerDuration` are present.
  - `UnitGetIncomingHeals` is secret for the player and **nil for a hostile target**. A hostile target's power, max power and power percent were plain out of combat and secret in it.
- **`Frame:SetIsFrameBuffer` crashes the Forever client** when anything in the buffered frame changes (other Forever addons' source comments record `ASSERT(flattenedBatch != nullptr)` and `CSimpleRender.cpp` asserts). So true group opacity is not available to fix the doubled slice seams when the HUD fades; the angled edge with no target needs another way.
- **Combo points moved to a row in the middle**, centred between the sides at the screen centre. The row has its own opacity: 0.9 in combat, 0.1 out of it.
- **Incoming heals** use the anchoring pattern EnhanceQoL's Forever unit frames use: regions anchored to a StatusBar's fill texture (whose size comes from a secret) plus `SetClipsChildren`. An invisible StatusBar fed the incoming heals is pinned to the health edge, and a clip frame between the edge and its top shows the health arc's own art in a paler colour. The heal amount comes from `CreateUnitHealPredictionCalculator` / `UnitGetDetailedHealPrediction` where present, otherwise `UnitGetIncomingHeals`.

## 2026-12-02: angled edge with no target ("smooth" slices); combo row under the character

- **The angled edge is wanted with no target too.** Group opacity (`SetIsFrameBuffer`) crashes Forever, so the fix is a second slice set for no target, `*_smooth_slice*`: no overlap (nothing drawn twice, so no bright seams when faded) and no dividers. The divided set and its textures are byte-for-byte unchanged.
- **Root cause of the dark notches seen without the overlap** (found offline): below the circle's centre line, each slice's mask (the radial line at the slice's middle) is steeper than the slice's own top seam, so on a full slice it trims a sliver off the seam's outer end. Above the centre line the middle line clears the seam. The smooth masks use the top seam's line below the centre line, and sit `SMOOTH_MASK_MARGIN_UNITS` (0.75) higher so the mask's soft edge does not dim the seam's pixels. An offline check found no full slice trimmed except the top two of each bar, where the mask cuts the bar's own end; the divided set does the same there.
- **Left to see in game:** where two translucent slices meet edge to edge, texture filtering can still leave a faint hairline (estimated at most about 9% darker at idle opacity, more at full). Renders cannot settle this (see the 2026-12-01 notes), so it needs a screenshot.
- About 16 MB more textures (160 files).
- **Combo row** moved to 165 units below the screen centre, just under the character at the default camera, and the pips are 20% bigger (34 units, 38 apart).

## 2026-12-02: public on GitHub

- **The repository is `MartinDoyleUK/wow-addon-diet-hud`**, MIT licensed, with the font under its own OFL. It was published as a single initial commit; the earlier working history is not public, so these notes cite no commit hashes.
- `ci-ok` is a Lua 5.1 syntax check (`luac5.1 -p`), a Python syntax check of `tools/`, and a check that `AGENTS.md` is the only agent instruction file.

## 2026-12-02: everything confirmed in game; target name

- **Confirmed in game:** the smooth no-target slices (angled edge, no seam lines seen), the combo row under the character, the heal prediction and the target cast bar. Every feature built so far is now confirmed.
- **Target name** on the target side's third text line (the line the player side uses for druid mana). `UnitName`, `UnitIsPlayer`, `UnitClass` and `UnitReaction` are plain for the target (diag), so the colour logic compares them after `ns.IsSecret`; a secret would fall back to the plain text colour. When the power text is hidden (dead, or an NPC using rage) the name moves up to the second line, under the health text.

## 2026-12-03: coloured combo points; aura groundwork

- **Combo pips are coloured by position:** red for points one to three, yellow for four, green for five, in the health ramp's colours.
- **Why auras need the engine's own frames.** Forever-aware addons (EnhanceQoL) treat aura data as unreadable whenever `C_Secrets.ShouldAurasBeSecret()` is true, and show auras through an `AuraContainer` frame from the load-on-demand `Blizzard_AuraContainer` addon instead: the engine fills it, so no aura data passes through Lua.
  - A container takes `SetUnit`, and `AddAuraSlot(key, filterString, options)` returns one aura button per slot. `options.initializeFrame(button)` lets the addon place that button anywhere, which is what icons along the arcs need. `SetAuraSlotCandidateFilters(key, { includeSpellIDs = {...} })` narrows a slot to chosen spells.
  - The button draws into regions the addon supplies: `SetIcon(texture)`, `SetDurationCooldown(cooldown)`, `SetDurationText(fontString)`, `SetApplicationCount(fontString)`. The icon is therefore the addon's own texture, so it can carry a circular mask.
  - All of that is read from EnhanceQoL's code, not yet seen working here. `/diethud diag` now probes each step (and whether spell names resolve to IDs through `C_Spell.GetSpellInfo`), out of combat and in it.
- **Saved diag runs used to vanish on a second reload.** `DietHUDDB.diag` and `.errors` were emptied on every load, and the SavedVariables file is rewritten on every reload and logout, so a run survived on disk only until the interface loaded once more. Diag runs are now kept across loads (newest six), and the last session's errors move to `previousErrors`.

## 2026-12-03: aura icons should stack from the top of the arc

- **The wanted behaviour:** active auras fill from the top of the bar downwards with no gaps, not one fixed place per spell. That is an aura **group** (`AddAuraGroup`, the engine shows the first N matching auras in order), not one slot per spell.
- **The catch:** the engine lays a group's buttons out in a straight line (its flow layout), and the arc is curved (about 28 units of sideways drift over the top 130 units). Two ways to follow the arc: move each button after the engine has placed it, if the client allows that; or leave the buttons in their straight column and shift the addon's own icon texture inside each button, by an amount set from the button's place in the line. The second works only if button N of the group is always the Nth in the line.
- `/diethud diag` now makes a three-button group on the player's buffs and reports each button's creation order and position, and whether it can be moved after layout.

## 2026-12-03: aura probe results, and the aura icons

- **Diag results** (client 1.60.1.71139, open world):
  - `C_Secrets.ShouldAurasBeSecret()` is **no out of combat and yes in combat**. Out of combat every aura field is plain (name, spell ID, icon, duration, source). In combat `C_UnitAuras.GetAuraSlots` raises *Auras cannot be accessed when secret while tainted*, so nothing can read auras there.
  - `C_Spell.GetSpellInfo(name)` gives the spell ID of the rank known now (and nothing for a spell not yet learned), in and out of combat. The IDs match classic's (Rake 1822, Rip rank 2 9492, Moonfire rank 5 8927).
  - `CreateFrame("AuraContainer", nil, parent, "CustomAuraContainerTemplate")` works, and `AddAuraSlot`, `SetUnit`, `SetEnabled` and `UpdateAllAuras` are accepted **in combat too**.
  - Inside `initializeFrame` a button accepts placement, `SetIcon(our texture)`, a mask on that texture and `SetDurationCooldown(our cooldown)`. **Outside it the button is off limits:** `IsShown` returns a secret out of combat, and in combat any call on the button fails with *Attempt to access forbidden object*. So a button gets all its set-up in `initializeFrame` and is never kept or touched again.
  - `GetAuraGroupFrame(key, N)` returned the Nth created button while no aura was assigned, which says nothing about where a shown aura's button sits (see below). Ten were created although `maxFrameCount = 3` was passed in the options, so `SetAuraGroupMaxFrameCount` is also called. Out of combat a button could be moved after creation, but its position read as unset before that, so whether the engine's layout later overrides a manual position is unknown; the icons do not rely on it.
- **The icons follow the curve, one fixed place per spell.** Each side has a container with one aura **slot** per spell (`AddAuraSlot` with that spell's IDs). A slot has a single button, which the engine shows while the aura is up; in `initializeFrame` it is pinned to an anchor frame of the addon's own that sits on a circle just outside the power arc. Places run from the top down in the order the spells are listed in `Auras.lua`, so an aura that is not up leaves a gap.
  - **Why not icons that stack with no gaps:** that is an aura group, which the engine lays out in a straight line (its flow layout). Bending it would need each icon shifted sideways by its place in the line, and a button cannot know its place: the engine's frame provider hands buttons out from the end of a pool (so creation order is not line order), and a group keeps an aura's button when that aura moves up the line (`Blizzard_AuraContainerFrameProviders.lua` and `Blizzard_AuraContainerGroups.lua` in the published interface source; pointed out in review). A button is also untouchable after `initializeFrame`. Several slots with one filter do not stack either: each slot picks its own best aura, so they would all show the same one. A straight stacking column was built and seen in game first; the curve was preferred.
  - The round icon is the addon's own texture cut with a mask, with a ring and a round cooldown sweep; the mask and sweep are the combo pip's disc and the ring is the empty pip, so no new art was needed. The buttons have the mouse disabled: the HUD is click-through.
- **Which auras:** spell IDs only (`candidateFilters.includeSpellIDs`, a set). `Auras.lua` lists every rank's ID and also looks the names up in the spellbook, refreshed on `SPELLS_CHANGED`, so the rank known now is covered even if a listed ID is wrong. Clearcasting and Pounce's bleed are not spellbook spells, so they rely on their listed IDs (16870; 9007, 9824, 9826).
- **First look in game (screenshot, two debuffs on a target in combat):** the icons show, are round with their ring, carry the countdown number and the sweep, and stack from the top. They were too small at a 22-unit disc, so the disc is now about 32 units (`ICON_SQUARE = 44`). That look was of the straight stacking column; the switch to fixed places along the curve came after it.
- **Fixed places along the arc, seen in game:** the target's debuff icons show in their places on the arc in combat, and Rejuvenation shows in its place on the player's side. With no chosen buff up, the player's side is simply empty, which at first read as "buffs not working"; Mark of the Wild and Thorns were then added so the standing buffs show too, and moved to the bottom of the arc (Mark of the Wild lowest, Thorns above it) so the short buffs keep the top. No addon errors were saved in these sessions.
- **Icon and countdown sizes:** the default cooldown numbers crowded the round icons, so the icons grew again (disc about 36 units, `ICON_SQUARE = 50`) and the countdown uses the HUD's own font at 17 units through `Cooldown:SetCountdownFont` with a named font object.

## 2026-12-03: angled ends on the incoming-heal overlay (player's side)

- **The aura icons are confirmed in game** in their final form: fixed places along the arcs, standing buffs at the bottom of the player's arc, the larger icons and the smaller countdown in the HUD's font.
- **The flat heal overlay looked wrong next to the angled fills,** so the player's side now draws it as wedge slices like the health fill: one StatusBar per slice with the slice's slanted mask on its own moving edge (the heal's top), plus an inverse mask (`health_mask_left_inverse_slice*`, generated by `tools/import_design.py`) pinned to the health edge (the heal's bottom).
- **The sum the addon cannot do.** A slice must fill up to health + heals, and both are secret. Instead each slice is fed the heals alone and its range is shifted by the health: `SetMinMaxValues(maxHealth * (low - p), maxHealth * (high - p))`, where the two bounds are the results of evaluating straight-line curves (`C_CurveUtil.CreateCurve`, two points) with `UnitHealthPercent(unit, true, curve)`. The curves have the maximum health baked in, so they are rebuilt when it changes.
  - That needs the maximum health as a plain number: true for the player, not for the target (secret). The target's side keeps the flat overlay, and so does the player's if the maximum ever reads as secret.
  - Slices wholly below the health come out "full" and are hidden only by the inverse mask, which is why that mask sits `HEAL_EDGE_GAP` above the health edge: with no heal coming, exactly complementary masks would share soft edge pixels and leave a faint line.
- **First look in game:** the owner cast heals on himself with this build and reported the overlay looked right; a screenshot is still to come, so the fine detail (the join with the health edge, no stray line when no heal is coming) is not yet checked closely. Three things this build relies on had not been used here before: a custom number curve passed to `UnitHealthPercent` (colour curves and `CurveConstants.ScaleTo100` were already proven), a secret minimum in `SetMinMaxValues`, and a mask pinned to another StatusBar's texture. If the overlay ever misbehaves, start with those.
- A flat overlay on the target's side was accepted as the price of its secret maximum health.
- **Idle opacity halved:** out of combat with no target the HUD is now at 0.2, down from the design pack's 0.4, by request. The bar graphics sit at 90% of that (0.18), where the smooth slices' seams should be even fainter than at 0.36.
- **"Brighter while a bar is below full" cannot be tested directly.** The request was 0.5 opacity with no target whenever one of the player's bars is below 100%. The values are secret: Lua cannot compare one with its maximum. The engine can turn a single percentage into an opacity (a Step curve result passed to `SetAlpha`, as EnhanceQoL's mana overlay does), but nested frames only multiply opacities, which gives "all of" and never "any of", so several bars cannot be combined that way either.
  - What is built instead: the HUD counts as **recovering** for six seconds after any `UNIT_HEALTH` or `UNIT_POWER_FREQUENT` for the player. Out of combat a bar below full keeps regenerating, so it keeps firing; a full bar stops. A rage bar that has drained to nothing also stops, which is the wanted result even though it is "below 100%". The six seconds cover the pause in mana regeneration after a cast, and mean the HUD stays bright for six seconds after everything is full.

## 2026-12-08: pet bars

- **Two arcs for the pet**, health then power, outside the player's power arc: 606-618.8 and 621.8-634.6 units, 12.8 units wide (80% of the player's 16), 11 units out from the power arc and 3 apart. Built from the pack's mana art like the cast lanes, with their own outlines, and sliced like the mana arc but into 6 slices, not 16, so the dividers come at about the same spacing as on the player's bars.
- **40% of the player's bars' length, along the bottom.** They end on the bars' shared end line at the bottom (about 18.5 degrees below the circle's centre line) and run up 40% of the angle the bars cover (`PET_LENGTH`, `PET_ENDS`). `remap_band` fills each half of a pet arc with the mana art at the same angle from the art's nearer end, so both ends keep the pack's antialiasing (the art is the same all along the arc in between; checked by sampling it).
- **Each pet arc has a canvas of its own, moved down.** At radius 634.6 the shared end line's outer corner is about 9 units below the canvas's bottom. `pet_canvas` moves each arc's canvas down so the arc's vertical span sits in its middle (about 120 units), which keeps the fill and sheen crop symmetric like every other bar's. The shift and inset are generated into `ns.barCanvas` in `Slices.lua`, so `HUD.lua` has no hand-copied numbers for them. `Band` now takes the circle centre's height on its canvas and its slice count.
- **Rerunning the script left every other texture byte for byte the same,** after the outline and remap functions were generalised to take end angles and a vertical shift.
- **The player's aura icons beside the pet's arcs move out past them** while they show (icon circle radius from about 620 to 659), and back when the pet goes. Today that is the two standing buffs at the bottom; an icon moves if its ring would reach below the arcs' top end. The icons' anchors are the addon's own frames, so `Auras.lua` can move them at any time; the engine's buttons are pinned to them and follow.
- **First version, seen in game and changed on request:** two 6-unit arcs, 3 units out from the power arc, nearly the full length (ending at 16 degrees). The request was more separation, a third of the length, aligned with the bottom of the player's bars, and a little wider but not as wide as them. That version (10 units wide, 8 units out, a third of the length) was then moved 3 units further out, and then made 80% of the player's bars' width and 40% of their length, each on request.
- **Events:** `RegisterUnitEvent` takes at most two units and the main frame already has player and target, so the pet's events (and `UNIT_PET`, for the owner) are on a frame of their own. A change in the pet's health or power also counts towards "recovering" (the 0.5 idle opacity).
- **Not yet known:** which pet values are secret. The bars do not depend on it (every value goes straight to a widget, and `UnitPowerType` falls back to grey if secret), but `/diethud diag` now probes the pet as a third unit; run it with a pet out.
- **Seen in game (2026-12-09), final layout:** the owner reloaded with a pet out and confirmed it looks right. The saved error log (`DietHUDDB.errors`, written on that session's reload) was empty. Not specifically checked: the bottom icons moving out while a pet is summoned or dismissed in combat; if they ever misplace or error there, start with `ns.SetPetBarsShown` in `Auras.lua`.

## 2026-12-10: pet arcs lifted, and current/maximum values

- **The pet's arcs ended on the bars' radial end line**, so at their larger radius their bottom corner sat about 12.5 units below the power arc's, close to the text beneath (seen in game, with the text "almost overlapping"). Their bottom end is now set so the lowest point of the pair (`pet_power`'s outer corner) is level with the power arc's outer corner (`PET_BOTTOM_ANGLE` in the script, about 17.3 degrees below the centre line, from 18.5). They keep 40% of the bars' length, so their top end moves up by the same angle, and `Auras.lua`'s `PET_BARS_TOP_ANGLE` follows. Measured on the regenerated outlines: both bottoms at 381.8 units from the canvas top. Only `pet_*` textures and `ns.barCanvas` / the pet slices in `Slices.lua` changed on rerunning the script.
- **Widening the line spacing was tried first and dropped**: the lines are 20 units apart at a 20-unit font, which is tight but was not the complaint.
- **Health and power show current/maximum**, by request: `SetFormattedText("%d / %d (%d%%)", UnitHealth, UnitHealthMax, percent)` for health, `"%d / %d"` for power and druid mana, on both sides. The target's maximums are secret, the player's plain; `SetFormattedText` takes either, so the same format serves both.
- **Seen in game (2026-12-10):** the owner reloaded this build with a pet out and confirmed the lifted pet arcs, the current/maximum text and the spaced slash all look right.

## 2026-12-10: aura icons past the pet arcs keep their height

- **A standing buff overlapped the health text** with a pet out (seen in game, warlock with a pet). Icons beside the pet's arcs moved out along their own angle, from radius about 620 to 659.5, and at 16 degrees below the centre line that also drops them about 11 units: the bottom icon's ring reached about 395.7 units down the canvas, where the text starts (the wider current/maximum text now reaches under it too).
- **They now move sideways instead:** `IconPosition` takes each place's height from the usual radius and only its x from the larger one, so the bottom ring stays at about 384.7, as without a pet, roughly 11 units above the text. The radial clearance from the pet's arcs is unchanged (the ring centre is still at radius 659.5).
- **Seen in game (2026-12-10):** the owner reloaded with a pet out and the bottom buff up, and confirmed the icon now sits clear of the text.

## 2026-12-11: target level

- **The target's level goes in front of its name** (`60 Name`), by request ("whatever the norm is"): the default target frame shows the level apart from the name, and unit frame addons that join them put the level first. It is coloured with the game's own difficulty colour for you (`GetCreatureDifficultyColor`, falling back to `GetQuestDifficultyColor`), as a `|cff...|r` escape so the name keeps its class or reaction colour from `SetTextColor`. `+` marks an elite or rare elite (`UnitClassification`), `??` a level the game hides (`UnitLevel` below 1), coloured as ten levels above you. Dead targets get no level colour, so the whole line greys out.
- `UnitLevel` and `UnitName` are plain (the first diag); everything is still checked with `ns.IsSecret` first, and a secret name is shown alone rather than joined to the level.
- **Events:** `UNIT_LEVEL` (the target's level, or the player's, which changes the colour) and `UNIT_CLASSIFICATION_CHANGED`.
- **The player's own level and name** were added on the same request's follow-up, under the player's figures, with the same `UpdateName` and colours (their own level rates yellow, as level with themselves). The name takes the third line, or a fourth (`TEXT_BASELINES_Y` gained -305) while druid mana holds the third; `UpdateMana` moves it when the mana line comes or goes.
- **Seen in game (2026-12-11):** the owner reloaded and confirmed both the target's and their own level and name lines look right.

## 2026-12-15: aura lists by class; warlock debuffs

- **The aura lists are now per class** (`byClass` in `Auras.lua`, keyed by `UnitClass`'s English token, which the first diag showed is plain). Places are fixed per spell, so one list shared by every class would leave a druid's places empty on a warlock and the other way round. A class's lists come first, then the side's shared ones: the standing buffs (Mark of the Wild, Thorns), since anyone can carry them. A class with nothing on a side gets no container there.
- **One slot can stand for several spells.** A slot's `includeSpellIDs` is a set and the slot shows the aura it picks from the matches, so spells that cannot be up together share a place: a warlock's curses (one curse per warlock on a target), and the warlock's crowd control at the bottom. The icon shows which spell it is.
- **Warlock target list:** Corruption, the curse, Immolate, Siphon Life, Shadow Vulnerability (Improved Shadow Bolt's proc, listed by ID only), and the crowd control at the bottom. Drain Life, Drain Soul and Drain Mana are left out: they are channels, and the cast bar already shows them. Pet spells (Seduction, Spell Lock) are left out: their caster is the pet, which the `PLAYER` filter excludes.
- **Not yet seen in game.** Whether the engine shows the curse slot correctly for every curse, and whether the IDs listed for ranks you do not know yet are right, are unchecked; the spellbook name lookup covers the ranks you know.
- **Warlock player list:** Shadow Trance (Nightfall's proc) and Sacrifice (the Voidwalker's spell, so not in the warlock's spellbook) by ID only, Shadow Ward and Amplify Curse, and Demon Armor or Demon Skin at the bottom. That is seven places on the left at most, of the eight that fit between the top and bottom without overlapping.
- **Reminders for missing auras** (`remind = true`): a faded (0.45), desaturated copy of the icon with a red cross, under the engine's button. Lua cannot know whether the aura is up (the button is forbidden after `initializeFrame`, and aura data is secret in combat), so the reminder never hides for that: the button simply covers it while the aura is up. The reminder is its own frame, set to the side's frame level so it draws below the container (side + 4); the cross stays inside the disc so the button covers all of it.
  - A reminder shows only if you know one of the entry's `names` (its icon is the first you know, so the curse reminder shows Curse of Agony) and, on the target's side, only while the target is alive and `UnitCanAttack`. That is rechecked on `UNIT_HEALTH`, `UNIT_FLAGS` and `UNIT_FACTION` for the player and the target, cached so nothing is redone unless it changed.
  - **Expected trade-off:** below full opacity the reminder sits under a translucent real icon, so a faint cross may show through an active icon out of combat (at 0.8 opacity, about 7% of the cross). In combat the HUD is at 1.0 and the button covers it fully. To check in game, along with whether the button really draws above the reminder; if a cross shows clearly over an active icon, the button's frame level is the first suspect.

## 2026-12-15: banes and curses, a pair of places

- **Seen in game:** Corruption, Immolate and Bane of Agony icons work on the target (so the aura IDs from classic's Curse of Agony, 980 and up, are what this client's Bane of Agony uses). **Curses did not show.** Forever names Agony (and presumably Doom) a *bane*, separate from the curses, so a warlock can have a bane and a curse on one target. They shared one slot, and a slot shows only one of its matching auras, so the bane hid the curse.
- **Now two places side by side:** `Bane` (Agony, Doom, Havoc; the old `Curse of` names kept, harmlessly, in case) and `Curse` (the Elements, Weakness, Tongues, Exhaustion, Recklessness, Shadow). Which banes and curses Forever has is not checked; the name lookup ignores ones that do not exist, and Havoc's ID (80240) is Cataclysm's.
- **The pair rule, by request:** while one is up, the other's place shows a greyed icon with no cross; with neither up, both are crossed out; with both up, both show normally. Lua cannot know which is up, so the grey look is a **cover** made in each button's `initializeFrame` as a child frame of that button, placed over the partner's place: the engine shows it exactly while that aura is up. It is an opaque dark disc (to hide the reminder's cross) under a faded grey icon and ring, at the side's level + 2: above the reminders (the side's level), below the aura container (side + 4), so the partner's own button still covers it when both are up.
  - Relies on two things not yet seen here: that a child frame of a button can be given a frame level below the button's, and that a button's regions can be anchored to another frame. Both are ordinary for addon frames; if the grey state never appears, or covers an active icon, start there.
  - The cover takes the partner's reminder icon when the button is made, and a button cannot be changed afterwards, so a bane or curse learned later gets its cover on the next `/reload`.

## 2026-12-15: curses and banes as rows (replacing the pair)

- **The pair was not what was wanted.** The request, restated: Immolate then Corruption from the top, then a row of the curses fanning out sideways, then a row of the banes below it. With none of a row up, every icon in it is crossed out; with one up, the rest are grey with no cross.
- **A row is one place on the arc** (`row = { ... }` in `Auras.lua`) with an aura slot per spell. Its icons sit at the place's height, the first on the arc and each next one `ICON_PITCH` further out (sideways, like the icons moved past the pet's arcs). Spells you know come first, in list order (the order they are learned, so a new one joins the end); unknown ones wait at the end and never show. The order is redone on `SPELLS_CHANGED`; the anchors are the addon's frames, so moving them is fine.
- **The grey state is the pair's cover, generalised:** each row spell's button makes, in `initializeFrame`, a cover over every other known spell of its row, so the engine shows them while that spell's aura is up. With six curses that is five covers per button.
- A spell learned mid-session shows crossed out (or nothing) instead of greyed until `/reload`, because the buttons that would carry its cover cannot be changed after they are made.

## 2026-12-19: Soulstone timer

- **It is the stone's cooldown, not the buff.** On Forever the Soulstone is a conjured item with its own 30-minute cooldown, whoever it is used on. The buff may be on someone else, whose auras Lua cannot read in combat; the cooldown is always the player's. If the target dies and uses the stone, the timer keeps running: it says when you can use another, not whether the buff is still there.
- **`C_Container.GetItemCooldown(itemID)` works with no stone in the bags** (start, 1800, 1 for a used-up Major Soulstone). That, the item IDs (5232, 16892, 16893, 16895, 16896) and "the spell 20707 never shows a cooldown" come from another Forever addon's tested change (EllesmereUI pull request 3639), not from a test here.
- **So the icon is the addon's own frame, not an aura slot** (`itemIds` in `Auras.lua`), with the same art (`CreateTimerArt`, shared with the aura buttons). It is refreshed on `BAG_UPDATE_COOLDOWN` and `SPELL_UPDATE_COOLDOWN`, ignores anything of 10 seconds or less (the global cooldown), and hides itself on `OnCooldownDone`.
- **Missing Soulstone, by request:** with no cooldown running, its place shows the usual faded, crossed-out icon if you know Create Soulstone. "Missing" means you could use one now, with or without a stone already in your bags. Unlike an aura's reminder it is hidden, not just covered, while the countdown shows, because this cooldown can be read. If the target uses the stone up early, the countdown stays until you could use another.
- **No cross while the countdown runs.** One under the number was tried on request and dropped before it was committed: a cross means missing, and nothing else.
- **Whether item cooldowns are ever secret is unknown.** A cooldown frame cannot be given a secret through `SetCooldown`, so a secret reading is skipped and a countdown already running is left alone. If the icon does not appear for a stone used in combat but does after it, that is why.
- The warlock's left side now has eight places, all that fit without overlapping (Mark of the Wild and Thorns each moved up one).
- **Seen in game (2026-12-19):** the owner ran this build, with the rest of the warlock icons, and reported it all looks good. Not itemised, so if something is off, check these first: an active icon fully covering its reminder, the greying in the curse and bane rows, and a stone used in combat.
- `Auras.lua` was also run under Lua 5.1 with a mocked game API (the timer starting, ending and swapping with the reminder).

## 2026-12-24: food and drink macro

- **The request was "eat or drink only below 90%", which cannot be done:** `UnitHealth("player")` and `UnitPower("player", 0)` were both rechecked out of combat in game on this date and are still secret. `Frame:SetAttribute` is documented as refusing secrets from addon code, so a curve's answer cannot be handed to a secure button either.
- **What `Feed.lua` does instead:** "below full" per bar, from changes, like the HUD's "recovering" state. A change marks the bar; four quiet seconds out of combat clear it. Combat never clears it (health does not regenerate there), and the quiet time restarts when combat ends. For mana it starts five seconds after the last cast, when regeneration may be paused.
- **Life Tap and Dark Pact** are the case that prompted this (water wasted after tapping to full). The tap itself changes mana, so by the plain rule it would ask for water. Instead a tap clears the mana need, changes within a second of it are ignored, and the next regeneration tick restores the need if the bar was not filled.
- **The macro is only edited** out of combat, when its text changes, when its body is one DietHUD would write, and while the Macros window is closed (an edit would discard what is being typed there).
- **Adapted from AutoFeed** (MIT): the scan, the "restores" patterns and the late item data retry. Its licence ships as `DietHUD/AutoFeed-LICENSE.txt`.
- **Ownership is a marker line** (`#DietHUD`, second in the body). Recognising only the shape of the lines would have claimed a player's own `DietFeed` of `#showtooltip` and `/use item:N` (pointed out in review). A macro made before the marker existed is left alone until that line is added by hand.
- **Seen in game (2026-12-28):** the owner confirmed it works: eating only below full health, drinking only below full mana, and no water after a `Life Tap` that fills it. That was before the marker line was added. If water is ever offered after a tap, or food at full health, start with how often health and mana events fire while regenerating (the four seconds assume at least every two or so).

## 2026-12-28: Demonic Brand's attacks left

- **The "Searing Brand" is Demonic Brand,** a Demonology talent: Searing Pain brands the target for 10 seconds and your demon's next 2, 4 or 6 attacks on it (by talent rank) are empowered. The talent is spell 1293695; it modifies the charges of 1293696, the 10-second aura, so that is the ID the slot filters on (both from Wowhead's Forever data).
- **The count is drawn by the engine** (`showCount` in `Auras.lua`): `button:SetApplicationCount(fontString, { formatter = ... })` inside `initializeFrame`. Without a formatter the engine blanks a count of 1 (`Blizzard_CustomAuraButton.lua`), which would hide the last attack, so a `C_StringUtil.CreateNumericRuleFormatter` prints everything from 1 up.
- **Seen in game (screenshot):** on the target's arc, below Shadow Vulnerability's place, the icon showed with a yellow `1`. So 1293696 is the aura on the target with the warlock as its caster, its charges are its `applications`, and the formatter shows the last one.
- **Moved to the middle, enlarged, by request:** on the arc it was "a bit lost", above all once the brand had run out, when there was nothing to see. It is now a third "side" in `Auras.lua` (`centre`), a scaled frame with its own container where the combo points go (energy users only). Its reminder is brighter than the arcs' and shows only in combat, with an attackable target and a living pet.
- **Centre version seen in game (2026-12-28):** the owner ran it and reported it seems good; the saved error log was empty. Not itemised, so if the crossed-out icon ever fails to appear, start with whether `C_SpellBook.IsSpellKnown(1293695)` is true for the talent (the icon with the number does not depend on it).
