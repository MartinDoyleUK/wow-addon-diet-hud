-- DietHUD aura icons: the key buffs and debuffs as round icons along the
-- outside of each arc, filling from the top of the arc downwards with no gaps.
--   left (player):  chosen buffs on you;
--   right (target): chosen debuffs of yours on the target.
--
-- Lua may not read aura data while the client keeps auras secret (in combat:
-- C_UnitAuras errors), so nothing here reads an aura. Each side has an engine
-- AuraContainer with one aura group: the engine picks the matching auras,
-- shows a button for each, and lays the buttons out in a straight column. A
-- button can only be set up inside its initializeFrame callback; afterwards it
-- is a forbidden object. So to follow the arc, each button gets the addon's
-- own icon texture, shifted sideways inside the button by an amount fixed by
-- the button's place in the column (buttons are created in column order).
-- See docs/NOTES.md, 2026-12-03.

local _, ns = ...

local TEXTURE_PATH = "Interface\\AddOns\\DietHUD\\Textures\\"
local AURA_CONTAINER_ADDON = "Blizzard_AuraContainer"
local AURA_CONTAINER_TEMPLATE = "CustomAuraContainerTemplate"
local GROUP_KEY = "DietHUDKeyAuras"

-- Geometry, in UI units on a side's canvas: x in from the canvas's outer
-- edge, y down from its top (the design pack's circle, as in
-- tools/import_design.py). Icon centres sit on a circle just outside the
-- power arc, whose outer radius is 595.
local CIRCLE_CENTRE_X, CIRCLE_CENTRE_Y = 644.5, 192
local ICON_RADIUS = 615
local FIRST_ICON_Y = 16 -- the top icon's centre: level with the top of the power arc
local ICON_PITCH = 28 -- centre to centre, down the column
local MAX_ICONS = 6

-- The round icon is built from the combo pip art: pip_fill's disc is the mask
-- (and the cooldown swipe), pip_empty's ring is the border. In a square of
-- ICON_SQUARE units the disc is 46/64 of the width and the ring 56/64.
local ICON_SQUARE = 30
local ICON_ART_SIZE = 22 -- the spell icon itself; a little larger than the disc it is cut to
local ICON_CROP = 0.08 -- trims the square border most spell icons carry
local SWIPE_ALPHA = 0.65

-- Which auras to show. `names` are looked up in the spellbook, so the rank
-- you know now is always covered; `ids` list every rank (and auras that are
-- not spellbook spells, such as procs), because an aura filter takes spell
-- IDs only.
local SIDES = {
	left = {
		unit = "player",
		filter = "HELPFUL",
		names = { "Tiger's Fury", "Rejuvenation", "Regrowth" },
		ids = {
			5217, 6793, 9845, 9846, -- Tiger's Fury
			16870, -- Clearcasting (Omen of Clarity)
			774, 1058, 1430, 2090, 2091, 3627, 8910, 9839, 9840, 9841, 25299, -- Rejuvenation
			8936, 8938, 8939, 8940, 8941, 9750, 9856, 9857, 9858, -- Regrowth
		},
	},
	right = {
		unit = "target",
		filter = "HARMFUL|PLAYER",
		names = { "Rake", "Rip", "Faerie Fire", "Faerie Fire (Feral)", "Demoralizing Roar", "Moonfire", "Pounce" },
		ids = {
			1822, 1823, 1824, 9904, -- Rake
			1079, 9492, 9493, 9752, 9894, 9896, -- Rip
			770, 778, 9749, 9907, -- Faerie Fire
			16857, 17390, 17391, 17392, -- Faerie Fire (Feral)
			99, 1735, 9490, 9747, 9898, -- Demoralizing Roar
			8921, 8924, 8925, 8926, 8927, 8928, 8929, 9833, 9834, 9835, -- Moonfire
			9005, 9823, 9827, -- Pounce
			9007, 9824, 9826, -- Pounce Bleed
		},
	},
}

-- Geometry ----------------------------------------------------------------------

-- Canvas x (in from the outer edge) of the icon circle at canvas height y.
local function IconX(y)
	local dy = CIRCLE_CENTRE_Y - y
	return CIRCLE_CENTRE_X - math.sqrt(ICON_RADIUS * ICON_RADIUS - dy * dy)
end

-- How far the icon in column place `index` (1 at the top) sits from the
-- column's own x, towards the canvas's outer edge (the arc bulges outwards
-- towards its middle).
local function OutwardShift(index)
	local y = FIRST_ICON_Y + (index - 1) * ICON_PITCH
	return IconX(FIRST_ICON_Y) - IconX(y)
end

-- Spell IDs ---------------------------------------------------------------------

local function SpellIdSet(spec)
	local ids = {}
	for _, id in ipairs(spec.ids) do
		ids[id] = true
	end
	local getSpellInfo = C_Spell and C_Spell.GetSpellInfo
	if type(getSpellInfo) == "function" then
		for _, name in ipairs(spec.names) do
			local ok, info = pcall(getSpellInfo, name)
			if ok and not ns.IsSecret(info) and type(info) == "table" then
				local id = info.spellID
				if not ns.IsSecret(id) and type(id) == "number" then
					ids[id] = true
				end
			end
		end
	end
	return ids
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

-- Buttons -----------------------------------------------------------------------

-- Everything a button will ever need, done in its one setup window. `shiftX`
-- moves the visible icon sideways inside the button (see the top comment).
local function InitialiseButton(button, shiftX)
	button:SetSize(ICON_SQUARE, ICON_PITCH)
	button:EnableMouse(false) -- the HUD is click-through, and the button is not where the icon is

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetSize(ICON_ART_SIZE, ICON_ART_SIZE)
	icon:SetPoint("CENTER", button, "CENTER", shiftX, 0)
	icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
	local mask = button:CreateMaskTexture()
	mask:SetTexture(TEXTURE_PATH .. "pip_fill", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetSize(ICON_SQUARE, ICON_SQUARE)
	mask:SetPoint("CENTER", icon, "CENTER")
	icon:AddMaskTexture(mask)
	button:SetIcon(icon)

	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetTexture(TEXTURE_PATH .. "pip_empty")
	ring:SetSize(ICON_SQUARE, ICON_SQUARE)
	ring:SetPoint("CENTER", icon, "CENTER")

	-- Time left: a round, darkening sweep over the icon, driven by the engine.
	local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
	cooldown:SetSize(ICON_SQUARE, ICON_SQUARE)
	cooldown:SetPoint("CENTER", icon, "CENTER")
	cooldown:SetSwipeTexture(TEXTURE_PATH .. "pip_fill")
	cooldown:SetSwipeColor(0, 0, 0, SWIPE_ALPHA)
	cooldown:SetDrawEdge(false)
	cooldown:SetDrawBling(false)
	cooldown:SetReverse(true)
	if cooldown.SetUseCircularEdge then
		cooldown:SetUseCircularEdge(true)
	end
	button:SetDurationCooldown(cooldown)
end

-- Containers --------------------------------------------------------------------

local containers = {} -- sideName -> { container, ids }
local unavailableReported = false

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
	local outward = sideName == "left" and -1 or 1 -- screen direction of "outwards"
	local corner = sideName == "left" and "TOPLEFT" or "TOPRIGHT"
	container:SetFrameLevel(side:GetFrameLevel() + 4)
	container:SetSize(ICON_SQUARE, MAX_ICONS * ICON_PITCH)
	-- The column: its centre line is the top icon's x; -outward is "in from
	-- the outer edge" as a screen direction.
	container:SetPoint(corner, side, corner,
		-outward * (IconX(FIRST_ICON_Y) - ICON_SQUARE / 2), -(FIRST_ICON_Y - ICON_PITCH / 2))
	container:SetFlowLayoutAxis(AnchorUtil.FlowLayoutAxis.Vertical)
	container:SetFlowLayoutAnchorPoint(corner)
	container:SetFlowLayoutGrowthDirection(
		sideName == "left" and AnchorUtil.FlowDirection.Right or AnchorUtil.FlowDirection.Left,
		AnchorUtil.FlowDirection.Down)
	container:SetFlowLayoutMaximumLineSize(MAX_ICONS * ICON_PITCH + 1)

	local ids = SpellIdSet(spec)
	local created = 0
	container:AddAuraGroup(GROUP_KEY, spec.filter, {
		maxFrameCount = MAX_ICONS,
		candidateFilters = { includeSpellIDs = ids },
		initializeFrame = function(button)
			created = created + 1
			ns.Safe("aura button", InitialiseButton, button, outward * OutwardShift(created))
		end,
		layout = {
			elementSpacing = 0,
			lineSpacing = 0,
			elementWidth = ICON_SQUARE,
			elementHeight = ICON_PITCH,
			layoutIndex = 1,
		},
	})
	container:SetAuraGroupMaxFrameCount(GROUP_KEY, MAX_ICONS)
	container:SetUnit(spec.unit)
	container:SetEnabled(true)
	container:Show()
	container:UpdateAllAuras()
	containers[sideName] = { container = container, ids = ids }
end

local function CreateAll()
	if next(containers) or unavailableReported then
		return
	end
	if not (AnchorUtil and AnchorUtil.FlowLayoutAxis and AnchorUtil.FlowDirection) then
		ReportUnavailable("this client has no flow layout for aura frames.")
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
	for sideName, spec in pairs(SIDES) do
		ns.Safe("aura icons " .. sideName, CreateSideAuras, sideName, spec)
	end
end

-- A newly learned spell or rank: refresh the IDs each group accepts.
local function RefreshSpellIds()
	for sideName, entry in pairs(containers) do
		local ids = SpellIdSet(SIDES[sideName])
		if not SameSet(ids, entry.ids) then
			entry.ids = ids
			entry.container:SetAuraGroupCandidateFilters(GROUP_KEY, { includeSpellIDs = ids })
			entry.container:UpdateAllAuras()
		end
	end
end

local function RefreshTarget()
	local entry = containers.right
	if entry then
		entry.container:UpdateAllAuras()
	end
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
