local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Sound playback — PlaySoundKitID is the 12.x API; fall back to PlaySound.
local function PlaySoundID(kitID)
	if not kitID or kitID == 0 then return end
	if PlaySoundKitID then
		PlaySoundKitID(kitID, "Master", false)
	elseif PlaySound then
		PlaySound(kitID, "Master", false)
	end
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.soundAlerts = {
	readyCheck = { enable = false, soundPreset = "8960",  customSoundID = 0 },
	queuePop   = { enable = false, soundPreset = "32574", customSoundID = 0 },
}

----------------------------------------------------------------
-- Preset sounds
----------------------------------------------------------------
local SOUND_PRESETS = {
	["8960"]   = "Ready Check Bell",
	["8459"]   = "Raid Warning",
	["12867"]  = "Gong",
	["568"]    = "UI Ping",
	["11466"]  = "Quest Complete",
	["32574"]  = "LFG Proposal",
	["0"]      = "None (Silent)",
	["custom"] = "Custom ID...",
}

local function GetSoundIDForAlert(alertKey)
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	if not db then return 0 end
	local sub = db[alertKey]
	if not sub then return 0 end
	if sub.soundPreset == "custom" then
		return sub.customSoundID or 0
	end
	return tonumber(sub.soundPreset) or 0
end

local function PlayAlert(alertKey)
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	if not db then return end
	local sub = db[alertKey]
	if not sub or not sub.enable then return end
	PlaySoundID(GetSoundIDForAlert(alertKey))
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("READY_CHECK")
		ef:RegisterEvent("LFG_PROPOSAL_SHOW")
		pcall(ef.RegisterEvent, ef, "PVPQUEUE_ANYWHERE_SHOW")

		ef:SetScript("OnEvent", function(_, event)
			if event == "READY_CHECK" then
				PlayAlert("readyCheck")
			elseif event == "LFG_PROPOSAL_SHOW" or event == "PVPQUEUE_ANYWHERE_SHOW" then
				PlayAlert("queuePop")
			end
		end)
	end,

	options = function(args)
		-- Builds an inner group for one alert type
		local function MakeAlertGroup(key, order, groupName, eventDesc)
			return {
				order = order, type = "group", name = groupName,
				args = {
					enable = {
						order = 1, type = "toggle", name = "Enable",
						desc = "Play a custom sound on " .. eventDesc .. ".",
						get = function()
							local db = E.db.ValuTools.soundAlerts[key]
							return db and db.enable
						end,
						set = function(_, v)
							E.db.ValuTools.soundAlerts[key].enable = v
						end,
					},
					soundPreset = {
						order = 2, type = "select", name = "Sound",
						desc = "Preset sound to play. Select 'Custom ID...' to enter a specific sound kit ID.",
						values = SOUND_PRESETS,
						disabled = function() return not E.db.ValuTools.soundAlerts[key].enable end,
						get = function()
							return E.db.ValuTools.soundAlerts[key].soundPreset or "8960"
						end,
						set = function(_, v)
							E.db.ValuTools.soundAlerts[key].soundPreset = v
						end,
					},
					customSoundID = {
						order = 3, type = "range", name = "Custom Sound ID",
						desc = "Sound kit ID to play when 'Custom ID...' is selected above.\n"
						    .. "Visit wowhead.com/sounds to find kit IDs.",
						min = 0, max = 2000000, step = 1,
						disabled = function()
							local sub = E.db.ValuTools.soundAlerts[key]
							return not sub.enable or sub.soundPreset ~= "custom"
						end,
						get = function() return E.db.ValuTools.soundAlerts[key].customSoundID or 0 end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].customSoundID = v end,
					},
					test = {
						order = 4, type = "execute", name = "Test Sound",
						desc = "Play the selected sound right now to preview it.",
						disabled = function() return not E.db.ValuTools.soundAlerts[key].enable end,
						func = function() PlaySoundID(GetSoundIDForAlert(key)) end,
					},
				},
			}
		end

		args.soundAlerts = {
			order = 11, type = "group", name = "Sound Alerts",
			args = {
				header = { order = 0, type = "header", name = "Sound Alerts" },
				desc = {
					order = 1, type = "description",
					name = "Play custom sounds on ready checks and group queue pops.\n"
					    .. "Choose from preset sound kit IDs or enter any custom ID.\n",
				},
				readyCheck = MakeAlertGroup("readyCheck", 2, "Ready Check",
					"ready checks"),
				queuePop   = MakeAlertGroup("queuePop",   3, "Queue Pop",
					"dungeon, raid, and PvP queue pops"),
			},
		}
	end,
})
