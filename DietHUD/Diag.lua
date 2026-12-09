-- /diethud diag: find out what this client allows, without ever printing a
-- secret value. Reports:
--   1. which unit APIs return secrets, for player, target and pet, right now;
--   2. whether widgets (FontString, StatusBar) and the built-in number
--      formatters accept a secret, and what they give back;
--   3. which colour-curve and secret-helper APIs exist, and whether a colour
--      curve result can colour a bar.
--   4. what aura data Lua may read, whether spell names resolve to spell IDs,
--      and whether the engine's own aura frames can be created, placed and
--      given the addon's own icon, mask and cooldown. Aura names and spell IDs
--      are listed only where the client hands them over as plain values.
-- Run out of combat, it reruns itself shortly after you next enter combat.
-- Every run is also saved to DietHUDDB.diag, readable from SavedVariables
-- after a reload or logging out; the newest few runs are kept across reloads.

local _, ns = ...

local UNITS = { "player", "target", "pet" } -- the pet for its bars; run with one out
local COMBAT_RERUN_DELAY = 1.5 -- seconds after entering combat
local MAX_NAMES_LISTED = 40

-- Each probe is { global name }, called as fn(unit), or { label, function(unit),
-- global it needs }; the global defaults to the label.
local UNIT_PROBES = {
	{ "UnitExists" },
	{ "UnitIsDeadOrGhost" },
	{ "UnitAffectingCombat" },
	{ "UnitCanAttack", function(unit) return UnitCanAttack("player", unit) end },
	{ "UnitReaction", function(unit) return UnitReaction("player", unit) end },
	{ "UnitName" },
	{ "UnitLevel" },
	{ "UnitClass" },
	{ "UnitHealth" },
	{ "UnitHealthMax" },
	{ "UnitHealthMissing" },
	{ "UnitHealthPercent" },
	{ "UnitGetTotalAbsorbs" },
	{ "UnitGetIncomingHeals" },
	{ "UnitPowerType" },
	{ "UnitPower" },
	{ "UnitPowerMax" },
	{ "UnitPowerMissing" },
	{ "UnitPowerPercent" },
	{
		"UnitPower(combo points)",
		function(unit)
			return UnitPower(unit, Enum and Enum.PowerType and Enum.PowerType.ComboPoints or 4)
		end,
		"UnitPower",
	},
}

local SECRET_HELPERS = {
	"issecretvalue", "issecrettable", "canaccessvalue", "canaccesstable",
	"canaccessallvalues", "canaccesssecrets", "hasanysecretvalues", "scrubsecretvalues",
}

local NUMBER_FORMATTERS = { "AbbreviateNumbers", "AbbreviateLargeNumbers", "BreakUpLargeNumbers" }

local CURVE_GLOBALS = { "C_CurveUtil", "CurveConstants", "CreateColor", "UnitHealthPercent", "UnitPowerPercent" }

-- Output -------------------------------------------------------------------------

local currentRun -- table of lines for the run in progress

local function Emit(line)
	ns.Print(line)
	currentRun.lines[#currentRun.lines + 1] = line
end

-- Words only, never the value itself.
local function Describe(value)
	if ns.IsSecret(value) then
		return "secret"
	end
	if value == nil then
		return "nil"
	end
	if type(value) == "boolean" then
		return value and "yes" or "no"
	end
	return "plain " .. type(value)
end

local function ShortError(err)
	if ns.IsSecret(err) then
		return "<secret error message>"
	end
	local text = type(err) == "string" and err or ("<" .. type(err) .. ">")
	text = text:gsub("^.-AddOns[/\\]DietHUD[/\\]", "") -- drop the long path
	if #text > 90 then
		text = text:sub(1, 87) .. "..."
	end
	return text
end

local function SortedKeys(tbl, filter)
	local names = {}
	if type(tbl) == "table" then
		for key, value in pairs(tbl) do
			if type(key) == "string" and (not filter or filter(key, value)) then
				names[#names + 1] = key
			end
		end
	end
	table.sort(names)
	return names
end

local function ListNames(names)
	if #names == 0 then
		return "none"
	end
	if #names > MAX_NAMES_LISTED then
		local shown = {}
		for index = 1, MAX_NAMES_LISTED do
			shown[index] = names[index]
		end
		return table.concat(shown, " ") .. " (+" .. (#names - MAX_NAMES_LISTED) .. " more)"
	end
	return table.concat(names, " ")
end

-- Probes: never store secrets in tables; classify straight from varargs -------

local function ClassifyReturns(...)
	local anySecret, anyValue = false, false
	for index = 1, select("#", ...) do
		local value = select(index, ...)
		if ns.IsSecret(value) then
			anySecret = true
		elseif value ~= nil then
			anyValue = true
		end
	end
	if anySecret then
		return "secret"
	end
	return anyValue and "plain" or "nil"
end

local function ClassifyCall(ok, ...)
	if not ok then
		return "error"
	end
	return ClassifyReturns(...)
end

local function ProbeUnit(unit)
	local groups = { secret = {}, plain = {}, ["nil"] = {}, missing = {}, error = {} }
	for _, probe in ipairs(UNIT_PROBES) do
		local label, probeFunction = probe[1], probe[2]
		local apiFunction = _G[probe[3] or label]
		local class
		if type(apiFunction) ~= "function" then
			class = "missing"
		else
			class = ClassifyCall(pcall(probeFunction or apiFunction, unit))
		end
		local group = groups[class]
		group[#group + 1] = label
	end
	local parts = {}
	for _, class in ipairs({ "secret", "plain", "nil", "missing", "error" }) do
		if #groups[class] > 0 then
			parts[#parts + 1] = class .. "[" .. table.concat(groups[class], " ") .. "]"
		end
	end
	Emit("  " .. unit .. ": " .. table.concat(parts, " "))
end

-- The first secret number any unit API hands us, for the widget tests.
local function FindSecretNumber()
	for _, unit in ipairs(UNITS) do
		for _, name in ipairs({ "UnitHealth", "UnitHealthMax", "UnitPower", "UnitPowerMax" }) do
			local apiFunction = _G[name]
			if type(apiFunction) == "function" then
				local ok, value = pcall(apiFunction, unit)
				if ok and ns.IsSecret(value) then
					return value, name .. "(" .. unit .. ")"
				end
			end
		end
	end
	return nil, nil
end

-- Hidden test widgets, created on first use.
local testFrame, testFontString, testBar

local function TestWidgets()
	if not testFrame then
		testFrame = CreateFrame("Frame", nil, UIParent)
		testFrame:Hide()
		testFontString = testFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		testBar = CreateFrame("StatusBar", nil, testFrame)
		testBar:SetSize(10, 10)
		testBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
	end
	return testFontString, testBar
end

-- Reports how one widget call went, and what reading back gives.
local function TryCall(label, method, widget, ...)
	local ok, err = pcall(method, widget, ...)
	if ok then
		return label .. " accepted"
	end
	return label .. " REJECTED (" .. ShortError(err) .. ")"
end

local function ReadBack(label, method, widget)
	local ok, value = pcall(method, widget)
	if not ok then
		return label .. " errors (" .. ShortError(value) .. ")"
	end
	return label .. " -> " .. Describe(value)
end

local function ProbeWidgets()
	local secret, source = FindSecretNumber()
	if not ns.IsSecret(secret) then
		Emit("  no unit API returned a secret just now, so the widget tests cannot run; they will in combat.")
		return
	end
	local fontString, bar = TestWidgets()
	Emit("  test secret from " .. source)

	-- Each call is a separate statement so the read-backs follow their setters.
	local setText = TryCall("SetText(secret)", fontString.SetText, fontString, secret)
	local setTextBack = ReadBack("GetText", fontString.GetText, fontString)
	local setFormatted = TryCall("SetFormattedText(\"%d\", secret)", fontString.SetFormattedText, fontString, "%d", secret)
	local setFormattedBack = ReadBack("GetText", fontString.GetText, fontString)
	Emit("  FontString: " .. setText .. "; " .. setTextBack .. "; " .. setFormatted .. "; " .. setFormattedBack)
	fontString:SetText("")

	local formatOk, formatted = pcall(string.format, "%d", secret)
	local formatResult = formatOk and Describe(formatted) or ("errors (" .. ShortError(formatted) .. ")")
	local concatOk, concatenated = pcall(function() return "x" .. secret end)
	local concatResult = concatOk and Describe(concatenated) or ("errors (" .. ShortError(concatenated) .. ")")
	Emit("  Lua: string.format(\"%d\", secret) -> " .. formatResult .. "; \"x\" .. secret -> " .. concatResult)

	local setRange = TryCall("SetMinMaxValues(0, secret)", bar.SetMinMaxValues, bar, 0, secret)
	local setValue = TryCall("SetValue(secret)", bar.SetValue, bar, secret)
	local valueBack = ReadBack("GetValue", bar.GetValue, bar)
	Emit("  StatusBar: " .. setRange .. "; " .. setValue .. "; " .. valueBack)

	-- The angled health edge pins a mask to the top of a fill whose size comes
	-- from a secret value. Does the engine allow that?
	local maskOk, maskErr = pcall(function()
		local mask = bar:CreateMaskTexture()
		mask:SetPoint("TOPLEFT", bar:GetStatusBarTexture(), "TOPLEFT")
		mask:SetPoint("TOPRIGHT", bar:GetStatusBarTexture(), "TOPRIGHT")
		mask:SetHeight(10)
		bar:GetStatusBarTexture():AddMaskTexture(mask)
	end)
	Emit("  Mask pinned to a secret-filled bar: " .. (maskOk and "accepted" or ("REJECTED (" .. ShortError(maskErr) .. ")")))
	bar:SetMinMaxValues(0, 1)

	-- Can the built-in number formatters shorten a secret (12345 -> 12.3K)?
	local formatterResults = {}
	for _, name in ipairs(NUMBER_FORMATTERS) do
		local formatter = _G[name]
		local result
		if type(formatter) ~= "function" then
			result = "missing"
		else
			local ok, formattedNumber = pcall(formatter, secret)
			result = ok and Describe(formattedNumber) or ("errors (" .. ShortError(formattedNumber) .. ")")
		end
		formatterResults[#formatterResults + 1] = name .. "(secret) -> " .. result
	end
	Emit("  Number formatters: " .. table.concat(formatterResults, "; "))
	if type(C_StringUtil) == "table" then
		Emit("  C_StringUtil: " .. ListNames(SortedKeys(C_StringUtil)))
	end
end

-- Colour curves --------------------------------------------------------------------

local function PresentAndMissing(globalNames)
	local present, missing = {}, {}
	for _, name in ipairs(globalNames) do
		if _G[name] ~= nil then
			present[#present + 1] = name
		else
			missing[#missing + 1] = name
		end
	end
	return "present[" .. table.concat(present, " ") .. "] missing[" .. table.concat(missing, " ") .. "]"
end

local function MethodNames(widget)
	local metatable = getmetatable(widget)
	local index = metatable and metatable.__index
	return SortedKeys(index, function(name)
		local lower = name:lower()
		return lower:find("boolean") or lower:find("curve") or lower:find("secret")
	end)
end

-- Build a red-to-green colour curve and see whether its result can colour a bar.
local function TestColourCurve()
	if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and CreateColor and UnitHealthPercent) then
		return "skipped (needs C_CurveUtil.CreateColorCurve, CreateColor and UnitHealthPercent)"
	end
	local ok, curve = pcall(C_CurveUtil.CreateColorCurve)
	if not ok or not curve then
		return "CreateColorCurve errors (" .. ShortError(curve) .. ")"
	end
	local pointsOk, pointsErr = pcall(function()
		curve:AddPoint(0, CreateColor(1, 0, 0, 1))
		curve:AddPoint(1, CreateColor(0, 1, 0, 1))
	end)
	if not pointsOk then
		return "AddPoint errors (" .. ShortError(pointsErr) .. ")"
	end
	local percentOk, colour = pcall(UnitHealthPercent, "player", true, curve)
	if not percentOk then
		return "UnitHealthPercent(player, true, curve) errors (" .. ShortError(colour) .. ")"
	end
	if ns.IsSecret(colour) then
		return "UnitHealthPercent(player, true, curve) -> secret (not a colour object)"
	end
	if type(colour) ~= "table" or type(colour.GetRGB) ~= "function" then
		return "UnitHealthPercent(player, true, curve) -> " .. Describe(colour) .. ", no GetRGB"
	end
	local _, bar = TestWidgets()
	local rgbOk, red = pcall(colour.GetRGB, colour)
	local componentSecrecy = rgbOk and Describe(red) or ("errors (" .. ShortError(red) .. ")")
	local colourOk, colourErr = pcall(function()
		bar:SetStatusBarColor(colour:GetRGB())
	end)
	return "UnitHealthPercent(player, true, curve) -> colour object, red component "
		.. componentSecrecy .. "; SetStatusBarColor(colour:GetRGB()) "
		.. (colourOk and "accepted" or ("REJECTED (" .. ShortError(colourErr) .. ")"))
end

local function ProbeCurves()
	Emit("  globals: " .. PresentAndMissing(CURVE_GLOBALS))
	if type(C_CurveUtil) == "table" then
		Emit("  C_CurveUtil: " .. ListNames(SortedKeys(C_CurveUtil)))
	end
	if type(CurveConstants) == "table" then
		Emit("  CurveConstants: " .. ListNames(SortedKeys(CurveConstants)))
	end
	if Enum and type(Enum.LuaCurveType) == "table" then
		Emit("  Enum.LuaCurveType: " .. ListNames(SortedKeys(Enum.LuaCurveType)))
	end
	local _, bar = TestWidgets()
	local texture = bar:GetStatusBarTexture()
	Emit("  StatusBar methods (boolean/curve/secret): " .. ListNames(MethodNames(bar)))
	if texture then
		Emit("  Texture methods (boolean/curve/secret): " .. ListNames(MethodNames(texture)))
	end
	Emit("  colour curve test: " .. TestColourCurve())
	local castGlobals = PresentAndMissing({ "UnitCastingDuration", "UnitChannelDuration", "UnitCastingInfo", "UnitChannelInfo" })
	local timerMethod = type(bar.SetTimerDuration) == "function" and "present" or "MISSING"
	local timerEnums = (Enum and Enum.StatusBarTimerDirection and Enum.StatusBarInterpolation) and "present" or "MISSING"
	Emit("  cast bar APIs: " .. castGlobals .. "; StatusBar:SetTimerDuration " .. timerMethod .. "; timer enums " .. timerEnums)
	Emit("  other globals named *curve* or *secret*: " .. ListNames(SortedKeys(_G, function(name)
		local lower = name:lower()
		if not (lower:find("curve") or lower:find("secret")) then
			return false
		end
		-- Already reported above.
		for _, known in ipairs(CURVE_GLOBALS) do
			if known == name then return false end
		end
		for _, known in ipairs(SECRET_HELPERS) do
			if known == name then return false end
		end
		return true
	end)))
end

-- Auras ---------------------------------------------------------------------------
-- Groundwork for showing buffs and debuffs. Reports what aura data Lua may
-- read, whether spell names resolve to spell IDs, and whether the engine's own
-- aura frames (which show an aura without Lua reading it) can be created,
-- placed by the addon and given the addon's own icon texture, mask and
-- cooldown.

local AURA_CONTAINER_ADDON = "Blizzard_AuraContainer"
local AURA_CONTAINER_TEMPLATE = "CustomAuraContainerTemplate"
local AURA_FILTERS = { "HELPFUL", "HARMFUL", "HARMFUL|PLAYER" }
local AURA_FIELDS = {
	"name", "spellId", "icon", "duration", "expirationTime", "applications",
	"sourceUnit", "isFromPlayerOrPlayerPet", "auraInstanceID",
}
local MAX_AURAS_LISTED = 12
-- Looked up by name, to see whether names resolve to the spell IDs an aura
-- filter needs (so the auras to show need not be listed rank by rank).
local SPELL_NAMES = {
	"Rake", "Rip", "Faerie Fire", "Faerie Fire (Feral)", "Demoralizing Roar", "Moonfire",
	"Tiger's Fury", "Rejuvenation", "Regrowth", "Bash", "Pounce", "Entangling Roots",
}
local CONTAINER_KEYWORDS = { "aura", "slot", "group", "layout", "unit", "enabled", "enchant" }
local BUTTON_KEYWORDS = {
	"aura", "icon", "cooldown", "duration", "count", "dispel", "mask", "tooltip", "anim", "cancel",
}
local CIRCLE_MASK_TEXTURE = "Interface\\CharacterFrame\\TempPortraitAlphaMask"

local function DescribeResult(ok, value)
	if not ok then
		return "error (" .. ShortError(value) .. ")"
	end
	return Describe(value)
end

-- Methods whose name contains one of the keywords, from the widget's own
-- table (mixins) and its metatable (the widget type).
local function WidgetMethodNames(widget, keywords)
	local function Matches(name, value)
		if type(value) ~= "function" then
			return false
		end
		local lower = name:lower()
		for _, keyword in ipairs(keywords) do
			if lower:find(keyword, 1, true) then
				return true
			end
		end
		return false
	end
	local seen, names = {}, {}
	local meta = getmetatable(widget)
	for _, source in ipairs({ widget, meta and meta.__index }) do
		for _, name in ipairs(SortedKeys(source, Matches)) do
			if not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
	end
	table.sort(names)
	return names
end

-- One aura's fields as words, plus "name=spellId" when both are plain.
local function DescribeAura(aura)
	local fields = {}
	for _, field in ipairs(AURA_FIELDS) do
		fields[#fields + 1] = field .. " " .. Describe(aura[field])
	end
	local listing
	if not ns.IsSecret(aura.name) and not ns.IsSecret(aura.spellId) and aura.name ~= nil then
		listing = tostring(aura.name) .. "=" .. tostring(aura.spellId)
	end
	return table.concat(fields, ", "), listing
end

-- Takes pcall(C_UnitAuras.GetAuraSlots, unit, filter): ok, continuation
-- token, then one slot number per aura.
local function DescribeAuraSlots(unit, ok, token, ...)
	if not ok then
		return "error (" .. ShortError(token) .. ")"
	end
	local count = select("#", ...)
	if count == 0 then
		return "no auras"
	end
	local firstFields
	local listed = {}
	for index = 1, count do
		local slot = select(index, ...)
		local okData, aura = pcall(C_UnitAuras.GetAuraDataBySlot, unit, slot)
		if okData and not ns.IsSecret(aura) and type(aura) == "table" then
			local okDescribe, fields, listing = pcall(DescribeAura, aura)
			if okDescribe then
				firstFields = firstFields or fields
				if listing and #listed < MAX_AURAS_LISTED then
					listed[#listed + 1] = listing
				end
			else
				firstFields = firstFields or ("reading its fields errors (" .. ShortError(fields) .. ")")
			end
		elseif not firstFields then
			firstFields = okData and ("aura data " .. Describe(aura)) or ("GetAuraDataBySlot errors (" .. ShortError(aura) .. ")")
		end
	end
	local text = count .. " aura(s); first: " .. (firstFields or "unreadable")
	if #listed > 0 then
		text = text .. "; readable: " .. table.concat(listed, ", ")
	end
	return text
end

local function ProbeAuraData()
	if type(C_Secrets) == "table" then
		Emit("  C_Secrets: " .. ListNames(SortedKeys(C_Secrets)))
		if type(C_Secrets.ShouldAurasBeSecret) == "function" then
			Emit("  C_Secrets.ShouldAurasBeSecret(): " .. DescribeResult(pcall(C_Secrets.ShouldAurasBeSecret)))
		end
	end
	if type(C_UnitAuras) ~= "table" then
		Emit("  C_UnitAuras: MISSING")
		return
	end
	Emit("  C_UnitAuras: " .. ListNames(SortedKeys(C_UnitAuras)))
	if not (C_UnitAuras.GetAuraSlots and C_UnitAuras.GetAuraDataBySlot) then
		Emit("  GetAuraSlots / GetAuraDataBySlot: MISSING")
		return
	end
	for _, unit in ipairs(UNITS) do
		if unit == "player" or UnitExists(unit) then
			for _, filter in ipairs(AURA_FILTERS) do
				Emit("  " .. unit .. " " .. filter .. ": "
					.. DescribeAuraSlots(unit, pcall(C_UnitAuras.GetAuraSlots, unit, filter)))
			end
		end
	end
end

local function ProbeSpellNames()
	local getSpellInfo = C_Spell and C_Spell.GetSpellInfo
	if type(getSpellInfo) ~= "function" then
		Emit("  spell IDs by name: C_Spell.GetSpellInfo MISSING")
		return
	end
	local parts = {}
	for _, name in ipairs(SPELL_NAMES) do
		local ok, info = pcall(getSpellInfo, name)
		local result
		if not ok then
			result = "error"
		elseif ns.IsSecret(info) then
			result = "secret"
		elseif type(info) == "table" then
			local spellId = info.spellID
			result = ns.IsSecret(spellId) and "secret id" or tostring(spellId)
		else
			result = "not known"
		end
		parts[#parts + 1] = name .. "=" .. result
	end
	Emit("  spell IDs by name: " .. table.concat(parts, ", "))
end

-- What the addon may do to an engine aura button: place it, and hand it an
-- icon texture (masked to a circle) and a cooldown of the addon's own. The
-- engine may call this later than AddAuraSlot returns, so it reports itself.
local function ProbeAuraButton(button)
	Emit("    aura button methods: " .. ListNames(WidgetMethodNames(button, BUTTON_KEYWORDS)))
	Emit("    " .. TryCall("place it (ClearAllPoints, SetPoint, SetSize)", function(frame)
		frame:ClearAllPoints()
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		frame:SetSize(24, 24)
	end, button))
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints(button)
	Emit("    " .. TryCall("SetIcon(our texture)", button.SetIcon, button, icon))
	Emit("    " .. TryCall("circular mask on our icon texture", function(texture)
		local mask = button:CreateMaskTexture()
		mask:SetTexture(CIRCLE_MASK_TEXTURE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(texture)
		texture:AddMaskTexture(mask)
	end, icon))
	local okCooldown, cooldown = pcall(CreateFrame, "Cooldown", nil, button, "CooldownFrameTemplate")
	if not okCooldown then
		Emit("    Cooldown frame: REJECTED (" .. ShortError(cooldown) .. ")")
		return
	end
	cooldown:SetAllPoints(button)
	Emit("    " .. TryCall("SetDurationCooldown(our cooldown)", button.SetDurationCooldown, button, cooldown)
		.. "; cooldown circular edge " .. (type(cooldown.SetUseCircularEdge) == "function" and "present" or "MISSING")
		.. "; swipe texture " .. (type(cooldown.SetSwipeTexture) == "function" and "present" or "MISSING"))
end

local auraProbeContainer -- created once; frames cannot be destroyed
local auraProbeSlotCount = 0

-- Icons that stack from the top of an arc need an aura GROUP: the engine
-- shows the first few matching auras in order, with no gaps, and lays their
-- buttons out in a straight line. To follow the arc, the addon must either
-- move each button itself or shift its own icon inside each button by an
-- amount that depends on the button's place in the line. So this reports
-- whether a group can be made, whether its buttons can be moved after the
-- engine has laid them out, and whether button N of the group is the Nth in
-- the line (from where each one sits, if the client lets Lua read that).
local AURA_PROBE_GROUP = "DietHUDProbeGroup"
local AURA_PROBE_GROUP_SIZE = 3
local auraProbeGroupAdded = false
local auraProbeGroupCreated = 0

local function DescribePosition(frame)
	local okTop, top = pcall(frame.GetTop, frame)
	local okLeft, left = pcall(frame.GetLeft, frame)
	if not (okTop and okLeft) then
		return "position unreadable (errors)"
	end
	if ns.IsSecret(top) or ns.IsSecret(left) then
		return "position secret"
	end
	if type(top) ~= "number" or type(left) ~= "number" then
		return "position not set"
	end
	return ("left %d, top %d"):format(left, top)
end

local function AddProbeGroup(container)
	if auraProbeGroupAdded then
		return
	end
	auraProbeGroupAdded = true
	local options = {
		maxFrameCount = AURA_PROBE_GROUP_SIZE,
		initializeFrame = function(button)
			auraProbeGroupCreated = auraProbeGroupCreated + 1
			local order = auraProbeGroupCreated
			local okInit, err = pcall(function()
				button:SetSize(24, 24)
				local icon = button:CreateTexture(nil, "ARTWORK")
				-- Shifted sideways by the creation order, as the arc layout would.
				icon:SetSize(24, 24)
				icon:SetPoint("CENTER", button, "CENTER", order * 4, 0)
				button:SetIcon(icon)
				button.dietHUDProbeOrder = order
			end)
			Emit("    group initializeFrame call " .. order .. ": "
				.. (okInit and "size, shifted icon and SetIcon accepted" or ("errors (" .. ShortError(err) .. ")")))
		end,
	}
	Emit("  " .. TryCall("AddAuraGroup(HELPFUL, max " .. AURA_PROBE_GROUP_SIZE .. ")",
		container.AddAuraGroup, container, AURA_PROBE_GROUP, "HELPFUL", options))
	local flowAxis = AnchorUtil and AnchorUtil.FlowLayoutAxis
	Emit("  AnchorUtil.FlowLayoutAxis: " .. ListNames(SortedKeys(flowAxis)))
	if type(flowAxis) == "table" and flowAxis.Vertical ~= nil then
		Emit("  " .. TryCall("SetFlowLayoutAxis(Vertical)", container.SetFlowLayoutAxis, container, flowAxis.Vertical))
	end
	Emit("  enums named *AuraSort* or *FlowLayout*: " .. ListNames(SortedKeys(Enum, function(name)
		return name:find("AuraSort") ~= nil or name:find("FlowLayout") ~= nil
	end)))
end

-- After the container has updated: each group button's place, then whether
-- it can still be moved.
local function ReportProbeGroup(container)
	local okCount, count = pcall(container.GetAuraGroupFrameCount, container, AURA_PROBE_GROUP)
	if not okCount then
		Emit("  GetAuraGroupFrameCount: error (" .. ShortError(count) .. ")")
		return
	end
	if ns.IsSecret(count) or type(count) ~= "number" then
		Emit("  GetAuraGroupFrameCount: " .. Describe(count))
		return
	end
	Emit("  group buttons: " .. count .. " (up to " .. AURA_PROBE_GROUP_SIZE .. ", one per buff on you)")
	for index = 1, math.min(count, AURA_PROBE_GROUP_SIZE) do
		local okFrame, frame = pcall(container.GetAuraGroupFrame, container, AURA_PROBE_GROUP, index)
		if not okFrame then
			Emit("    button " .. index .. ": GetAuraGroupFrame errors (" .. ShortError(frame) .. ")")
		elseif ns.IsSecret(frame) or type(frame) ~= "table" then
			Emit("    button " .. index .. ": " .. Describe(frame))
		else
			local order = frame.dietHUDProbeOrder
			Emit("    button " .. index .. ": created " .. (type(order) == "number" and ("#" .. order) or "unmarked")
				.. "; " .. ReadBack("IsShown", frame.IsShown, frame) .. "; " .. DescribePosition(frame))
			Emit("      " .. TryCall("move it after layout (ClearAllPoints, SetPoint)", function(button)
				button:ClearAllPoints()
				button:SetPoint("CENTER", UIParent, "CENTER", 40, -30 * index)
			end, frame) .. "; then " .. DescribePosition(frame))
		end
	end
end

local function ProbeAuraFrames()
	local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded
	if type(isLoaded) == "function" then
		local loadedNow = isLoaded(AURA_CONTAINER_ADDON)
		if loadedNow ~= true and not InCombatLockdown() and type(C_AddOns.LoadAddOn) == "function" then
			local okLoad = pcall(C_AddOns.LoadAddOn, AURA_CONTAINER_ADDON)
			Emit("  " .. AURA_CONTAINER_ADDON .. ": not loaded; loading on demand "
				.. (okLoad and "ran" or "errored") .. ", now loaded: " .. Describe(isLoaded(AURA_CONTAINER_ADDON)))
		else
			Emit("  " .. AURA_CONTAINER_ADDON .. ": loaded: " .. Describe(loadedNow))
		end
	end

	if not auraProbeContainer then
		local okCreate, container = pcall(CreateFrame, "AuraContainer", nil, UIParent, AURA_CONTAINER_TEMPLATE)
		if not okCreate then
			Emit("  CreateFrame(AuraContainer): REJECTED (" .. ShortError(container) .. ")")
			return
		end
		-- On screen but invisible, so the engine still updates it.
		container:SetSize(1, 1)
		container:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
		container:SetAlpha(0)
		auraProbeContainer = container
		Emit("  CreateFrame(AuraContainer): accepted; methods: "
			.. ListNames(WidgetMethodNames(container, CONTAINER_KEYWORDS)))
	end
	local container = auraProbeContainer

	-- A new slot each run, so the combat rerun shows whether slots can be
	-- added in combat.
	auraProbeSlotCount = auraProbeSlotCount + 1
	local slotKey = "DietHUDProbe" .. auraProbeSlotCount
	local when = InCombatLockdown() and "in combat" or "out of combat"
	local options = {
		initializeFrame = function(button)
			Emit("    initializeFrame called for " .. slotKey .. ":")
			local okProbe, err = pcall(ProbeAuraButton, button)
			if not okProbe then
				Emit("    aura button probe errors (" .. ShortError(err) .. ")")
			end
		end,
	}
	local okSlot, slotFrame = pcall(container.AddAuraSlot, container, slotKey, "HELPFUL", options)
	Emit("  AddAuraSlot(" .. slotKey .. ", HELPFUL) " .. when .. ": "
		.. (okSlot and ("accepted, returned " .. Describe(slotFrame)) or ("REJECTED (" .. ShortError(slotFrame) .. ")")))
	AddProbeGroup(container)
	Emit("  " .. TryCall("SetUnit(player), SetEnabled(true), UpdateAllAuras()", function(frame)
		frame:SetUnit("player")
		frame:SetEnabled(true)
		frame:UpdateAllAuras()
	end, container))
	if okSlot and not ns.IsSecret(slotFrame) and type(slotFrame) == "table" then
		Emit("  " .. ReadBack("slot frame IsShown (with a buff on you it should be yes)", slotFrame.IsShown, slotFrame))
	end
	ReportProbeGroup(container)
	pcall(container.SetEnabled, container, false)
end

-- Runs ------------------------------------------------------------------------------

local function RunNow(label)
	currentRun = { label = label, time = date("%Y-%m-%d %H:%M:%S"), lines = {} }
	if DietHUDDB and DietHUDDB.diag then
		DietHUDDB.diag[#DietHUDDB.diag + 1] = currentRun
	end

	local version, build = GetBuildInfo()
	local inInstance, instanceType = IsInInstance()
	Emit("|cffffff00diag (" .. label .. ")|r client " .. tostring(version) .. "." .. tostring(build)
		.. ", in combat: " .. Describe(InCombatLockdown())
		.. ", instance: " .. (inInstance and tostring(instanceType) or "none")
		.. ", target exists: " .. Describe(UnitExists("target"))
		.. ", pet exists: " .. Describe(UnitExists("pet")))

	Emit("Unit APIs:")
	for _, unit in ipairs(UNITS) do
		ProbeUnit(unit)
	end

	Emit("Secret helpers: " .. PresentAndMissing(SECRET_HELPERS))
	Emit("Widgets given a secret:")
	ProbeWidgets()
	Emit("Colour curves:")
	ProbeCurves()
	Emit("Auras:")
	ProbeAuraData()
	ProbeSpellNames()
	Emit("Aura frames:")
	ProbeAuraFrames()
	Emit("|cffffff00diag done|r (saved to DietHUDDB.diag)")
end

local combatWatcher = CreateFrame("Frame")
combatWatcher:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_REGEN_DISABLED")
	C_Timer.After(COMBAT_RERUN_DELAY, function()
		ns.Safe("diag (combat rerun)", RunNow, "automatic, " .. COMBAT_RERUN_DELAY .. "s into combat")
	end)
end)

function ns.RunDiagnostics()
	if InCombatLockdown() then
		RunNow("in combat")
		return
	end
	RunNow("out of combat")
	combatWatcher:RegisterEvent("PLAYER_REGEN_DISABLED")
	ns.Print("armed: diag runs again " .. COMBAT_RERUN_DELAY .. "s after you next enter combat. Target something and attack it.")
end
