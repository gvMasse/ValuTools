local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.autoLogger = {
	enable = false,
	raidEnable = true,
	mplusEnable = true,
	debug = false,
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.autoLogger end
local function IsRaidEnabled()
	local db = GetDB()
	return db and db.enable and db.raidEnable
end
local function IsMplusEnabled()
	local db = GetDB()
	return db and db.enable and db.mplusEnable
end
local function IsDebugEnabled()
	local db = GetDB()
	return db and db.enable and db.debug
end

----------------------------------------------------------------
-- Logging state
----------------------------------------------------------------
local weStartedLogging = false

-- Verbose per-event tracing (instType/state on every fire, not just when it acts) -
-- silent by default, only for diagnosing start/stop bugs. Toggle via the options
-- panel or `/vtlogger debug`.
local function DebugTrace(msg)
	if not IsDebugEnabled() then return end
	print("|cff52dccd[VT AutoLogger]|r " .. msg)
end

local function StartLogging(reason)
	if not (GetDB() and GetDB().enable) then return end
	if not LoggingCombat() then
		LoggingCombat(true)
		weStartedLogging = true
		if IsDebugEnabled() then
			print("|cff52dccd[EVT]|r |cff99ffaa Autologging start|r (" .. tostring(reason) .. ")")
		else
			print("|cff52dccd[EVT]|r |cff99ffaa Autologging start|r")
		end
	end
end

local function StopLogging(reason)
	if weStartedLogging then
		LoggingCombat(false)
		weStartedLogging = false
		if IsDebugEnabled() then
			print("|cff52dccd[EVT]|r |cffff7777 Autologging end|r (" .. tostring(reason) .. ")")
		else
			print("|cff52dccd[EVT]|r |cffff7777 Autologging end|r")
		end
	end
end

----------------------------------------------------------------
-- BigWigs message registration
-- BigWigs uses its own message bus (not AceEvent); use BigWigsLoader.RegisterMessage
-- with dot syntax — calling with BigWigsLoader as self is blocked by BigWigs.
----------------------------------------------------------------
local vtBWReceiver = {}
local bwRegistered = false

local function RegisterBWMessages()
	if bwRegistered or not BigWigsLoader then return end
	bwRegistered = true

	-- M+ initial countdown
	-- NOTE: BigWigs reuses this SAME message for every in-fight ability countdown it
	-- broadcasts (e.g. a boss's periodic "Barrage" warning), not just the key start -
	-- only trace the countdownType we actually act on, or this spams chat every pull.
	BigWigsLoader.RegisterMessage(vtBWReceiver, "BigWigs_StartCountdown", function(event, sender, _, countdownType)
		if countdownType == "mythicplus" then
			DebugTrace("BigWigs_StartCountdown countdownType=mythicplus mplusEnabled=" .. tostring(IsMplusEnabled()))
			if IsMplusEnabled() then StartLogging("bigwigs mythicplus countdown") end
		end
	end)

	-- Raid pull timer (BigWigs' C_PartyInfo.DoCountdown override)
	BigWigsLoader.RegisterMessage(vtBWReceiver, "Blizz_StartCountdown", function()
		local _, instType = IsInInstance()
		DebugTrace("Blizz_StartCountdown instType=" .. tostring(instType) .. " raidEnabled=" .. tostring(IsRaidEnabled()))
		if not IsRaidEnabled() then return end
		if instType == "raid" then StartLogging("bigwigs raid pull timer") end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("ENCOUNTER_START")
		ef:RegisterEvent("ENCOUNTER_END")
		ef:RegisterEvent("CHALLENGE_MODE_START")
		ef:RegisterEvent("CHALLENGE_MODE_COMPLETED")
		ef:RegisterEvent("CHALLENGE_MODE_RESET")
		ef:SetScript("OnEvent", function(self, event, ...)
			if event == "PLAYER_ENTERING_WORLD" then
				C_Timer.After(2, RegisterBWMessages)
			elseif event == "ENCOUNTER_START" then
				local _, instType = IsInInstance()
				DebugTrace(
					"ENCOUNTER_START instType="
						.. tostring(instType)
						.. " weStartedLogging="
						.. tostring(weStartedLogging)
						.. " raidEnabled="
						.. tostring(IsRaidEnabled())
				)
				if IsRaidEnabled() and not weStartedLogging then
					if instType == "raid" then StartLogging("encounter_start raid fallback") end
				end
			elseif event == "ENCOUNTER_END" then
				local _, instType = IsInInstance()
				DebugTrace(
					"ENCOUNTER_END instType="
						.. tostring(instType)
						.. " weStartedLogging="
						.. tostring(weStartedLogging)
						.. " raidEnabled="
						.. tostring(IsRaidEnabled())
				)
				if IsRaidEnabled() and instType == "raid" then StopLogging("encounter_end raid, instType=" .. tostring(instType)) end
			elseif event == "CHALLENGE_MODE_START" then
				DebugTrace("CHALLENGE_MODE_START weStartedLogging=" .. tostring(weStartedLogging) .. " mplusEnabled=" .. tostring(IsMplusEnabled()))
				if IsMplusEnabled() and not weStartedLogging then StartLogging("challenge_mode_start") end
			elseif event == "CHALLENGE_MODE_COMPLETED" or event == "CHALLENGE_MODE_RESET" then
				DebugTrace(event .. " weStartedLogging=" .. tostring(weStartedLogging) .. " mplusEnabled=" .. tostring(IsMplusEnabled()))
				if IsMplusEnabled() then StopLogging(event) end
			end
		end)
	end,

	options = function(args)
		if not (args.developer and args.developer.args) then return end
		args.developer.args.autoLogger = {
			order = 2,
			type = "group",
			name = "Auto Logger",
			args = {
				header = { order = 0, type = "header", name = "Auto Combat Logger" },
				desc = {
					order = 1,
					type = "description",
					name = "Automatically start combat logging at the beginning of a raid pull timer or Mythic+ initial countdown, and stop when the encounter or run ends.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					desc = "Enable automatic combat logging.",
					get = function() return E.db.ValuTools.autoLogger.enable end,
					set = function(_, v) E.db.ValuTools.autoLogger.enable = v end,
				},
				raidHeader = { order = 10, type = "header", name = "Raid" },
				raidEnable = {
					order = 11,
					type = "toggle",
					name = "Log Raid Encounters",
					desc = "Start logging when a BigWigs pull timer countdown begins inside a raid instance "
						.. "(falls back to boss engage if no pull timer). Stops on encounter end.",
					get = function() return E.db.ValuTools.autoLogger.raidEnable end,
					set = function(_, v) E.db.ValuTools.autoLogger.raidEnable = v end,
				},
				mplusHeader = { order = 20, type = "header", name = "Mythic+" },
				mplusEnable = {
					order = 21,
					type = "toggle",
					name = "Log Mythic+ Runs",
					desc = "Start logging when the Mythic+ initial countdown begins (falls back to key start "
						.. "if BigWigs message not received). Stops when the run completes or is reset.",
					get = function() return E.db.ValuTools.autoLogger.mplusEnable end,
					set = function(_, v) E.db.ValuTools.autoLogger.mplusEnable = v end,
				},
				debugHeader = { order = 30, type = "header", name = "Debug" },
				debug = {
					order = 31,
					type = "toggle",
					name = "Debug Trace",
					desc = "Print a detailed trace (instType, state) for every start/stop-related event. "
						.. "Leave off for normal use - only turn on to diagnose a start/stop problem.",
					get = function() return E.db.ValuTools.autoLogger.debug end,
					set = function(_, v) E.db.ValuTools.autoLogger.debug = v end,
				},
			},
		}
	end,
})

----------------------------------------------------------------
-- Debug slash command
----------------------------------------------------------------
SLASH_VTLOGGER1 = "/vtlogger"
SlashCmdList["VTLOGGER"] = function(msg)
	if msg == "debug" then
		local db = GetDB()
		if not db then
			print("|cff52dccd[VT AutoLogger]|r Auto Logger isn't enabled - nothing to toggle.")
			return
		end
		db.debug = not db.debug
		print("|cff52dccd[VT AutoLogger]|r Debug Trace: " .. (db.debug and "ON" or "OFF"))
		return
	end

	print("=== VT AutoLogger Debug ===")
	local db = GetDB()
	print("  db exists:", db ~= nil)
	print("  enable:", db and db.enable)
	print("  raidEnable:", db and db.raidEnable)
	print("  mplusEnable:", db and db.mplusEnable)
	print("  debug:", db and db.debug)
	print("  bwRegistered:", bwRegistered)
	print("  BigWigsLoader:", BigWigsLoader ~= nil)
	print("  weStartedLogging:", weStartedLogging)
	print("  LoggingCombat():", LoggingCombat())
	local inInst, instType = IsInInstance()
	print("  instance:", inInst, instType)
	print("  -- force StartLogging() --")
	StartLogging("manual /vtlogger")
end
