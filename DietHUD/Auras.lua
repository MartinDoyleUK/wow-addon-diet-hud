-- DietHUD aura icons: the key buffs and debuffs as round icons along the
-- outside of each arc, each spell in its own fixed place: short ones from the
-- top down, standing buffs from the bottom up.
--   left (player):  chosen buffs on you;
--   right (target): chosen debuffs of yours on the target.
-- The lists depend on the player's class (see SIDES). An aura marked
-- `remind` that you know but do not have up shows a faded, crossed-out icon
-- in its place instead, as a reminder to put it up.
--
-- Lua may not read aura data while the client keeps auras secret (in combat:
-- C_UnitAuras errors), so nothing here reads an aura. Each side has an engine
-- AuraContainer with one aura SLOT per spell: the engine shows the slot's
-- button while that spell's aura is up, and hides it otherwise.
--
-- A button can only be set up inside its initializeFrame callback; afterwards
-- it is a forbidden object. A slot's button is placed once, there, on an
-- anchor frame of the addon's own that sits on the arc. That is why each
-- spell has a fixed place: icons that stack with no gaps need an aura group,
-- which the engine lays out in a straight line and whose buttons cannot be
-- told their place (see docs/NOTES.md, 2026-12-03).

local _, ns = ...

local TEXTURE_PATH = "Interface\\AddOns\\DietHUD\\Textures\\"
local AURA_CONTAINER_ADDON = "Blizzard_AuraContainer"
local AURA_CONTAINER_TEMPLATE = "CustomAuraContainerTemplate"

-- The round icon is built from the combo pip art: pip_fill's disc is the mask
-- (and the cooldown swipe), pip_empty's ring is the border. In a square of
-- ICON_SQUARE units the disc is 46/64 of the width and the ring 56/64.
local ICON_SQUARE = 50 -- so the icon's disc is about 36 units across and its ring 44
local ICON_ART_SIZE = 38 -- the spell icon itself; a little larger than the disc it is cut to
local ICON_CROP = 0.08 -- trims the square border most spell icons carry
local SWIPE_ALPHA = 0.65

-- The countdown on each icon, in the HUD's own font: smaller than the game's
-- default cooldown numbers, which crowd a round icon.
local FONT_PATH = "Interface\\AddOns\\DietHUD\\Fonts\\BarlowCondensed-SemiBold.ttf"
local COUNTDOWN_FONT_SIZE = 17
local COUNTDOWN_FONT_NAME = "DietHUDAuraCountdownFont"
local countdownFont = CreateFont(COUNTDOWN_FONT_NAME)
countdownFont:SetFont(FONT_PATH, COUNTDOWN_FONT_SIZE, "OUTLINE")
countdownFont:SetTextColor(1, 1, 1)

-- Geometry, in UI units on a side's canvas: x in from the canvas's outer
-- edge, y down from its top (the design pack's circle, as in
-- tools/import_design.py). Icon centres sit on a circle just outside the
-- power arc, whose outer radius is 595: the ring's radius plus a small gap.
-- While the player has a pet, the player's icons beside the pet's arcs move
-- out past them; HUD.lua says when. The pet's arcs (PET_BARS, PET_LENGTH and
-- PET_ENDS in the script) reach radius 634.6 and run 40% of the player's
-- bars' length (as a share of the angle the bars cover) upwards from a bottom
-- end set so their lowest corner is level with the power arc's.
local CIRCLE_CENTRE_X, CIRCLE_CENTRE_Y = 644.5, 192
local ICON_RING_RADIUS = ICON_SQUARE * 56 / 64 / 2
local ICON_GAP = 3
local ICON_RADIUS = 595 + ICON_GAP + ICON_RING_RADIUS
local ICON_RADIUS_PAST_PET_BARS = 634.6 + ICON_GAP + ICON_RING_RADIUS
local BAR_END_ANGLE = math.asin(365 / 1152) -- the bars' shared end line
local PET_BARS_BOTTOM_ANGLE = -math.asin(595 * math.sin(BAR_END_ANGLE) / 634.6) -- PET_BOTTOM_ANGLE
local PET_BARS_TOP_ANGLE = PET_BARS_BOTTOM_ANGLE + 2 * BAR_END_ANGLE * 0.4 -- PET_LENGTH
local FIRST_ICON_ANGLE = math.rad(16) -- above the circle's centre line; the power arc ends at 18.5
local ICON_PITCH = 46 -- centre to centre, along the arc

-- Which auras to show: each side's `auras` from the top place down, and its
-- `bottomAuras` from the bottom place up. A side's `byClass` entry for the
-- player's class (UnitClass's English token) comes first in each list, then
-- the side's own lists, which every class gets. `names` are looked up in
-- the spellbook, so the rank you know now is always covered; `ids` list every
-- rank (and auras that are not spellbook spells, such as procs), because an
-- aura filter takes spell IDs only. One entry can cover several spells: its
-- slot shows whichever of them is up, which suits spells that cannot be up
-- together, such as a warlock's curses (one per warlock on a target): spells
-- that can be up together need places of their own, or the slot shows only
-- one of them.
-- `remind = true` shows a faded, crossed-out icon while the aura is not up,
-- if you know one of its `names` (the icon is the first one you know); on the
-- target's side only while the target is alive and can be attacked.
-- `pair = "<key>"` makes two reminded entries alternatives: while either is
-- up, the other's reminder is greyed with no cross, not crossed out.
local SIDES = {
	left = {
		unit = "player",
		filter = "HELPFUL",
		byClass = {
			DRUID = {
				auras = {
					{ key = "TigersFury", names = { "Tiger's Fury" }, ids = { 5217, 6793, 9845, 9846 } },
					{ key = "Clearcasting", names = {}, ids = { 16870 } }, -- the Omen of Clarity proc
					{
						key = "Rejuvenation",
						names = { "Rejuvenation" },
						ids = { 774, 1058, 1430, 2090, 2091, 3627, 8910, 9839, 9840, 9841, 25299 },
					},
					{
						key = "Regrowth",
						names = { "Regrowth" },
						ids = { 8936, 8938, 8939, 8940, 8941, 9750, 9856, 9857, 9858 },
					},
				},
			},
			WARLOCK = {
				auras = {
					-- Nightfall's proc (an instant Shadow Bolt): not a spellbook spell.
					{ key = "ShadowTrance", names = {}, ids = { 17941 } },
					{ key = "ShadowWard", names = { "Shadow Ward" }, ids = { 6229, 11739, 11740, 28610 } },
					{ key = "AmplifyCurse", names = { "Amplify Curse" }, ids = { 18288 } },
					-- The Voidwalker's shield on you: the pet's spell, so IDs only.
					{ key = "Sacrifice", names = {}, ids = { 7812, 19438, 19440, 19441, 19442, 19443 } },
				},
				bottomAuras = {
					{
						key = "DemonArmor",
						names = { "Demon Armor", "Demon Skin" },
						ids = { 687, 696, 706, 1086, 11733, 11734, 11735 },
						remind = true,
					},
				},
			},
		},
		-- The standing buffs, out of the way at the bottom, after the class's
		-- own: a gap there means one has dropped. A druid's, but any class can
		-- carry them.
		bottomAuras = {
			{
				key = "MarkOfTheWild",
				names = { "Mark of the Wild", "Gift of the Wild" },
				ids = { 1126, 5232, 6756, 5234, 8907, 9884, 9885, 21849, 21850 },
				remind = true, -- only for a druid: nobody else knows these spells
			},
			{ key = "Thorns", names = { "Thorns" }, ids = { 467, 782, 1075, 8914, 9756, 9910 }, remind = true },
		},
	},
	right = {
		unit = "target",
		filter = "HARMFUL|PLAYER",
		byClass = {
			DRUID = {
				auras = {
					{ key = "Rake", names = { "Rake" }, ids = { 1822, 1823, 1824, 9904 } },
					{ key = "Rip", names = { "Rip" }, ids = { 1079, 9492, 9493, 9752, 9894, 9896 } },
					{
						key = "FaerieFire",
						names = { "Faerie Fire", "Faerie Fire (Feral)" },
						ids = { 770, 778, 9749, 9907, 16857, 17390, 17391, 17392 },
					},
					{
						key = "DemoralizingRoar",
						names = { "Demoralizing Roar" },
						ids = { 99, 1735, 9490, 9747, 9898 },
					},
					{
						key = "Moonfire",
						names = { "Moonfire" },
						ids = { 8921, 8924, 8925, 8926, 8927, 8928, 8929, 9833, 9834, 9835 },
					},
					{ key = "Pounce", names = { "Pounce" }, ids = { 9005, 9823, 9827, 9007, 9824, 9826 } }, -- stun and bleed
				},
			},
			WARLOCK = {
				auras = {
					{
						key = "Corruption",
						names = { "Corruption" },
						ids = { 172, 6222, 6223, 7648, 11671, 11672, 25311 },
						remind = true,
					},
					-- A bane and a curse, side by side: one place each, for whichever
					-- is up (a warlock has one of each on a target). While one is
					-- up, the other's reminder is greyed with no cross (`pair`).
					{
						key = "Bane",
						names = { "Bane of Agony", "Bane of Doom", "Bane of Havoc", "Curse of Agony", "Curse of Doom" },
						ids = {
							980, 1014, 6217, 11711, 11712, 11713, -- Agony
							603, -- Doom
							80240, -- Havoc
						},
						remind = true, -- shown as the first bane you know, Bane of Agony
						pair = "Curse",
					},
					{
						key = "Curse",
						names = {
							"Curse of the Elements",
							"Curse of Weakness",
							"Curse of Tongues",
							"Curse of Exhaustion",
							"Curse of Recklessness",
							"Curse of Shadow",
						},
						ids = {
							1490, 11721, 11722, -- the Elements
							702, 1108, 6205, 7646, 11707, 11708, -- Weakness
							1714, 11719, -- Tongues
							18223, -- Exhaustion
							704, 7658, 7659, 11717, -- Recklessness
							17862, 17937, -- Shadow
						},
						remind = true, -- shown as the first curse you know, Curse of the Elements
						pair = "Bane",
					},
					{
						key = "Immolate",
						names = { "Immolate" },
						ids = { 348, 707, 1094, 2941, 11665, 11667, 11668, 25309 },
						remind = true,
					},
					{
						key = "SiphonLife",
						names = { "Siphon Life" },
						ids = { 18265, 18879, 18880, 18881 },
						remind = true, -- a talent: no reminder unless you have it
					},
					-- Improved Shadow Bolt's proc on the target: not a spellbook spell.
					{ key = "ShadowVulnerability", names = {}, ids = { 17794, 17797, 17798, 17799, 17800 } },
				},
				-- Crowd control, at the bottom: whichever is up, with its time left.
				bottomAuras = {
					{
						key = "Control",
						names = { "Fear", "Howl of Terror", "Death Coil", "Banish", "Enslave Demon" },
						ids = {
							5782, 6213, 6215, -- Fear
							5484, 17928, -- Howl of Terror
							6789, 17925, 17926, -- Death Coil
							710, 18647, -- Banish
							1098, 11725, 11726, -- Enslave Demon
						},
					},
				},
			},
		},
	},
}

-- The class's list followed by the side's own.
local function JoinLists(first, second)
	local joined = {}
	for _, aura in ipairs(first or {}) do
		joined[#joined + 1] = aura
	end
	for _, aura in ipairs(second or {}) do
		joined[#joined + 1] = aura
	end
	return joined
end

-- A side's lists for the player's class; nil if it shows nothing for them.
local function SideAuras(spec, classToken)
	local classLists = spec.byClass and classToken and spec.byClass[classToken] or {}
	local auras = JoinLists(classLists.auras, spec.auras)
	local bottomAuras = JoinLists(classLists.bottomAuras, spec.bottomAuras)
	if #auras == 0 and #bottomAuras == 0 then
		return nil
	end
	return { unit = spec.unit, filter = spec.filter, auras = auras, bottomAuras = bottomAuras }
end

-- The player's class token (such as "WARLOCK"), or nil if it cannot be read.
local function PlayerClassToken()
	local _, classToken = UnitClass("player")
	if ns.IsSecret(classToken) or type(classToken) ~= "string" then
		return nil
	end
	return classToken
end

-- Geometry ----------------------------------------------------------------------

-- Angle (radians, up positive) of the icon in place `index` on its usual
-- circle (ICON_RADIUS): counted from the top down, or (the arc is the same
-- top and bottom) from the bottom up.
local function IconAngle(index, fromBottom)
	local angle = FIRST_ICON_ANGLE - (index - 1) * ICON_PITCH / ICON_RADIUS
	return fromBottom and -angle or angle
end

-- Canvas position (x in from the outer edge, y down from the top) of the icon
-- in that place, on the circle of the given radius. The place's height comes
-- from the usual radius: an icon moved out past the pet's arcs keeps it and
-- moves sideways, because following its angle out would drop a bottom icon
-- about 11 units, onto the text under the side.
local function IconPosition(index, fromBottom, radius)
	local height = ICON_RADIUS * math.sin(IconAngle(index, fromBottom))
	return CIRCLE_CENTRE_X - math.sqrt(radius * radius - height * height), CIRCLE_CENTRE_Y - height
end

-- True if the icon in this place, at its usual radius, would overlap the pet's
-- arcs: any part of its ring (plus the gap) reaches below their top end.
local function BesidePetBars(index, fromBottom)
	local halfWidth = (ICON_RING_RADIUS + ICON_GAP) / ICON_RADIUS
	return IconAngle(index, fromBottom) - halfWidth < PET_BARS_TOP_ANGLE
end

-- Calls visit(aura, index, fromBottom) for every aura of a side.
local function ForEachAura(spec, visit)
	for index, aura in ipairs(spec.auras) do
		visit(aura, index, false)
	end
	for index, aura in ipairs(spec.bottomAuras) do
		visit(aura, index, true)
	end
end

-- Spell IDs ---------------------------------------------------------------------

-- Calls visit(info) with the spell info of each of the aura's names that is
-- in your spellbook, in order. C_Spell.GetSpellInfo(name) gives the rank you
-- know, and nothing for a spell you have not learned.
local function ForEachKnownSpell(aura, visit)
	local getSpellInfo = C_Spell and C_Spell.GetSpellInfo
	if type(getSpellInfo) ~= "function" then
		return
	end
	for _, name in ipairs(aura.names) do
		local ok, info = pcall(getSpellInfo, name)
		if ok and not ns.IsSecret(info) and type(info) == "table" then
			visit(info)
		end
	end
end

local function SpellIdSet(aura)
	local ids = {}
	for _, id in ipairs(aura.ids) do
		ids[id] = true
	end
	ForEachKnownSpell(aura, function(info)
		local id = info.spellID
		if not ns.IsSecret(id) and type(id) == "number" then
			ids[id] = true
		end
	end)
	return ids
end

-- The icon of the first of the aura's spells you know, or nil if you know none.
local function KnownSpellIcon(aura)
	local icon
	ForEachKnownSpell(aura, function(info)
		local iconID = info.iconID
		if icon == nil and not ns.IsSecret(iconID) and (type(iconID) == "number" or type(iconID) == "string") then
			icon = iconID
		end
	end)
	return icon
end

local function SameSet(a, b)
	for key in pairs(a) do
		if not b[key] then
			return false
		end
	end
	for key in pairs(b) do
		if not a[key] then
			return false
		end
	end
	return true
end

-- Reminders ---------------------------------------------------------------------

-- A faded, crossed-out copy of the icon, under the engine's button: Lua cannot
-- tell whether the aura is up (the button is forbidden, and aura data secret),
-- so the reminder stays shown and the engine's button covers it while the aura
-- is up. Its frame sits at the side's own level, below the aura container
-- (side + 4), whose buttons are on the same anchor. The cross stays inside
-- the disc, so a shown button hides all of it.
local REMINDER_ALPHA = 0.45
local REMINDER_CROSS_COLOUR = { 0.9, 0.15, 0.1 }
local REMINDER_CROSS_THICKNESS = 3
local REMINDER_CROSS_HALF = 11 -- each arm's reach from the centre along x and y; the disc's radius is about 18

local function IsPlainTrue(value)
	return not ns.IsSecret(value) and value == true
end

local function CreateCrossLine(frame, fromX, fromY)
	local line = frame:CreateLine(nil, "OVERLAY", nil, 1)
	line:SetThickness(REMINDER_CROSS_THICKNESS)
	line:SetColorTexture(REMINDER_CROSS_COLOUR[1], REMINDER_CROSS_COLOUR[2], REMINDER_CROSS_COLOUR[3], 1)
	line:SetStartPoint("CENTER", frame, fromX, fromY)
	line:SetEndPoint("CENTER", frame, -fromX, -fromY)
end

local function CreateReminder(side, anchor)
	local reminder = CreateFrame("Frame", nil, anchor)
	reminder:SetAllPoints(anchor)
	reminder:SetFrameLevel(side:GetFrameLevel())
	reminder:SetAlpha(REMINDER_ALPHA)
	reminder:Hide()

	local icon = reminder:CreateTexture(nil, "ARTWORK")
	icon:SetSize(ICON_ART_SIZE, ICON_ART_SIZE)
	icon:SetPoint("CENTER", reminder, "CENTER")
	icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
	icon:SetDesaturated(true)
	local mask = reminder:CreateMaskTexture()
	mask:SetTexture(TEXTURE_PATH .. "pip_fill", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(reminder)
	icon:AddMaskTexture(mask)
	reminder.icon = icon

	local ring = reminder:CreateTexture(nil, "OVERLAY")
	ring:SetTexture(TEXTURE_PATH .. "pip_empty")
	ring:SetAllPoints(reminder)

	if reminder.CreateLine then
		CreateCrossLine(reminder, -REMINDER_CROSS_HALF, REMINDER_CROSS_HALF)
		CreateCrossLine(reminder, REMINDER_CROSS_HALF, REMINDER_CROSS_HALF)
	end
	return reminder
end

-- The greyed look of a paired reminder while its partner is up: an opaque dark
-- disc that hides the reminder's cross, under a faded grey icon and ring. It
-- belongs to the partner's button (made in that button's initializeFrame), so
-- the engine shows it exactly while the partner's aura is up; no Lua reads
-- that. Its level sits between the reminder (the side's level) and the aura
-- container (side + 4), so this place's own button, when shown, covers it.
local PAIR_COVER_LEVEL_ABOVE_SIDE = 2

local function CreatePairCover(button, partnerAnchor, sideLevel)
	local cover = CreateFrame("Frame", nil, button)
	cover:SetAllPoints(partnerAnchor)
	cover:SetFrameLevel(sideLevel + PAIR_COVER_LEVEL_ABOVE_SIDE)

	local disc = cover:CreateTexture(nil, "BACKGROUND")
	disc:SetTexture(TEXTURE_PATH .. "pip_fill")
	disc:SetVertexColor(0, 0, 0, 1)
	disc:SetAllPoints(cover)

	local icon = cover:CreateTexture(nil, "ARTWORK")
	icon:SetSize(ICON_ART_SIZE, ICON_ART_SIZE)
	icon:SetPoint("CENTER", cover, "CENTER")
	icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
	icon:SetTexture(partnerAnchor.reminderIcon)
	icon:SetDesaturated(true)
	icon:SetAlpha(REMINDER_ALPHA)
	local mask = cover:CreateMaskTexture()
	mask:SetTexture(TEXTURE_PATH .. "pip_fill", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(cover)
	icon:AddMaskTexture(mask)

	local ring = cover:CreateTexture(nil, "OVERLAY")
	ring:SetTexture(TEXTURE_PATH .. "pip_empty")
	ring:SetAllPoints(cover)
	ring:SetAlpha(REMINDER_ALPHA)
end

-- Sets a reminder's icon from the spellbook; with no spell known it stays hidden.
local function UpdateReminderIcon(anchor)
	anchor.reminderIcon = KnownSpellIcon(anchor.aura)
	if anchor.reminderIcon then
		anchor.reminder.icon:SetTexture(anchor.reminderIcon)
	end
end

-- Reminders show while you are alive and, on the target's side, while the
-- target is alive and can be attacked (a curse reminder on a friend is noise).
local function RemindersWanted(unit)
	if IsPlainTrue(UnitIsDeadOrGhost(unit)) then
		return false
	end
	if unit == "target" then
		return IsPlainTrue(UnitExists(unit)) and IsPlainTrue(UnitCanAttack("player", unit))
	end
	return true
end

-- Buttons -----------------------------------------------------------------------

-- Everything a button will ever need, done in its one setup window: its
-- place (on `anchor`), a round icon with a ring, a round sweep for the time
-- left, and, for a paired aura, the cover that greys its partner's reminder.
local function InitialiseButton(button, anchor)
	button:ClearAllPoints()
	button:SetAllPoints(anchor)
	button:EnableMouse(false) -- the HUD is click-through

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetSize(ICON_ART_SIZE, ICON_ART_SIZE)
	icon:SetPoint("CENTER", button, "CENTER")
	icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
	local mask = button:CreateMaskTexture()
	mask:SetTexture(TEXTURE_PATH .. "pip_fill", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(button)
	icon:AddMaskTexture(mask)
	button:SetIcon(icon)

	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetTexture(TEXTURE_PATH .. "pip_empty")
	ring:SetAllPoints(button)

	local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	cooldown:SetAllPoints(button)
	cooldown:SetSwipeTexture(TEXTURE_PATH .. "pip_fill")
	cooldown:SetSwipeColor(0, 0, 0, SWIPE_ALPHA)
	cooldown:SetDrawEdge(false)
	cooldown:SetDrawBling(false)
	cooldown:SetReverse(true)
	if cooldown.SetUseCircularEdge then
		cooldown:SetUseCircularEdge(true)
	end
	if cooldown.SetCountdownFont then
		cooldown:SetCountdownFont(COUNTDOWN_FONT_NAME)
	end
	button:SetDurationCooldown(cooldown)

	local partner = anchor.partner
	-- With no partner spell known when the button is made, there is no
	-- reminder to grey; a button cannot be changed later, so a spell learned
	-- afterwards gets its cover on the next /reload.
	if partner and partner.reminder and partner.reminderIcon then
		CreatePairCover(button, partner, anchor.sideLevel)
	end
end

-- Containers --------------------------------------------------------------------

local containers = {} -- sideName -> { container, spec, ids = { [aura key] = id set }, anchors }
local unavailableReported = false
local petBarsShown = false -- the player's icons beside the pet's arcs sit past them

local function IconRadius(sideName, anchor)
	if sideName == "left" and petBarsShown and BesidePetBars(anchor.index, anchor.fromBottom) then
		return ICON_RADIUS_PAST_PET_BARS
	end
	return ICON_RADIUS
end

-- The anchors are the addon's own frames, so they can be moved at any time
-- (in combat too); the engine's buttons are pinned to them and follow.
local function PlaceAnchor(sideName, anchor)
	local side = ns.sides[sideName]
	-- The canvas's outer edge is the left side's left and the right side's right.
	local corner = sideName == "left" and "TOPLEFT" or "TOPRIGHT"
	local inwards = sideName == "left" and 1 or -1
	local x, y = IconPosition(anchor.index, anchor.fromBottom, IconRadius(sideName, anchor))
	anchor:ClearAllPoints()
	anchor:SetPoint("CENTER", side, corner, inwards * x, -y)
end

local function ReportUnavailable(reason)
	if not unavailableReported then
		unavailableReported = true
		ns.Print("aura icons unavailable: " .. reason)
	end
end

local function CreateSideAuras(sideName, spec)
	local side = ns.sides and ns.sides[sideName]
	if not side then
		return
	end
	local okCreate, container = pcall(CreateFrame, "AuraContainer", nil, side, AURA_CONTAINER_TEMPLATE)
	if not okCreate then
		ReportUnavailable("this client has no aura container frames.")
		return
	end
	container:SetAllPoints(side)
	container:SetFrameLevel(side:GetFrameLevel() + 4)

	-- Every anchor first, so a paired aura's button (which may be made inside
	-- AddAuraSlot) finds its partner's anchor and reminder.
	local entry = { container = container, spec = spec, ids = {}, anchors = {} }
	local anchorsByKey = {}
	ForEachAura(spec, function(aura, index, fromBottom)
		local anchor = CreateFrame("Frame", nil, side)
		anchor:SetSize(ICON_SQUARE, ICON_SQUARE)
		anchor.index, anchor.fromBottom, anchor.aura = index, fromBottom, aura
		anchor.sideLevel = side:GetFrameLevel()
		PlaceAnchor(sideName, anchor)
		if aura.remind then
			anchor.reminder = CreateReminder(side, anchor)
			UpdateReminderIcon(anchor)
		end
		entry.anchors[#entry.anchors + 1] = anchor
		anchorsByKey[aura.key] = anchor
	end)
	for _, anchor in ipairs(entry.anchors) do
		anchor.partner = anchor.aura.pair and anchorsByKey[anchor.aura.pair]
	end

	for _, anchor in ipairs(entry.anchors) do
		local aura = anchor.aura
		local ids = SpellIdSet(aura)
		entry.ids[aura.key] = ids
		container:AddAuraSlot(aura.key, spec.filter, {
			candidateFilters = { includeSpellIDs = ids },
			initializeFrame = function(button)
				ns.Safe("aura button", InitialiseButton, button, anchor)
			end,
		})
	end
	container:SetUnit(spec.unit)
	container:SetEnabled(true)
	container:Show()
	container:UpdateAllAuras()
	containers[sideName] = entry
end

-- Shows or hides a side's reminders. `force` re-applies them after their icons
-- changed; otherwise nothing is done unless the side's state has changed, as
-- this runs on every health change of the player and the target.
local function RefreshReminders(sideName, force)
	local entry = containers[sideName]
	if not entry then
		return
	end
	local wanted = RemindersWanted(entry.spec.unit)
	if wanted == entry.remindersWanted and not force then
		return
	end
	entry.remindersWanted = wanted
	for _, anchor in ipairs(entry.anchors) do
		if anchor.reminder then
			anchor.reminder:SetShown(wanted and anchor.reminderIcon ~= nil)
		end
	end
end

local function RefreshAllReminders()
	for sideName in pairs(containers) do
		RefreshReminders(sideName, true)
	end
end

local function CreateAll()
	if next(containers) or unavailableReported then
		return
	end
	local addOns = C_AddOns
	if addOns and addOns.IsAddOnLoaded and not addOns.IsAddOnLoaded(AURA_CONTAINER_ADDON) then
		if InCombatLockdown() then
			return -- loading an addon may be refused in combat; PLAYER_REGEN_ENABLED retries
		end
		if addOns.LoadAddOn then
			addOns.LoadAddOn(AURA_CONTAINER_ADDON)
		end
	end
	local classToken = PlayerClassToken()
	for sideName, sideSpec in pairs(SIDES) do
		local spec = SideAuras(sideSpec, classToken)
		if spec then
			ns.Safe("aura icons " .. sideName, CreateSideAuras, sideName, spec)
		end
	end
	RefreshAllReminders()
end

-- A newly learned spell or rank: refresh the IDs each slot accepts, and the
-- reminders' icons (a reminder appears once you learn its spell).
local function RefreshSpellIds()
	for sideName, entry in pairs(containers) do
		local changed = false
		ForEachAura(entry.spec, function(aura)
			local ids = SpellIdSet(aura)
			if not SameSet(ids, entry.ids[aura.key]) then
				entry.ids[aura.key] = ids
				entry.container:SetAuraSlotCandidateFilters(aura.key, { includeSpellIDs = ids })
				changed = true
			end
		end)
		if changed then
			entry.container:UpdateAllAuras()
		end
		for _, anchor in ipairs(entry.anchors) do
			if anchor.reminder then
				UpdateReminderIcon(anchor)
			end
		end
		RefreshReminders(sideName, true)
	end
end

-- Called by HUD.lua whenever it shows or hides the pet's arcs; remembered for
-- icons not created yet.
function ns.SetPetBarsShown(shown)
	shown = shown and true or false
	if petBarsShown == shown then
		return
	end
	petBarsShown = shown
	local entry = containers.left
	if entry then
		for _, anchor in ipairs(entry.anchors) do
			PlaceAnchor("left", anchor)
		end
	end
end

local function RefreshTarget()
	local entry = containers.right
	if entry then
		entry.container:UpdateAllAuras()
	end
	RefreshReminders("right")
end

-- Events ------------------------------------------------------------------------

local EVENTS = {
	PLAYER_ENTERING_WORLD = CreateAll,
	PLAYER_REGEN_ENABLED = CreateAll, -- only does anything if creation had to wait for combat to end
	PLAYER_TARGET_CHANGED = RefreshTarget,
	SPELLS_CHANGED = RefreshSpellIds,
}

local eventFrame = CreateFrame("Frame")

local function RegisterEvent(event)
	eventFrame:RegisterEvent(event)
end

for event in pairs(EVENTS) do
	ns.Safe("register " .. event, RegisterEvent, event)
end

eventFrame:SetScript("OnEvent", function(_, event)
	ns.Safe("auras " .. event, EVENTS[event])
end)

-- Whether a side's reminders are wanted changes with a death (UNIT_HEALTH;
-- also fires on resurrection) or with whether the target can be attacked
-- (UNIT_FLAGS, UNIT_FACTION: a duel, a mind control, an escort turning).
local REMINDER_UNIT_EVENTS = { "UNIT_HEALTH", "UNIT_FLAGS", "UNIT_FACTION" }
local SIDE_BY_UNIT = { player = "left", target = "right" }
local reminderEventFrame = CreateFrame("Frame")

local function RegisterReminderEvent(event)
	reminderEventFrame:RegisterUnitEvent(event, "player", "target")
end

for _, event in ipairs(REMINDER_UNIT_EVENTS) do
	ns.Safe("register " .. event, RegisterReminderEvent, event)
end

reminderEventFrame:SetScript("OnEvent", function(_, _, unit)
	local sideName = SIDE_BY_UNIT[unit]
	if sideName then
		ns.Safe("aura reminders", RefreshReminders, sideName)
	end
end)
