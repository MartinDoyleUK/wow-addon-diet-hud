-- One food-and-drink macro, "DietFeed", rewritten out of combat so that a
-- press eats only while your health is below full and drinks only while your
-- mana is, using whatever in your bags restores the most.
--
-- The bag scan and tooltip parsing are adapted from AutoFeed by Vebjorn
-- Baustad (MIT, see AutoFeed-LICENSE.txt).
--
-- Health and mana are secret values, so "below full" cannot be tested. What
-- the addon can see is that a value changed: out of combat a bar below full
-- keeps regenerating, and so keeps changing, until it is full. So a change
-- marks a bar as needing food or water, and a quiet spell clears it.

local _, ns = ...

local MACRO_NAME = "DietFeed"
local MACRO_MARKER = "#DietHUD" -- the second line of every body written here; the game ignores it
local MACRO_ICON = 134400 -- the "?" icon, which lets #showtooltip choose
local MANA = Enum and Enum.PowerType and Enum.PowerType.Mana or 0

local QUIET_SECONDS = 4 -- no change for this long out of combat means full
local MANA_PAUSE_SECONDS = 5 -- mana may not regenerate for this long after a cast
local TAP_SECONDS = 1 -- mana changes this soon after a tap are the tap itself
local REFRESH_SECONDS = 0.5
local LOAD_RETRY_SECONDS = 1.5
local MAX_LOAD_RETRIES = 8

local LAST_BAG = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4

local CLASS_CONSUMABLE, SUBCLASS_POTION, SUBCLASS_FOOD = 0, 1, 5
local CLASS_TRADE_GOODS, SUBCLASS_MEAT = 7, 8 -- Forever files raw fish here

-- Which food is used first: a lower tier always beats a higher one.
local TIER_PLAIN, TIER_WELL_FED, TIER_RAW = 1, 2, 3

-- What is below full ----------------------------------------------------------

local needed = { health = false, mana = false }
local quietAt = { health = 0, mana = 0 } -- when each counts as full, if nothing changes
local lastCastAt, lastTapAt = -math.huge, -math.huge

-- Life Tap and Dark Pact: they give mana, so the change they cause says
-- nothing about whether mana is still below full.
local tapNames = {}
local function LoadTapNames()
	for _, spellID in ipairs({ 1454, 18220 }) do
		local info = C_Spell.GetSpellInfo(spellID)
		if info and info.name then
			tapNames[info.name] = true
		end
	end
end

local function NoteChange(resource)
	local now = GetTime()
	if resource == "mana" and now - lastTapAt < TAP_SECONDS then
		return
	end
	local from = now
	if resource == "mana" then
		from = math.max(now, lastCastAt + MANA_PAUSE_SECONDS)
	end
	needed[resource] = true
	quietAt[resource] = from + QUIET_SECONDS
end

local function NoteCast(spellID)
	local now = GetTime()
	local info = not ns.IsSecret(spellID) and spellID and C_Spell.GetSpellInfo(spellID)
	if info and not ns.IsSecret(info.name) and info.name and tapNames[info.name] then
		-- Assume the tap filled the bar. If it did not, the next tick of
		-- regeneration says so and water comes back.
		lastTapAt = now
		needed.mana = false
		return
	end
	lastCastAt = now
	if needed.mana then
		quietAt.mana = math.max(quietAt.mana, now + MANA_PAUSE_SECONDS + QUIET_SECONDS)
	end
end

-- Bars that stop changing in combat are not necessarily full (health does not
-- regenerate there), so the quiet spell is only counted out of combat.
local function RestartQuiet()
	local now = GetTime()
	quietAt.health = now + QUIET_SECONDS
	quietAt.mana = math.max(now, lastCastAt + MANA_PAUSE_SECONDS) + QUIET_SECONDS
end

local function ExpireNeeds()
	local now = GetTime()
	for resource, isNeeded in pairs(needed) do
		if isNeeded and now >= quietAt[resource] then
			needed[resource] = false
		end
	end
end

-- Reading the bags -------------------------------------------------------------

local function ToNumber(text)
	return tonumber((text:gsub(",", "")))
end

-- How much of a resource one lowercased tooltip line restores, or nil. One
-- line can restore both, as "1200 health and mana" or "2148 health and 4410
-- mana"; [^%.] keeps the match inside the sentence.
local function ParseRestore(line, resource)
	local other = resource == "health" and "mana" or "health"
	local amount = line:match("restores%s+([%d,]+)%s+" .. other .. "%s+and%s+" .. resource)
		or line:match("restores%s+([%d,]+)%s+" .. resource .. "%s+and%s+" .. other)
		or line:match("restores[^%.]-([%d,]+)%s+" .. resource)
	return amount and ToNumber(amount)
end

local itemCache = {} -- itemID -> food record, or false for anything else
local scanIncomplete = false

local function ReadItem(bag, slot, itemID)
	local cached = itemCache[itemID]
	if cached ~= nil then
		return cached
	end
	local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
	local isRaw = classID == CLASS_TRADE_GOODS and subClassID == SUBCLASS_MEAT
	if not isRaw and (classID ~= CLASS_CONSUMABLE or subClassID == SUBCLASS_POTION) then
		itemCache[itemID] = false
		return false
	end

	local name, _, _, _, requiredLevel = C_Item.GetItemInfo(itemID)
	local tooltip = C_TooltipInfo.GetBagItem(bag, slot)
	if not name or not tooltip or not tooltip.lines or #tooltip.lines == 0 then
		C_Item.RequestLoadItemDataByID(itemID)
		scanIncomplete = true
		return false
	end

	local health, mana, overTime, wellFed, hasUseText = 0, 0, false, false, false
	for _, tooltipLine in ipairs(tooltip.lines) do
		local text = tooltipLine.leftText
		if not ns.IsSecret(text) and type(text) == "string" then
			local line = text:lower()
			local lineHealth, lineMana = ParseRestore(line, "health"), ParseRestore(line, "mana")
			health, mana = lineHealth or health, lineMana or mana
			if (lineHealth or lineMana) and line:find("over%s+%d") then
				overTime = true
			end
			wellFed = wellFed or line:find("well fed", 1, true) ~= nil
			hasUseText = hasUseText or line:find("^use:%s*%S") ~= nil
		end
	end

	if health == 0 and mana == 0 then
		if hasUseText or subClassID ~= SUBCLASS_FOOD then
			itemCache[itemID] = false
		else
			scanIncomplete = true -- the use text has not arrived yet
		end
		return false
	end
	if not overTime and subClassID ~= SUBCLASS_FOOD then
		itemCache[itemID] = false -- instant: a healthstone, a mana gem
		return false
	end
	local record = {
		id = itemID,
		name = name,
		health = health,
		mana = mana,
		requiredLevel = requiredLevel or 0,
		conjured = name:lower():find("conjured", 1, true) ~= nil,
		tier = isRaw and TIER_RAW or wellFed and TIER_WELL_FED or TIER_PLAIN,
	}
	itemCache[itemID] = record
	return record
end

-- Plain food first, then the most restored, then conjured (free to replace),
-- then the smaller stack.
local function IsBetter(candidate, best, resource)
	if not best then
		return true
	end
	local a, b = candidate.item, best.item
	if a.tier ~= b.tier then
		return a.tier < b.tier
	end
	if a[resource] ~= b[resource] then
		return a[resource] > b[resource]
	end
	if a.conjured ~= b.conjured then
		return a.conjured
	end
	if candidate.count ~= best.count then
		return candidate.count < best.count
	end
	return a.id < b.id
end

local bestFood, bestDrink -- records, or nil
local bagsChanged = true
local loadRetries = 0

local function UsesMana()
	local maximum = UnitPowerMax("player", MANA)
	return not ns.IsSecret(maximum) and (maximum or 0) > 0
end

local function ScanBags()
	bagsChanged = false
	scanIncomplete = false
	local level = UnitLevel("player")
	local food, drink
	for bag = 0, LAST_BAG do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local item = info and info.itemID and ReadItem(bag, slot, info.itemID)
			if item and item.requiredLevel <= level then
				local candidate = { item = item, count = info.stackCount or 1 }
				if item.health > 0 and IsBetter(candidate, food, "health") then
					food = candidate
				end
				if item.mana > 0 and IsBetter(candidate, drink, "mana") then
					drink = candidate
				end
			end
		end
	end
	bestFood = food and food.item
	bestDrink = UsesMana() and drink and drink.item or nil

	-- Item data arrives late after login or looting: look again, a few times.
	if scanIncomplete and loadRetries < MAX_LOAD_RETRIES then
		loadRetries = loadRetries + 1
		C_Timer.After(LOAD_RETRY_SECONDS, function()
			bagsChanged = true
		end)
	end
end

-- Whether you are eating and drinking already --------------------------------

local function ReadConsuming()
	local foodSpell = bestFood and C_Item.GetItemSpell(bestFood.id)
	local drinkSpell = bestDrink and C_Item.GetItemSpell(bestDrink.id)
	local eating, drinking = false, false
	for index = 1, 255 do
		if not C_Secrets.ShouldUnitAuraIndexBeSecret("player", index, "HELPFUL") then
			local aura = C_UnitAuras.GetAuraDataByIndex("player", index, "HELPFUL")
			if not aura then
				break
			end
			local name = aura.name
			if not ns.IsSecret(name) and name then
				local both = name == "Refreshment" or name == "Food & Drink"
				eating = eating or both or name == "Food" or name == foodSpell
				drinking = drinking or both or name == "Drink" or name == drinkSpell
			end
		end
	end
	return eating, drinking
end

-- The macro -----------------------------------------------------------------------

-- Built only from fixed text and item IDs. An item that is not needed keeps a
-- line that works with Shift held or a right-click, in case the guess is wrong.
local function BuildBody()
	if not bestFood and not bestDrink then
		return "#showtooltip\n" .. MACRO_MARKER .. '\n/run print("DietHUD: no food or water in your bags")'
	end
	local eating, drinking = ReadConsuming()
	local eat = bestFood and needed.health and not eating or false
	local drink = bestDrink and needed.mana and not drinking or false
	if eat and drink then
		-- One item that restores both does for both.
		if bestFood.mana > 0 then
			drink = false
		elseif bestDrink.health > 0 then
			eat = false
		end
	end

	local lines = {}
	local function AddLine(item, isNeeded)
		lines[#lines + 1] = (isNeeded and "/use item:%d" or "/use [mod:shift][btn:2] item:%d"):format(item.id)
	end
	if bestFood and bestDrink and bestFood.id == bestDrink.id then
		AddLine(bestFood, eat or drink)
	else
		if bestFood then
			AddLine(bestFood, eat)
		end
		if bestDrink then
			AddLine(bestDrink, drink)
		end
	end
	local shown = (drink and not eat) and bestDrink or bestFood or bestDrink
	return ("#showtooltip item:%d\n%s\n"):format(shown.id, MACRO_MARKER) .. table.concat(lines, "\n")
end

-- Never touch a macro of the same name that somebody else wrote, or one of
-- ours that has been changed: it must carry the marker and hold nothing but
-- lines DietHUD writes. The lines alone prove nothing, being ordinary ones.
local function IsOurBody(body)
	if type(body) ~= "string" then
		return false
	end
	local count = 0
	for line in body:gmatch("[^\n]+") do
		count = count + 1
		local ours
		if count == 1 then
			ours = line == "#showtooltip" or line:find("^#showtooltip item:%d+$")
		elseif count == 2 then
			ours = line == MACRO_MARKER
		else
			ours = line:find("^/use item:%d+$")
				or line:find("^/use %[mod:shift%]%[btn:2%] item:%d+$")
				or line:find('^/run print%("DietHUD: ')
		end
		if not ours then
			return false
		end
	end
	return count > 2
end

local lastBody
local warnedForeign = false

local function MacroIndex()
	local index = GetMacroIndexByName(MACRO_NAME)
	return index and index > 0 and index or nil
end

local function Refresh()
	if InCombatLockdown() then
		return -- macros cannot change in combat
	end
	ExpireNeeds()
	local index = MacroIndex()
	if not index then
		lastBody = nil
		return
	end
	if MacroFrame and MacroFrame:IsShown() then
		return -- an edit now would throw away what you are typing there
	end
	if bagsChanged then
		ScanBags()
	end
	local body = BuildBody()
	if body == lastBody then
		return
	end
	if not IsOurBody(GetMacroBody(index)) then
		if not warnedForeign then
			warnedForeign = true
			ns.Print("the macro " .. MACRO_NAME .. " is not marked as DietHUD's, so it is left alone. If it is yours to hand over, make "
				.. MACRO_MARKER .. " its second line; otherwise rename it and use /diethud feed.")
		end
		return
	end
	EditMacro(index, MACRO_NAME, MACRO_ICON, body)
	lastBody = body
end

-- /diethud feed: make the macro if it is missing, then say what it would do.
function ns.RunFeedCommand()
	if InCombatLockdown() then
		ns.Print("macros can't change in combat; try again after the fight.")
		return
	end
	bagsChanged, loadRetries = true, 0
	ScanBags()
	if not MacroIndex() then
		local _, characterCount = GetNumMacros()
		if characterCount >= (MAX_CHARACTER_MACROS or 30) then
			ns.Print("your character macro slots are full. Free one and try again.")
			return
		end
		CreateMacro(MACRO_NAME, MACRO_ICON, BuildBody(), true)
		ns.Print("made the macro " .. MACRO_NAME .. ". Drag it from the Macros window (character tab) to your bar.")
	end
	warnedForeign = false
	Refresh()
	ns.Print("food: " .. (bestFood and bestFood.name or "none") .. "; health " .. (needed.health and "below full" or "full"))
	if UsesMana() then
		ns.Print("water: " .. (bestDrink and bestDrink.name or "none") .. "; mana " .. (needed.mana and "below full" or "full"))
	end
	ns.Print("hold Shift or right-click to use both anyway.")
end

-- Events ----------------------------------------------------------------------------

local function OnBagsChanged()
	bagsChanged, loadRetries = true, 0
end

local HANDLERS = {
	PLAYER_LOGIN = function()
		LoadTapNames()
		C_Timer.NewTicker(REFRESH_SECONDS, function()
			ns.Safe("feed refresh", Refresh)
		end)
	end,
	BAG_UPDATE_DELAYED = OnBagsChanged,
	PLAYER_LEVEL_UP = OnBagsChanged,
	PLAYER_REGEN_ENABLED = RestartQuiet,
	UNIT_HEALTH = function()
		NoteChange("health")
	end,
	UNIT_POWER_FREQUENT = function(powerToken)
		if ns.IsSecret(powerToken) or powerToken == "MANA" then
			NoteChange("mana")
		end
	end,
}

local eventFrame = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "PLAYER_REGEN_ENABLED" }) do
	eventFrame:RegisterEvent(event)
end
for _, event in ipairs({ "UNIT_HEALTH", "UNIT_POWER_FREQUENT", "UNIT_SPELLCAST_SUCCEEDED" }) do
	eventFrame:RegisterUnitEvent(event, "player")
end
eventFrame:SetScript("OnEvent", function(_, event, _, second, third)
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		ns.Safe("feed cast", NoteCast, third)
		ns.Safe("feed refresh", Refresh) -- a tap should drop the water at once
	else
		ns.Safe("feed " .. event, HANDLERS[event], second)
	end
end)
