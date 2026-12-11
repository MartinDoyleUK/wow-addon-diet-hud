-- DietHUD arcs, laid out to the Claude Design pack (docs/DietHUD_layers_v2.zip,
-- see its README.md). Player on the left, target on the right (hidden with no
-- target). Each side stacks, back to front:
--   tracks (dim, full canvas)
--   fills  (vertical StatusBars tinted at runtime; health by a colour curve,
--           power by power type)
--   sheens (additive StatusBars over the fills, fed the same value, so the
--           highlight covers only the filled part; on sliced bars they also
--           carry the light segment dividers)
--   frame  (outline) and text
-- A druid in a form also gets a mana arc inside the health arc and a third
-- text line. A player using energy gets a row of combo point pips in the
-- middle, between the two sides, under the character. Incoming heals show on
-- each health arc as a paler extension above the fill. Key buffs and debuffs
-- show as round icons outside the arcs (Auras.lua). While the player has a
-- pet, two narrower arcs outside the player's power arc, 40% of its length
-- and level with it at the bottom, show the pet's health and power; the
-- player's aura icons beside them move out past them.
--
-- Each side has a cast bar. The player's sits just inside the mana arc while
-- that shows, otherwise in its place; the target's sits just inside its
-- health arc, in the same lane.
--
-- The health, power and mana fills are cut into wedge slices, each with a
-- mask pinned to the top of its fill, so the fill's moving edge follows the
-- arc's angle instead of being cut flat (see tools/import_design.py). There
-- are two sets: with a target, overlapping slices with a faint divider at
-- each seam; with none, "smooth" slices that meet edge to edge, no dividers.
--
-- Health and power values are secret on Forever (in and out of combat), so
-- they go straight from the unit API to widget calls and are never inspected.
-- Only plain facts (power type, dead, is a player, combat, target exists)
-- drive any logic here.

local _, ns = ...

local TEXTURE_PATH = "Interface\\AddOns\\DietHUD\\Textures\\"
local FONT_PATH = "Interface\\AddOns\\DietHUD\\Fonts\\BarlowCondensed-SemiBold.ttf"

-- Layout ------------------------------------------------------------------------
-- From the design README, in UI units from the screen centre. The design
-- measures y downwards; WoW measures it upwards, so its y values are negated.

local CANVAS_WIDTH, CANVAS_HEIGHT = 128, 384
local CANVAS_INNER_X = 190 -- inner edge of each canvas (design x -190 / +190)
local CANVAS_TOP_Y = 162 -- top of each canvas (design y -162)

-- Each bar's fill and sheen are inset to that bar's own span so 0% and 100%
-- land on its ends; tools/import_design.py crops the art to match (2x art, so
-- these are half its pixel crops).
-- The pet's bars are on canvases of their own, moved down; their insets and
-- shifts are generated with their art (ns.barCanvas, in Slices.lua).
local BAR_INSET = { health = 9.5, power = 3.5, mana = 15.5, cast_outer = 15.5, cast_inner = 19.0 }

-- Bars drawn on their own canvas, shifted inwards (towards the character) so
-- their ends stay inside it; tools/import_design.py shifts the art to match.
local BAR_SHIFT = { cast_inner = 16 }

local TEXT_X = 196 -- text aligns here: right edge (player), left edge (target)
-- Health, power, then the name: the player's moves down to the fourth line
-- while druid mana takes the third.
local TEXT_BASELINES_Y = { -245, -265, -285, -305 }
local FONT_SIZE = 20
local TEXT_DESCENT = 4 -- baseline to the bottom of the text, roughly 0.2 em

local ALPHA_IN_COMBAT = 1.0
local ALPHA_WITH_TARGET = 0.8
local ALPHA_IDLE = 0.2 -- out of combat with no target
-- ... unless you are recovering: your (or your pet's) health, power or mana
-- changed in the last few seconds (see NotePlayerChange).
local ALPHA_IDLE_RECOVERING = 0.5
local RECOVERY_LINGER = 6 -- seconds without a change before the HUD settles back

-- The bar graphics (tracks, fills, sheens, outlines) sit at 90% of the side's
-- opacity; the text stays at the side's full opacity.
local BAR_ALPHA = 0.9

-- Combo points: a row of pips centred between the two sides, just under the
-- character at the default camera (y up from the screen centre). Point 1 on
-- the left. The row has its own opacity, independent of the sides'.
local COMBO_PIP_SIZE = 34 -- the pip art's full square, in units (the pack's 28, 20% bigger)
local COMBO_PIP_SPACING = 38 -- centre to centre
local COMBO_PIP_COUNT = 5
local COMBO_ROW_Y = -165
local COMBO_ALPHA_IN_COMBAT = 0.9
local COMBO_ALPHA_OUT_OF_COMBAT = 0.1

-- Colours ---------------------------------------------------------------------------

local function Hex(hex)
	return {
		tonumber(hex:sub(1, 2), 16) / 255,
		tonumber(hex:sub(3, 4), 16) / 255,
		tonumber(hex:sub(5, 6), 16) / 255,
	}
end

local HEALTH_RAMP = {
	{ 0.00, Hex("E2402B") },
	{ 0.25, Hex("EE7B2C") },
	{ 0.50, Hex("F2C431") },
	{ 0.75, Hex("A5CF3B") },
	{ 1.00, Hex("45C35A") },
}
local FIXED_HEALTH_COLOUR = HEALTH_RAMP[#HEALTH_RAMP][2] -- if colour curves are missing
local HEALTH_TEXT_COLOUR = Hex("F4F2EC")
local DEAD_TEXT_COLOUR = Hex("A3A3A3")

-- Target name colour: a player's class colour, otherwise by reaction
-- (UnitReaction: 1-3 hostile, 4 neutral, 5-8 friendly), in the health ramp's
-- red, yellow and green.
local HOSTILE_NAME_COLOUR = Hex("E2402B")
local NEUTRAL_NAME_COLOUR = Hex("F2C431")
local FRIENDLY_NAME_COLOUR = Hex("45C35A")

local MANA_TOKEN = "MANA"
local MANA_POWER_TYPE = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
local COMBO_POINTS_POWER_TYPE = Enum and Enum.PowerType and Enum.PowerType.ComboPoints or 4
-- One colour per combo point, in the health ramp's red, yellow and green:
-- red while building, yellow at four, green at five (ready to spend).
local COMBO_PIP_COLOURS = { Hex("E2402B"), Hex("E2402B"), Hex("E2402B"), Hex("F2C431"), Hex("45C35A") }
local CAST_COLOUR = Hex("F5C542")
local CHANNEL_COLOUR = Hex("5FD3A8")
local HEAL_COLOUR = Hex("B8FFC8")
local HEAL_ALPHA = 0.6 -- of the bar graphics' opacity
local HEAL_EDGE_GAP = 0.5 -- units between the health fill's angled edge and the start of the heal

-- Bar colour and text colour per power token.
local POWER_COLOURS = {
	MANA = { bar = Hex("3384F0"), text = Hex("7DB2FF") },
	RAGE = { bar = Hex("D9304C"), text = Hex("FF6F82") },
	ENERGY = { bar = Hex("F4D23C"), text = Hex("FFE266") },
	FOCUS = { bar = Hex("F08A33"), text = Hex("FFAE63") },
}
local UNKNOWN_POWER_COLOURS = { bar = { 0.6, 0.6, 0.6 }, text = { 0.8, 0.8, 0.8 } }

local function PowerColours(powerType, powerToken)
	if ns.IsSecret(powerType) or ns.IsSecret(powerToken) then
		return UNKNOWN_POWER_COLOURS
	end
	if powerToken and POWER_COLOURS[powerToken] then
		return POWER_COLOURS[powerToken]
	end
	-- Other power types (runic power and so on): Blizzard's colour for both.
	local blizzard = PowerBarColor and ((powerToken and PowerBarColor[powerToken]) or PowerBarColor[powerType])
	if blizzard and blizzard.r then
		local colour = { blizzard.r, blizzard.g, blizzard.b }
		return { bar = colour, text = colour }
	end
	return UNKNOWN_POWER_COLOURS
end

-- Health colour: the engine evaluates this curve against the secret health
-- percentage. Nil if this client lacks the APIs.
local healthColourCurve
if C_CurveUtil and C_CurveUtil.CreateColorCurve and CreateColor and UnitHealthPercent then
	healthColourCurve = C_CurveUtil.CreateColorCurve()
	for _, stop in ipairs(HEALTH_RAMP) do
		local colour = stop[2]
		healthColourCurve:AddPoint(stop[1], CreateColor(colour[1], colour[2], colour[3], 1))
	end
end

-- Scales the unit percent APIs to 0-100, for the text and the sliced fills.
local percentScale = CurveConstants and CurveConstants.ScaleTo100
local healthPercentScale = UnitHealthPercent and percentScale

-- Sliced fills (angled edge, dividers) are fed percentages, so they need the
-- percent APIs; without them a bar falls back to one plain fill. setName is
-- "slices" (with a target) or "smoothSlices" (without).
local HEALTH_BARS = { health = true, pet_health = true }

local function SlicesFor(barName, setName)
	local percentApi = HEALTH_BARS[barName] and UnitHealthPercent or UnitPowerPercent
	local set = ns[setName]
	return percentApi and percentScale and set and set[barName] or nil
end

-- Plain-value helpers: false whenever the value is secret -------------------------

local function IsPlainTrue(value)
	return not ns.IsSecret(value) and value == true
end

-- True for a secret (it stands for some value) or any plain non-nil value.
local function IsPresent(value)
	return ns.IsSecret(value) or value ~= nil
end

local function IsPlainPositive(value)
	return not ns.IsSecret(value) and type(value) == "number" and value > 0
end

-- Frames ----------------------------------------------------------------------------

local function CreateSide(name, sideName)
	local side = CreateFrame("Frame", name, UIParent)
	side:SetSize(CANVAS_WIDTH, CANVAS_HEIGHT)
	side:SetFrameStrata("LOW")
	if sideName == "left" then
		side:SetPoint("TOPRIGHT", UIParent, "CENTER", -CANVAS_INNER_X, CANVAS_TOP_Y)
	else
		side:SetPoint("TOPLEFT", UIParent, "CENTER", CANVAS_INNER_X, CANVAS_TOP_Y)
	end
	-- Child frames draw above their parent whatever the layer, so the frame
	-- outline and text go on an overlay frame above the fill and sheen bars.
	side.overlay = CreateFrame("Frame", nil, side)
	side.overlay:SetAllPoints(side)
	side.overlay:SetFrameLevel(side:GetFrameLevel() + 3)
	local outline = side.overlay:CreateTexture(nil, "OVERLAY")
	outline:SetAllPoints(side)
	outline:SetTexture(TEXTURE_PATH .. "frame_" .. sideName)
	outline:SetAlpha(BAR_ALPHA)
	return side
end

-- A bar is a track texture, fill StatusBars and one sheen StatusBar. A plain
-- bar has one fill over the bar's span, fed the raw value like the sheen. A
-- sliced bar (health, power, mana, the pet's two) also has one fill per wedge
-- slice, each covering just its slice's rows and fed the value as a percentage
-- (0-100), with a slanted mask riding the top of its fill: the angled edge. It
-- has two sets of slices. While there is a target it shows the "divided" set
-- (and a sheen with the dividers in it), whose slices overlap a little at each
-- seam: the dividers. Otherwise it shows the "smooth" set, which meets edge to
-- edge, because doubled translucent layers show as bright lines when the HUD is
-- faded. The plain fill is the fallback for a client without the percent APIs.
local function CreateStatusBar(side, level, texture)
	local statusBar = CreateFrame("StatusBar", nil, side)
	statusBar:SetFrameLevel(side:GetFrameLevel() + level)
	statusBar:SetOrientation("VERTICAL")
	statusBar:SetStatusBarTexture(texture)
	statusBar:SetMinMaxValues(0, 1)
	statusBar:SetValue(0)
	statusBar:SetAlpha(BAR_ALPHA)
	return statusBar
end

-- variant: "" (the divided set) or "_smooth"; returns the slice StatusBars.
-- shiftY: how far the bar's canvas is moved down from the side's.
local function CreateSlices(side, sideName, barName, slices, variant, shiftY)
	local fills = {}
	for index, slice in ipairs(slices) do
		local suffix = ("_%s%s_slice%02d"):format(sideName, variant, index)
		local fill = CreateStatusBar(side, 1, TEXTURE_PATH .. barName .. "_fill" .. suffix)
		fill:SetPoint("TOPLEFT", side, "TOPLEFT", 0, -shiftY - slice.top)
		fill:SetPoint("BOTTOMRIGHT", side, "TOPRIGHT", 0, -shiftY - slice.bottom)
		fill:SetMinMaxValues(slice.low * 100, slice.high * 100)

		local fillTexture = fill:GetStatusBarTexture()
		local mask = fill:CreateMaskTexture()
		mask:SetTexture(TEXTURE_PATH .. barName .. "_mask" .. suffix, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetPoint("TOPLEFT", fillTexture, "TOPLEFT")
		mask:SetPoint("TOPRIGHT", fillTexture, "TOPRIGHT")
		mask:SetHeight(ns.sliceMaskHeight)
		fillTexture:AddMaskTexture(mask)
		fills[index] = fill
	end
	return fills
end

local ApplyBarVisibility -- defined below, with the other visibility switches

-- options: slices and smoothSlices (placements: also build those sliced
-- fills; both or neither), outline (draw the bar's own outline), all
-- optional. Bars in BAR_SHIFT sit on a canvas moved inwards, and bars in
-- ns.barCanvas (the pet's) on one moved down.
local function CreateBar(side, sideName, barName, options)
	options = options or {}
	local canvas = ns.barCanvas and ns.barCanvas[barName]
	local inset = canvas and canvas.inset or BAR_INSET[barName]
	local shiftY = canvas and canvas.shiftY or 0
	local shift = BAR_SHIFT[barName] or 0
	local shiftX = sideName == "left" and shift or -shift
	local bar = { name = barName, sideName = sideName }
	bar.fill = CreateStatusBar(side, 1, TEXTURE_PATH .. barName .. "_fill_" .. sideName)
	bar.sheen = CreateStatusBar(side, 2, TEXTURE_PATH .. barName .. "_sheen_" .. sideName)
	for _, statusBar in ipairs({ bar.fill, bar.sheen }) do
		statusBar:SetPoint("TOPLEFT", side, "TOPLEFT", shiftX, -shiftY - inset)
		statusBar:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", shiftX, -shiftY + inset)
	end
	bar.sheen:GetStatusBarTexture():SetBlendMode("ADD")
	if options.slices and options.smoothSlices then
		bar.slices = CreateSlices(side, sideName, barName, options.slices, "", shiftY)
		bar.smoothSlices = CreateSlices(side, sideName, barName, options.smoothSlices, "_smooth", shiftY)
		bar.sliceSets = { bar.slices, bar.smoothSlices }
	end
	bar.track = side:CreateTexture(nil, "BACKGROUND")
	bar.track:SetPoint("TOPLEFT", side, "TOPLEFT", shiftX, -shiftY)
	bar.track:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", shiftX, -shiftY)
	bar.track:SetTexture(TEXTURE_PATH .. barName .. "_track_" .. sideName)
	bar.track:SetAlpha(BAR_ALPHA)
	if options.outline then
		bar.outline = side.overlay:CreateTexture(nil, "OVERLAY", nil, 1)
		bar.outline:SetPoint("TOPLEFT", side, "TOPLEFT", shiftX, -shiftY)
		bar.outline:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", shiftX, -shiftY)
		bar.outline:SetTexture(TEXTURE_PATH .. barName .. "_frame_" .. sideName)
		bar.outline:SetAlpha(BAR_ALPHA)
	end
	bar.shown = true
	ApplyBarVisibility(bar) -- sliced bars start smooth (no target)
	return bar
end

-- Which fills are visible follows two switches: the bar shown at all, and
-- (sliced bars) divided or smooth.
function ApplyBarVisibility(bar)
	local divided = bar.divided == true
	bar.track:SetShown(bar.shown)
	bar.sheen:SetShown(bar.shown)
	bar.fill:SetShown(bar.shown and not bar.sliceSets)
	if bar.outline then
		bar.outline:SetShown(bar.shown)
	end
	if bar.sliceSets then
		for _, slice in ipairs(bar.slices) do
			slice:SetShown(bar.shown and divided)
		end
		for _, slice in ipairs(bar.smoothSlices) do
			slice:SetShown(bar.shown and not divided)
		end
	end
end

local function SetBarShown(bar, shown)
	bar.shown = shown
	ApplyBarVisibility(bar)
end

-- Sliced bars only: the divided slices and sheen, or the smooth slices and
-- plain sheen.
local function SetBarDivided(bar, divided)
	if not bar.sliceSets or bar.divided == divided then
		return
	end
	bar.divided = divided
	local variant = divided and "_divided" or ""
	bar.sheen:SetStatusBarTexture(TEXTURE_PATH .. bar.name .. "_sheen_" .. bar.sideName .. variant)
	bar.sheen:GetStatusBarTexture():SetBlendMode("ADD")
	ApplyBarVisibility(bar)
end

-- The raw value and its maximum, for the plain fill and the sheen.
local function SetBarRange(bar, maxValue)
	bar.fill:SetMinMaxValues(0, maxValue)
	bar.sheen:SetMinMaxValues(0, maxValue)
end

local function SetBarValue(bar, value)
	bar.fill:SetValue(value)
	bar.sheen:SetValue(value)
end

-- Sliced bars: every slice in both sets gets the same percentage; each fills
-- only across its own range.
local function SetBarPercent(bar, percent)
	for _, sliceSet in ipairs(bar.sliceSets or {}) do
		for _, slice in ipairs(sliceSet) do
			slice:SetValue(percent)
		end
	end
end

local function SetBarColour(bar, red, green, blue)
	bar.fill:SetStatusBarColor(red, green, blue)
	for _, sliceSet in ipairs(bar.sliceSets or {}) do
		for _, slice in ipairs(sliceSet) do
			slice:SetStatusBarColor(red, green, blue)
		end
	end
end

-- Combo point pips. Each pip's fill is a StatusBar spanning (index - 1) to
-- index, fed the combo count, so it is either empty or full and the count is
-- never compared in Lua (it is plain for the player on Forever, but nothing
-- here depends on that).
local function CreateComboPips()
	local pips = CreateFrame("Frame", "DietHUDComboPoints", UIParent)
	pips:SetSize(COMBO_PIP_SPACING * COMBO_PIP_COUNT, COMBO_PIP_SIZE)
	pips:SetPoint("CENTER", UIParent, "CENTER", 0, COMBO_ROW_Y)
	pips:SetFrameStrata("LOW")
	pips.fills = {}
	for index = 1, COMBO_PIP_COUNT do
		local x = (index - (COMBO_PIP_COUNT + 1) / 2) * COMBO_PIP_SPACING
		local empty = pips:CreateTexture(nil, "BACKGROUND")
		empty:SetSize(COMBO_PIP_SIZE, COMBO_PIP_SIZE)
		empty:SetPoint("CENTER", pips, "CENTER", x, 0)
		empty:SetTexture(TEXTURE_PATH .. "pip_empty")
		local fill = CreateFrame("StatusBar", nil, pips)
		fill:SetSize(COMBO_PIP_SIZE, COMBO_PIP_SIZE)
		fill:SetPoint("CENTER", pips, "CENTER", x, 0)
		fill:SetStatusBarTexture(TEXTURE_PATH .. "pip_fill")
		fill:SetStatusBarColor(unpack(COMBO_PIP_COLOURS[index] or COMBO_PIP_COLOURS[#COMBO_PIP_COLOURS]))
		fill:SetMinMaxValues(index - 1, index)
		fill:SetValue(0)
		pips.fills[index] = fill
	end
	pips:Hide()
	return pips
end

-- Incoming heals: the health fill's own art, in a paler colour, shown from
-- the health edge up to (edge + incoming heals). Neither end can be computed
-- in Lua (both are secret), so the engine places them by anchoring:
--   edge:  an invisible StatusBar over the health bar, fed the health, so its
--          fill's top is the (flat) health edge; its own bar because the
--          plain fill is hidden while the slices show;
--   reach: an invisible StatusBar the height of the health bar, its bottom
--          pinned to the edge and fed the incoming heals on the same scale,
--          so its fill's top lands at edge + heals;
--   clip:  a frame from the edge to reach's fill top, clipping its children
--          (EnhanceQoL's Forever unit frames anchor and clip the same way);
--   art:   the health fill art placed exactly over the bar, so the clip shows
--          the part of the arc between the two.
-- Both its ends are cut flat. The player's side normally uses the angled
-- overlay further down instead, and falls back to this one.
local INVISIBLE_BAR_TEXTURE = "Interface\\Buttons\\WHITE8X8"

local function CreateInvisibleBar(side)
	local statusBar = CreateFrame("StatusBar", nil, side)
	statusBar:SetOrientation("VERTICAL")
	statusBar:SetStatusBarTexture(INVISIBLE_BAR_TEXTURE)
	statusBar:SetAlpha(0)
	statusBar:SetMinMaxValues(0, 1)
	statusBar:SetValue(0)
	return statusBar
end

local function CreateHealPrediction(side, bar)
	local heal = {}
	heal.edge = CreateInvisibleBar(side)
	heal.edge:SetAllPoints(bar.fill)
	local edgeTexture = heal.edge:GetStatusBarTexture()

	heal.reach = CreateInvisibleBar(side)
	heal.reach:SetPoint("BOTTOMLEFT", edgeTexture, "TOPLEFT")
	heal.reach:SetPoint("BOTTOMRIGHT", edgeTexture, "TOPRIGHT")
	heal.reach:SetHeight(CANVAS_HEIGHT - 2 * BAR_INSET[bar.name])
	local reachTexture = heal.reach:GetStatusBarTexture()

	heal.clip = CreateFrame("Frame", nil, side)
	heal.clip:SetFrameLevel(side:GetFrameLevel() + 2)
	heal.clip:SetClipsChildren(true)
	heal.clip:SetPoint("BOTTOMLEFT", edgeTexture, "TOPLEFT")
	heal.clip:SetPoint("BOTTOMRIGHT", edgeTexture, "TOPRIGHT")
	heal.clip:SetPoint("TOPLEFT", reachTexture, "TOPLEFT")
	heal.clip:SetPoint("TOPRIGHT", reachTexture, "TOPRIGHT")

	heal.art = heal.clip:CreateTexture(nil, "ARTWORK")
	heal.art:SetAllPoints(bar.fill)
	heal.art:SetTexture(TEXTURE_PATH .. bar.name .. "_fill_" .. bar.sideName)
	heal.art:SetVertexColor(unpack(HEAL_COLOUR))
	heal.art:SetAlpha(BAR_ALPHA * HEAL_ALPHA)
	heal.clip:Hide()
	return heal
end

-- Angled incoming heals (the player's side). The flat overlay above is cut
-- square at both ends; this one starts on the health fill's angled edge and
-- ends on an angled edge of its own. Like the health fill it is one StatusBar
-- per wedge slice, with the slice's slanted mask riding the top of its fill.
--
-- A slice's fill must stop at (health + heals), which Lua cannot add: both are
-- secret. So each slice is fed the heals alone, and its range is moved
-- instead: slice k fills as the heals go from (k's low value - health) to
-- (k's high value - health). Those two bounds come from the engine, by
-- evaluating a straight-line curve against the health percentage:
-- maxHealth * (bound - percent). That needs the maximum health as a plain
-- number, which holds for the player and not for the target, so the target's
-- side keeps the flat overlay.
--
-- The bottom end: a second, inverse mask on each slice (clear below the
-- health's angled edge, solid above it), riding an invisible StatusBar that
-- is fed the health like the health fill's own slices.
local function LinearCurve(atZero, atOne)
	local curve = C_CurveUtil.CreateCurve()
	curve:SetType(Enum.LuaCurveType.Linear)
	curve:AddPoint(0, atZero)
	curve:AddPoint(1, atOne)
	return curve
end

local function AngledHealSupported()
	return C_CurveUtil and C_CurveUtil.CreateCurve and Enum and Enum.LuaCurveType
		and Enum.LuaCurveType.Linear ~= nil and UnitHealthPercent and percentScale and true or false
end

local function CreateAngledHeal(side, sideName, slices)
	local heal = { slices = slices, fills = {}, edges = {}, lowCurves = {}, highCurves = {} }
	local halfMask = ns.sliceMaskHeight / 2
	for index, slice in ipairs(slices) do
		local edge = CreateInvisibleBar(side)
		edge:SetPoint("TOPLEFT", side, "TOPLEFT", 0, -slice.top)
		edge:SetPoint("BOTTOMRIGHT", side, "TOPRIGHT", 0, -slice.bottom)
		edge:SetMinMaxValues(slice.low * 100, slice.high * 100)
		local edgeTexture = edge:GetStatusBarTexture()

		local suffix = ("_%s_smooth_slice%02d"):format(sideName, index)
		local fill = CreateStatusBar(side, 2, TEXTURE_PATH .. "health_fill" .. suffix)
		fill:SetPoint("TOPLEFT", side, "TOPLEFT", 0, -slice.top)
		fill:SetPoint("BOTTOMRIGHT", side, "TOPRIGHT", 0, -slice.bottom)
		fill:SetStatusBarColor(unpack(HEAL_COLOUR))
		fill:SetAlpha(BAR_ALPHA * HEAL_ALPHA)
		local fillTexture = fill:GetStatusBarTexture()

		local topMask = fill:CreateMaskTexture()
		topMask:SetTexture(TEXTURE_PATH .. "health_mask" .. suffix, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		topMask:SetPoint("TOPLEFT", fillTexture, "TOPLEFT")
		topMask:SetPoint("TOPRIGHT", fillTexture, "TOPRIGHT")
		topMask:SetHeight(ns.sliceMaskHeight)
		fillTexture:AddMaskTexture(topMask)

		-- The inverse mask's edge is across its middle, so it covers the
		-- slice's rows wherever the health edge is within the slice. It sits
		-- a touch above the health edge: with no heal coming, the two masks
		-- would otherwise share soft edge pixels and leave a faint line.
		local bottomMask = fill:CreateMaskTexture()
		bottomMask:SetTexture(TEXTURE_PATH .. ("health_mask_%s_inverse_slice%02d"):format(sideName, index),
			"CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		bottomMask:SetPoint("TOPLEFT", edgeTexture, "TOPLEFT", 0, halfMask + HEAL_EDGE_GAP)
		bottomMask:SetPoint("TOPRIGHT", edgeTexture, "TOPRIGHT", 0, halfMask + HEAL_EDGE_GAP)
		bottomMask:SetHeight(ns.sliceMaskHeight)
		fillTexture:AddMaskTexture(bottomMask)

		fill:Hide()
		heal.fills[index] = fill
		heal.edges[index] = edge
	end
	return heal
end

local function SetAngledHealShown(heal, shown)
	if heal.shown == shown then
		return
	end
	heal.shown = shown
	for _, fill in ipairs(heal.fills) do
		fill:SetShown(shown)
	end
end

-- False when it cannot run (the maximum health is not a plain number), so the
-- caller can fall back to the flat overlay.
local function UpdateAngledHeal(unit, heal, incoming)
	local maxHealth = UnitHealthMax(unit)
	if ns.IsSecret(maxHealth) or type(maxHealth) ~= "number" or maxHealth <= 0 then
		return false
	end
	if heal.curveMaxHealth ~= maxHealth then
		heal.curveMaxHealth = maxHealth
		for index, slice in ipairs(heal.slices) do
			heal.lowCurves[index] = LinearCurve(maxHealth * slice.low, maxHealth * (slice.low - 1))
			heal.highCurves[index] = LinearCurve(maxHealth * slice.high, maxHealth * (slice.high - 1))
		end
	end
	local percent = UnitHealthPercent(unit, true, percentScale)
	for index, fill in ipairs(heal.fills) do
		heal.edges[index]:SetValue(percent)
		fill:SetMinMaxValues(
			UnitHealthPercent(unit, true, heal.lowCurves[index]),
			UnitHealthPercent(unit, true, heal.highCurves[index]))
		fill:SetValue(incoming)
	end
	return true
end

-- Puts a text on one of the text lines (TEXT_BASELINES_Y) under its side.
local function PlaceText(text, side, sideName, line)
	local offsetX = TEXT_X - CANVAS_INNER_X
	local offsetY = TEXT_BASELINES_Y[line] - CANVAS_TOP_Y - TEXT_DESCENT
	text:ClearAllPoints()
	if sideName == "left" then
		text:SetPoint("BOTTOMRIGHT", side, "TOPRIGHT", -offsetX, offsetY)
	else
		text:SetPoint("BOTTOMLEFT", side, "TOPLEFT", offsetX, offsetY)
	end
end

local function CreateText(side, sideName, line)
	local text = side.overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	text:SetFont(FONT_PATH, FONT_SIZE, "OUTLINE") -- keeps the template font if this fails
	text:SetJustifyH(sideName == "left" and "RIGHT" or "LEFT")
	PlaceText(text, side, sideName, line)
	return text
end

local function SliceOptions(barName)
	return { slices = SlicesFor(barName, "slices"), smoothSlices = SlicesFor(barName, "smoothSlices") }
end

local function CreateUnitWidgets(side, sideName, isPlayer)
	local widgets = {
		health = CreateBar(side, sideName, "health", SliceOptions("health")),
		power = CreateBar(side, sideName, "power", SliceOptions("power")),
		healthText = CreateText(side, sideName, 1),
		powerText = CreateText(side, sideName, 2),
	}
	if not healthColourCurve then
		SetBarColour(widgets.health, unpack(FIXED_HEALTH_COLOUR))
	end
	if isPlayer then
		local manaOptions = SliceOptions("mana")
		manaOptions.outline = true
		widgets.mana = CreateBar(side, sideName, "mana", manaOptions)
		SetBarColour(widgets.mana, unpack(POWER_COLOURS.MANA.bar))
		widgets.manaShown = true -- so the first UpdateMana always applies
		widgets.castInner = CreateBar(side, sideName, "cast_inner", { outline = true })
		SetBarShown(widgets.castInner, false)
		widgets.manaText = CreateText(side, sideName, 3)
		widgets.manaText:SetTextColor(unpack(POWER_COLOURS.MANA.text))
		widgets.nameText = CreateText(side, sideName, 4) -- under the mana text, as manaShown starts true
	else
		widgets.nameText = CreateText(side, sideName, 3)
	end
	widgets.castOuter = CreateBar(side, sideName, "cast_outer", { outline = true })
	SetBarShown(widgets.castOuter, false)
	widgets.heal = CreateHealPrediction(side, widgets.health)
	local healSlices = isPlayer and AngledHealSupported() and SlicesFor("health", "smoothSlices")
	if healSlices then
		widgets.angledHeal = CreateAngledHeal(side, sideName, healSlices)
	end
	return widgets
end

local leftSide = CreateSide("DietHUDLeft", "left")
local rightSide = CreateSide("DietHUDRight", "right")
rightSide:Hide()
ns.sides = { left = leftSide, right = rightSide } -- for Auras.lua, which hangs its icons on them

local widgetsByUnit = {
	player = CreateUnitWidgets(leftSide, "left", true),
	target = CreateUnitWidgets(rightSide, "right", false),
}
local comboPips = CreateComboPips()

-- The pet's bars: health, then power, each a narrow arc with its own outline,
-- outside the player's power arc, 40% of its length and level with it at
-- the bottom. No text, heal prediction or cast bar.
local function CreatePetBar(barName)
	local options = SliceOptions(barName)
	options.outline = true
	local bar = CreateBar(leftSide, "left", barName, options)
	SetBarShown(bar, false)
	return bar
end

local petBars = { health = CreatePetBar("pet_health"), power = CreatePetBar("pet_power") }
if not healthColourCurve then
	SetBarColour(petBars.health, unpack(FIXED_HEALTH_COLOUR))
end

-- Updates ---------------------------------------------------------------------------

local inCombat = false
local recovering = false -- the player's (or their pet's) health, power or mana changed recently

local function UpdateAlpha()
	local alpha = ALPHA_IDLE
	if inCombat then
		alpha = ALPHA_IN_COMBAT
	elseif UnitExists("target") then
		alpha = ALPHA_WITH_TARGET
	elseif recovering then
		alpha = ALPHA_IDLE_RECOVERING
	end
	leftSide:SetAlpha(alpha)
	rightSide:SetAlpha(alpha)
	comboPips:SetAlpha(inCombat and COMBO_ALPHA_IN_COMBAT or COMBO_ALPHA_OUT_OF_COMBAT)
end

-- "Recovering" stands in for "one of your bars is below full", which the
-- addon cannot test: the values are secret, so Lua can neither compare them
-- with their maximum nor combine several of them. What it can see is that a
-- value changed. Out of combat a bar below full keeps regenerating, so it
-- keeps changing, and a full bar (or a rage bar that has drained) stops. So
-- the HUD counts as recovering from a change until RECOVERY_LINGER seconds
-- pass without one. The linger also covers the pause in mana regeneration
-- after a cast.
local recoveringUntil = 0
local recoveryTimerPending = false

local function CheckRecovery()
	recoveryTimerPending = false
	local remaining = recoveringUntil - GetTime()
	if remaining > 0 then
		recoveryTimerPending = true
		C_Timer.After(remaining + 0.05, function()
			ns.Safe("recovery timer", CheckRecovery)
		end)
	elseif recovering then
		recovering = false
		UpdateAlpha()
	end
end

local function NotePlayerChange()
	recoveringUntil = GetTime() + RECOVERY_LINGER
	if not recovering then
		recovering = true
		UpdateAlpha()
	end
	if not recoveryTimerPending then
		CheckRecovery()
	end
end

-- The target's power text is hidden when it is dead, or when it is an NPC
-- using rage (an NPC's rage number means little); its name then moves up a
-- line.
local function UpdatePowerTextShown(unit)
	if unit ~= "target" then
		return
	end
	local _, powerToken = UnitPowerType(unit)
	local npcRage = not IsPlainTrue(UnitIsPlayer(unit)) and not ns.IsSecret(powerToken) and powerToken == "RAGE"
	local shown = not (IsPlainTrue(UnitIsDeadOrGhost(unit)) or npcRage)
	local widgets = widgetsByUnit[unit]
	widgets.powerText:SetShown(shown)
	-- The name sits under the power text, or moves up under the health text
	-- when there is none, so there is no gap.
	PlaceText(widgets.nameText, rightSide, "right", shown and 3 or 2)
end

-- One heal prediction calculator per unit, where the client has them; it
-- folds in every healer's incoming heals. Otherwise UnitGetIncomingHeals.
local healCalculators = {}

local function IncomingHeals(unit)
	if CreateUnitHealPredictionCalculator and UnitGetDetailedHealPrediction then
		local calculator = healCalculators[unit]
		if not calculator then
			calculator = CreateUnitHealPredictionCalculator()
			healCalculators[unit] = calculator
		end
		if calculator and calculator.GetIncomingHeals then
			UnitGetDetailedHealPrediction(unit, "player", calculator)
			return calculator:GetIncomingHeals()
		end
	end
	return UnitGetIncomingHeals and UnitGetIncomingHeals(unit)
end

-- Hidden when the unit is dead or the client gives no value (hostile units
-- give nil); a secret is passed straight to the bar, which shows nothing
-- for zero.
local function UpdateHealPrediction(unit)
	local widgets = widgetsByUnit[unit]
	local heal, angledHeal = widgets.heal, widgets.angledHeal
	local incoming = IncomingHeals(unit)
	if IsPlainTrue(UnitIsDeadOrGhost(unit)) or not IsPresent(incoming) then
		heal.clip:Hide()
		if angledHeal then
			SetAngledHealShown(angledHeal, false)
		end
		return
	end
	if angledHeal then
		-- The angled overlay where it can run (see CreateAngledHeal), the
		-- flat one otherwise.
		local angled = UpdateAngledHeal(unit, angledHeal, incoming)
		SetAngledHealShown(angledHeal, angled)
		if angled then
			heal.clip:Hide()
			return
		end
	end
	local maxHealth = UnitHealthMax(unit)
	heal.edge:SetMinMaxValues(0, maxHealth)
	heal.edge:SetValue(UnitHealth(unit))
	heal.reach:SetMinMaxValues(0, maxHealth)
	heal.reach:SetValue(incoming)
	heal.clip:Show()
end

-- The level and name under each side's figures, the name coloured by class
-- (players) or reaction, and greyed out when dead. UnitName,
-- UnitLevel and the colour inputs are plain on Forever; a secret name would
-- still go straight to SetText (without the level), and a secret colour
-- input falls back to the neutral text colour.
local function NameColour(unit)
	if IsPlainTrue(UnitIsDeadOrGhost(unit)) then
		return DEAD_TEXT_COLOUR
	end
	if IsPlainTrue(UnitIsPlayer(unit)) then
		local _, classToken = UnitClass(unit)
		local classColour = not ns.IsSecret(classToken) and classToken
			and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classToken]
		if classColour then
			return { classColour.r, classColour.g, classColour.b }
		end
		return HEALTH_TEXT_COLOUR
	end
	local reaction = UnitReaction(unit, "player")
	if ns.IsSecret(reaction) or type(reaction) ~= "number" then
		return HEALTH_TEXT_COLOUR
	end
	if reaction <= 3 then
		return HOSTILE_NAME_COLOUR
	elseif reaction == 4 then
		return NEUTRAL_NAME_COLOUR
	end
	return FRIENDLY_NAME_COLOUR
end

-- A 0-1 colour channel as a byte, for a |cff colour escape.
local function ColourByte(channel)
	return math.floor(math.min(math.max(channel, 0), 1) * 255 + 0.5)
end

-- A unit's level, put in front of its name as most unit frames do: in
-- the game's difficulty colour for you (grey to red), "+" for an elite, "??"
-- when it is too high to show. Empty if the level is secret or missing; no
-- colour of its own when dead, so it greys out with the name.
local function LevelPrefix(unit)
	local level = UnitLevel(unit)
	if ns.IsSecret(level) or type(level) ~= "number" then
		return ""
	end
	local label = level > 0 and tostring(level) or "??"
	local classification = UnitClassification and UnitClassification(unit)
	if not ns.IsSecret(classification) and (classification == "elite" or classification == "rareelite") then
		label = label .. "+"
	end
	if IsPlainTrue(UnitIsDeadOrGhost(unit)) then
		return label .. " "
	end
	local difficultyColour = GetCreatureDifficultyColor or GetQuestDifficultyColor
	local playerLevel = UnitLevel("player")
	if type(difficultyColour) ~= "function" or ns.IsSecret(playerLevel) or type(playerLevel) ~= "number" then
		return label .. " "
	end
	-- "??" means far above you: rate it as ten levels up, which is red.
	local colour = difficultyColour(level > 0 and level or playerLevel + 10)
	if type(colour) ~= "table" or type(colour.r) ~= "number" or type(colour.g) ~= "number"
		or type(colour.b) ~= "number" then
		return label .. " "
	end
	return ("|cff%02x%02x%02x%s|r "):format(ColourByte(colour.r), ColourByte(colour.g), ColourByte(colour.b), label)
end

local function UpdateName(unit)
	local nameText = widgetsByUnit[unit].nameText
	if not nameText then
		return
	end
	local name = UnitName(unit)
	if ns.IsSecret(name) then
		nameText:SetText(name) -- a secret cannot be joined to the level
	else
		nameText:SetText(LevelPrefix(unit) .. (name or ""))
	end
	nameText:SetTextColor(unpack(NameColour(unit)))
end

local function UpdateHealth(unit)
	local widgets = widgetsByUnit[unit]
	SetBarRange(widgets.health, UnitHealthMax(unit))
	SetBarValue(widgets.health, UnitHealth(unit))
	if widgets.health.slices then
		SetBarPercent(widgets.health, UnitHealthPercent(unit, true, percentScale))
	end
	if healthColourCurve then
		local colour = UnitHealthPercent(unit, true, healthColourCurve)
		SetBarColour(widgets.health, colour:GetRGB())
	end

	local text = widgets.healthText
	if IsPlainTrue(UnitIsDeadOrGhost(unit)) then
		text:SetText("DEAD")
		text:SetTextColor(unpack(DEAD_TEXT_COLOUR))
	else
		text:SetTextColor(unpack(HEALTH_TEXT_COLOUR))
		if healthPercentScale then
			text:SetFormattedText("%d / %d (%d%%)", UnitHealth(unit), UnitHealthMax(unit),
				UnitHealthPercent(unit, true, healthPercentScale))
		else
			text:SetFormattedText("%d / %d", UnitHealth(unit), UnitHealthMax(unit))
		end
	end
	UpdatePowerTextShown(unit)
	ns.Safe("name " .. unit, UpdateName, unit) -- greyed out on death
	ns.Safe("heal prediction " .. unit, UpdateHealPrediction, unit)
end

-- Cast bars. The player's sits just inside the mana arc while that shows,
-- otherwise in its place (the target's is always in that second lane). The
-- engine runs the bar from a duration object, so the cast times
-- (which may be secret) never pass through Lua maths. Casts fill up;
-- channels drain.
local function CastSupported()
	return UnitCastingDuration and UnitChannelDuration and UnitCastingInfo and UnitChannelInfo
		and Enum and Enum.StatusBarTimerDirection and Enum.StatusBarInterpolation
		and type(widgetsByUnit.player.castOuter.fill.SetTimerDuration) == "function"
		and true or false
end

local function UpdateCast(unit)
	local widgets = widgetsByUnit[unit]
	local active, idle = widgets.castOuter, widgets.castInner
	if widgets.manaShown then
		active, idle = widgets.castInner, widgets.castOuter
	end
	if idle then
		SetBarShown(idle, false)
	end
	if not CastSupported() then
		SetBarShown(active, false)
		return
	end
	local duration, direction, colour
	if IsPresent(UnitChannelInfo(unit)) then
		duration = UnitChannelDuration(unit)
		direction, colour = Enum.StatusBarTimerDirection.RemainingTime, CHANNEL_COLOUR
	elseif IsPresent(UnitCastingInfo(unit)) then
		duration = UnitCastingDuration(unit)
		direction, colour = Enum.StatusBarTimerDirection.ElapsedTime, CAST_COLOUR
	end
	if not duration then
		SetBarShown(active, false)
		return
	end
	SetBarColour(active, unpack(colour))
	local interpolation = Enum.StatusBarInterpolation.Immediate
	active.fill:SetTimerDuration(duration, interpolation, direction)
	active.sheen:SetTimerDuration(duration, interpolation, direction)
	SetBarShown(active, true)
end

-- Druid mana: shown while the player's current power is not mana but they
-- have a mana pool (player max mana is a plain value on Forever).
local function UpdateMana()
	local widgets = widgetsByUnit.player
	local _, powerToken = UnitPowerType("player")
	local maxMana = UnitPowerMax("player", MANA_POWER_TYPE)
	local shown = not ns.IsSecret(powerToken) and powerToken ~= MANA_TOKEN and IsPlainPositive(maxMana)
	SetBarShown(widgets.mana, shown)
	widgets.manaText:SetShown(shown)
	if shown ~= widgets.manaShown then
		widgets.manaShown = shown
		ns.Safe("cast bar", UpdateCast, "player") -- the cast bar changes lane with the mana arc
		PlaceText(widgets.nameText, leftSide, "left", shown and 4 or 3) -- the name sits under the mana text
	end
	if shown then
		SetBarRange(widgets.mana, maxMana)
		SetBarValue(widgets.mana, UnitPower("player", MANA_POWER_TYPE))
		if widgets.mana.slices then
			SetBarPercent(widgets.mana, UnitPowerPercent("player", MANA_POWER_TYPE, false, percentScale))
		end
		widgets.manaText:SetFormattedText("%d / %d", UnitPower("player", MANA_POWER_TYPE), maxMana)
	end
end

-- Pips show while the player uses energy (Cat form, rogues).
local function UpdateComboPoints()
	local pips = comboPips
	local _, powerToken = UnitPowerType("player")
	local shown = not ns.IsSecret(powerToken) and powerToken == "ENERGY"
	pips:SetShown(shown)
	if shown then
		local points = UnitPower("player", COMBO_POINTS_POWER_TYPE)
		for _, fill in ipairs(pips.fills) do
			fill:SetValue(points)
		end
	end
end

local function UpdatePower(unit)
	local widgets = widgetsByUnit[unit]
	local powerType = UnitPowerType(unit)
	SetBarRange(widgets.power, UnitPowerMax(unit, powerType))
	SetBarValue(widgets.power, UnitPower(unit, powerType))
	if widgets.power.slices then
		SetBarPercent(widgets.power, UnitPowerPercent(unit, powerType, false, percentScale))
	end
	widgets.powerText:SetFormattedText("%d / %d", UnitPower(unit, powerType), UnitPowerMax(unit, powerType))
	if unit == "player" then
		UpdateMana()
		UpdateComboPoints() -- combo point changes arrive as player power events
	end
end

-- Colours follow power type, so a druid's arc and text change with each form.
local function UpdatePowerStyle(unit)
	local widgets = widgetsByUnit[unit]
	local powerType, powerToken = UnitPowerType(unit)
	local colours = PowerColours(powerType, powerToken)
	SetBarColour(widgets.power, unpack(colours.bar))
	widgets.powerText:SetTextColor(unpack(colours.text))
	UpdatePowerTextShown(unit)
end

local function UpdateUnit(unit)
	ns.Safe("health " .. unit, UpdateHealth, unit)
	ns.Safe("power style " .. unit, UpdatePowerStyle, unit)
	ns.Safe("power " .. unit, UpdatePower, unit)
end

-- The pet's bars, shown while the player has a pet. Its values go to the bars
-- like the player's; only UnitExists and the power type are read in Lua.
local PET_UNIT = "pet"

local function UpdatePetHealth()
	local bar = petBars.health
	SetBarRange(bar, UnitHealthMax(PET_UNIT))
	SetBarValue(bar, UnitHealth(PET_UNIT))
	if bar.slices then
		SetBarPercent(bar, UnitHealthPercent(PET_UNIT, true, percentScale))
	end
	if healthColourCurve then
		local colour = UnitHealthPercent(PET_UNIT, true, healthColourCurve)
		SetBarColour(bar, colour:GetRGB())
	end
end

local function UpdatePetPower()
	local bar = petBars.power
	local powerType = UnitPowerType(PET_UNIT)
	SetBarRange(bar, UnitPowerMax(PET_UNIT, powerType))
	SetBarValue(bar, UnitPower(PET_UNIT, powerType))
	if bar.slices then
		SetBarPercent(bar, UnitPowerPercent(PET_UNIT, powerType, false, percentScale))
	end
end

local function UpdatePetPowerStyle()
	local powerType, powerToken = UnitPowerType(PET_UNIT)
	SetBarColour(petBars.power, unpack(PowerColours(powerType, powerToken).bar))
end

local function UpdatePet()
	local shown = IsPlainTrue(UnitExists(PET_UNIT))
	SetBarShown(petBars.health, shown)
	SetBarShown(petBars.power, shown)
	if ns.SetPetBarsShown then
		ns.Safe("aura icons for pet bars", ns.SetPetBarsShown, shown) -- the player's icons move out past them
	end
	if shown then
		ns.Safe("pet health", UpdatePetHealth)
		ns.Safe("pet power style", UpdatePetPowerStyle)
		ns.Safe("pet power", UpdatePetPower)
	end
end

-- Segment dividers (the sliced fills) show only while there is a target.
local function UpdateDividers(hasTarget)
	for _, widgets in pairs(widgetsByUnit) do
		for _, key in ipairs({ "health", "power", "mana" }) do
			if widgets[key] then
				SetBarDivided(widgets[key], hasTarget)
			end
		end
	end
	for _, bar in pairs(petBars) do
		SetBarDivided(bar, hasTarget)
	end
end

local function UpdateTarget()
	local hasTarget = UnitExists("target")
	UpdateDividers(hasTarget)
	if hasTarget then
		rightSide:Show()
		UpdateUnit("target")
		ns.Safe("cast bar", UpdateCast, "target") -- a new target may already be casting
	else
		rightSide:Hide()
	end
	ns.Safe("combo points", UpdateComboPoints) -- in case the count follows the target
	UpdateAlpha()
end

-- Events ----------------------------------------------------------------------------

-- A change in one of the player's own values (see NotePlayerChange).
local PLAYER_CHANGE_EVENTS = { UNIT_HEALTH = true, UNIT_POWER_FREQUENT = true }

local UNIT_EVENTS = {
	UNIT_HEALTH = UpdateHealth,
	UNIT_MAXHEALTH = UpdateHealth,
	UNIT_HEAL_PREDICTION = UpdateHealPrediction,
	UNIT_POWER_FREQUENT = UpdatePower, -- also fires for mana while in a form
	UNIT_MAXPOWER = UpdatePower,
	UNIT_NAME_UPDATE = UpdateName,
	UNIT_FACTION = UpdateName, -- reaction changes (a mob turning hostile, duels)
	UNIT_CLASSIFICATION_CHANGED = UpdateName,
	-- The player's level also changes the target's level colour, and the
	-- target's can change while targeted.
	UNIT_LEVEL = function()
		UpdateName("player")
		if UnitExists("target") then
			UpdateName("target")
		end
	end,
	UNIT_DISPLAYPOWER = function(unit)
		UpdatePowerStyle(unit)
		UpdatePower(unit)
	end,
}

-- Player and target casts: every event just re-reads what the unit is casting
-- now, so a failed second attempt during a cast leaves the running bar alone.
local CAST_EVENTS = {
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_FAILED",
	"UNIT_SPELLCAST_INTERRUPTED",
	"UNIT_SPELLCAST_DELAYED",
	"UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_CHANNEL_UPDATE",
	"UNIT_SPELLCAST_CHANNEL_STOP",
}

local GLOBAL_EVENTS = {
	PLAYER_ENTERING_WORLD = function()
		inCombat = InCombatLockdown() and true or false
		UpdateUnit("player")
		UpdateTarget()
		ns.Safe("pet", UpdatePet)
		ns.Safe("cast bar", UpdateCast, "player")
		if not CastSupported() and not ns.castUnsupportedReported then
			ns.castUnsupportedReported = true
			ns.Print("cast bar unavailable: this client lacks the cast duration APIs.")
		end
	end,
	PLAYER_TARGET_CHANGED = UpdateTarget,
	PLAYER_REGEN_DISABLED = function()
		inCombat = true
		UpdateAlpha()
	end,
	PLAYER_REGEN_ENABLED = function()
		inCombat = false
		UpdateAlpha()
	end,
	-- Belt and braces for druid forms: UNIT_DISPLAYPOWER should cover it.
	UPDATE_SHAPESHIFT_FORM = function()
		UpdatePowerStyle("player")
		UpdatePower("player")
	end,
}

local eventFrame = CreateFrame("Frame")

local function RegisterUnitEvent(event)
	eventFrame:RegisterUnitEvent(event, "player", "target")
end

local function RegisterGlobalEvent(event)
	eventFrame:RegisterEvent(event)
end

local isCastEvent = {}
for _, event in ipairs(CAST_EVENTS) do
	isCastEvent[event] = true
end

-- Registered one at a time so an event this client lacks is reported once
-- and does not stop the others.
for event in pairs(UNIT_EVENTS) do
	ns.Safe("register " .. event, RegisterUnitEvent, event)
end
for event in pairs(GLOBAL_EVENTS) do
	ns.Safe("register " .. event, RegisterGlobalEvent, event)
end
for _, event in ipairs(CAST_EVENTS) do
	ns.Safe("register " .. event, RegisterUnitEvent, event)
end

eventFrame:SetScript("OnEvent", function(_, event, unit)
	if isCastEvent[event] then
		if widgetsByUnit[unit] then
			ns.Safe("cast bar", UpdateCast, unit)
		end
		return
	end
	local unitHandler = UNIT_EVENTS[event]
	if unitHandler then
		if widgetsByUnit[unit] then
			ns.Safe(event, unitHandler, unit)
		end
		if unit == "player" and PLAYER_CHANGE_EVENTS[event] then
			ns.Safe("recovery", NotePlayerChange)
		end
		return
	end
	ns.Safe(event, GLOBAL_EVENTS[event])
end)

-- The pet's events, on a frame of their own: a frame takes at most two units.
-- UNIT_PET fires for the owner ("player") when a pet is summoned, dismissed,
-- dies or is replaced. A change in the pet's health or power also counts
-- towards "recovering" (see NotePlayerChange).
local PET_EVENTS = {
	UNIT_HEALTH = UpdatePetHealth,
	UNIT_MAXHEALTH = UpdatePetHealth,
	UNIT_POWER_FREQUENT = UpdatePetPower,
	UNIT_MAXPOWER = UpdatePetPower,
	UNIT_DISPLAYPOWER = function()
		UpdatePetPowerStyle()
		UpdatePetPower()
	end,
}

local petEventFrame = CreateFrame("Frame")

local function RegisterPetEvent(event)
	petEventFrame:RegisterUnitEvent(event, PET_UNIT)
end

for event in pairs(PET_EVENTS) do
	ns.Safe("register pet " .. event, RegisterPetEvent, event)
end
ns.Safe("register UNIT_PET", function()
	petEventFrame:RegisterUnitEvent("UNIT_PET", "player")
end)

petEventFrame:SetScript("OnEvent", function(_, event)
	if event == "UNIT_PET" then
		ns.Safe("pet", UpdatePet)
		return
	end
	if petBars.health.shown then
		ns.Safe("pet " .. event, PET_EVENTS[event])
	end
	if PLAYER_CHANGE_EVENTS[event] then
		ns.Safe("recovery", NotePlayerChange)
	end
end)
