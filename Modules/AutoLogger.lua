local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.autoLogger = {
	enable = false,
	raidEnable = true,
	mplusEnable = true,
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

----------------------------------------------------------------
-- Logging state
----------------------------------------------------------------
local weStartedLogging = false

local function StartLogging()
	if not (GetDB() and GetDB().enable) then return end
	if not LoggingCombat() then
		LoggingCombat(true)
		weStartedLogging = true
		print("|cff52dccd[EVT]|r |cff99ffaa Autologging start|r")
	end
end

local function StopLogging()
	if weStartedLogging then
		LoggingCombat(false)
		weStartedLogging = false
		print("|cff52dccd[EVT]|r |cffff7777 Autologging end|r")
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
	BigWigsLoader.RegisterMessage(vtBWReceiver, "BigWigs_StartCountdown", function(event, sender, _, countdownType)
		if countdownType == "mythicplus" and IsMplusEnabled() then StartLogging() end
	end)

	-- Raid pull timer (BigWigs' C_PartyInfo.DoCountdown override)
	BigWigsLoader.RegisterMessage(vtBWReceiver, "Blizz_StartCountdown", function()
		if not IsRaidEnabled() then return end
		local _, instType = IsInInstance()
		if instType == "raid" then StartLogging() end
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
				if IsRaidEnabled() and not weStartedLogging then
					local _, instType = IsInInstance()
					if instType == "raid" then StartLogging() end
				end
			elseif event == "ENCOUNTER_END" then
				local _, instType = IsInInstance()
				if IsRaidEnabled() and instType == "raid" then StopLogging() end
			elseif event == "CHALLENGE_MODE_START" then
				if IsMplusEnabled() and not weStartedLogging then StartLogging() end
			elseif event == "CHALLENGE_MODE_COMPLETED" or event == "CHALLENGE_MODE_RESET" then
				if IsMplusEnabled() then StopLogging() end
			end
		end)
	end,

	options = function(args)
		args.autoLogger = {
			order = 15,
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
			},
		}
	end,
})

----------------------------------------------------------------
-- Debug slash command
----------------------------------------------------------------
SLASH_VTLOGGER1 = "/vtlogger"
SlashCmdList["VTLOGGER"] = function()
	print("=== VT AutoLogger Debug ===")
	local db = GetDB()
	print("  db exists:", db ~= nil)
	print("  enable:", db and db.enable)
	print("  raidEnable:", db and db.raidEnable)
	print("  mplusEnable:", db and db.mplusEnable)
	print("  bwRegistered:", bwRegistered)
	print("  BigWigsLoader:", BigWigsLoader ~= nil)
	print("  weStartedLogging:", weStartedLogging)
	print("  LoggingCombat():", LoggingCombat())
	local inInst, instType = IsInInstance()
	print("  instance:", inInst, instType)
	print("  -- force StartLogging() --")
	StartLogging()
end
