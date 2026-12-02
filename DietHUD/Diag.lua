-- /diethud diag: find out what this client allows, without ever printing a
-- secret value. Reports:
--   1. which unit APIs return secrets, for player and target, right now;
--   2. whether widgets (FontString, StatusBar) and the built-in number
--      formatters accept a secret, and what they give back;
--   3. which colour-curve and secret-helper APIs exist, and whether a colour
--      curve result can colour a bar.
-- Run out of combat, it reruns itself shortly after you next enter combat.
-- Every run is also saved to DietHUDDB.diag, readable from SavedVariables
-- after logging out.

local _, ns = ...

local UNITS = { "player", "target" }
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
		.. ", target exists: " .. Describe(UnitExists("target")))

	Emit("Unit APIs:")
	for _, unit in ipairs(UNITS) do
		ProbeUnit(unit)
	end

	Emit("Secret helpers: " .. PresentAndMissing(SECRET_HELPERS))
	Emit("Widgets given a secret:")
	ProbeWidgets()
	Emit("Colour curves:")
	ProbeCurves()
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
