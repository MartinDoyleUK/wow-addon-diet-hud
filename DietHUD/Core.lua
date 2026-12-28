-- DietHUD core: chat output, secret-value helpers, once-only error logging,
-- saved variables and the /diethud slash command.
--
-- Secret values (Midnight engine): in combat, unit APIs may return opaque
-- values. Addon code must not do maths on them, compare them (not even with
-- nil), concatenate them or print them. Check with ns.IsSecret first, and only
-- ever pass them straight through to widget APIs such as StatusBar:SetValue.

local ADDON_NAME, ns = ...

local CHAT_PREFIX = "|cff66ccffDietHUD|r: "

function ns.Print(message)
	DEFAULT_CHAT_FRAME:AddMessage(CHAT_PREFIX .. message)
end

-- Secret detection ---------------------------------------------------------

ns.hasSecretCheck = type(issecretvalue) == "function"

-- True when the value is a secret. Safe to call on anything, including nil.
function ns.IsSecret(value)
	if ns.hasSecretCheck then
		return issecretvalue(value) == true
	end
	return false
end

-- Errors: log each distinct error to chat once, count repeats -------------

local MAX_STORED_ERRORS = 50
local MAX_STORED_DIAG_RUNS = 6 -- kept across reloads; older runs are dropped

local errorCounts = {} -- key -> number of times seen this session
local errorOrder = {} -- keys in first-seen order

local function DescribeError(err)
	if ns.IsSecret(err) then
		return "<error message is a secret value>"
	end
	if type(err) == "string" then
		return err
	end
	return "<" .. type(err) .. " error object>"
end

function ns.ReportError(context, err, stack)
	local key = context .. ": " .. DescribeError(err)
	local seen = errorCounts[key]
	if seen then
		errorCounts[key] = seen + 1
		return
	end
	errorCounts[key] = 1
	errorOrder[#errorOrder + 1] = key
	ns.Print("|cffff5555error|r in " .. key .. " |cff999999(shown once; /diethud errors for counts)|r")

	-- Keep the first stack of each error on disk, to read after logging out.
	if DietHUDDB and #DietHUDDB.errors < MAX_STORED_ERRORS then
		DietHUDDB.errors[#DietHUDDB.errors + 1] = {
			key = key,
			stack = stack,
			time = date("%Y-%m-%d %H:%M:%S"),
		}
	end
end

-- ns.Safe(context, fn, a, b) runs fn(a, b) and reports any error through
-- ns.ReportError instead of raising it. The call target is held in upvalues
-- (saved and restored, so nested calls are fine) to avoid allocating a closure
-- on every event, and to avoid relying on xpcall forwarding arguments.
local safeContext, safeFunction, safeArgA, safeArgB

local function RunSafeTarget()
	return safeFunction(safeArgA, safeArgB)
end

local function SafeErrorHandler(err)
	local stack = debugstack and debugstack(2) or nil
	ns.ReportError(safeContext, err, stack)
end

function ns.Safe(context, fn, a, b)
	local previousContext, previousFunction, previousA, previousB = safeContext, safeFunction, safeArgA, safeArgB
	safeContext, safeFunction, safeArgA, safeArgB = context, fn, a, b
	local ok = xpcall(RunSafeTarget, SafeErrorHandler)
	safeContext, safeFunction, safeArgA, safeArgB = previousContext, previousFunction, previousA, previousB
	return ok
end

local function PrintErrorCounts()
	if #errorOrder == 0 then
		ns.Print("no errors this session.")
		return
	end
	ns.Print(#errorOrder .. " distinct error(s) this session:")
	for _, key in ipairs(errorOrder) do
		ns.Print("  " .. errorCounts[key] .. "x  " .. key)
	end
end

-- Saved variables ------------------------------------------------------------

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, loadedName)
	if loadedName ~= ADDON_NAME then
		return
	end
	self:UnregisterEvent("ADDON_LOADED")
	DietHUDDB = DietHUDDB or {}
	-- Saved results must outlive more than one reload: the file is rewritten
	-- on every reload and logout, so wiping these on load loses a diag run
	-- the moment the interface loads twice before the file is read.
	-- Diag runs are kept, newest last, up to MAX_STORED_DIAG_RUNS. Errors
	-- start clean each session, with the last session that had any kept
	-- beside them.
	local diagRuns = type(DietHUDDB.diag) == "table" and DietHUDDB.diag or {}
	while #diagRuns > MAX_STORED_DIAG_RUNS do
		table.remove(diagRuns, 1)
	end
	DietHUDDB.diag = diagRuns
	if type(DietHUDDB.errors) == "table" and #DietHUDDB.errors > 0 then
		DietHUDDB.previousErrors = DietHUDDB.errors
	end
	DietHUDDB.errors = {}
end)

-- Slash command ---------------------------------------------------------------

local function PrintHelp()
	ns.Print("commands:")
	ns.Print("  /diethud diag    report which APIs return secret values (reruns automatically when you next enter combat)")
	ns.Print("  /diethud feed    make the DietFeed food and drink macro, and say what it would use")
	ns.Print("  /diethud errors  list this session's errors with repeat counts")
end

SLASH_DIETHUD1 = "/diethud"
SlashCmdList.DIETHUD = function(input)
	local command = strlower(strtrim(input or ""))
	if command == "diag" then
		ns.Safe("diag", ns.RunDiagnostics)
	elseif command == "feed" then
		ns.Safe("feed", ns.RunFeedCommand)
	elseif command == "errors" then
		PrintErrorCounts()
	else
		PrintHelp()
	end
end
