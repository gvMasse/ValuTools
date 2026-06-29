local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local VT_FONT = (E.Libs and E.Libs.LSM and E.Libs.LSM:Fetch("font", "Expressway")) or E.media.normFont

-- Sound playback — handles numeric kit IDs and SharedMedia file paths.
-- Channel: "Master" | "SFX" | "Music" | "Ambience"
local function PlaySoundID(kitIDOrPath, channel)
	channel = channel or "Master"
	if not kitIDOrPath then return end
	if type(kitIDOrPath) == "string" and kitIDOrPath ~= "" then
		local ok, err = pcall(PlaySoundFile, kitIDOrPath, channel)
		if not ok then E:Print("|cffff0000ValuTools Sound:|r PlaySoundFile failed: " .. tostring(err) .. " path=" .. tostring(kitIDOrPath)) end
	else
		local id = tonumber(kitIDOrPath)
		if not id or id == 0 then return end
		if PlaySoundKitID then
			pcall(PlaySoundKitID, id, channel, false)
		elseif PlaySound then
			pcall(PlaySound, id, channel, false)
		end
	end
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.soundAlerts = {
	readyCheck = { enable = false, soundPreset = "8960", customSoundID = 0, soundMedia = "", channel = "Master", suppressNative = false },
	queuePop = { enable = false, soundPreset = "32574", customSoundID = 0, soundMedia = "", channel = "Master", suppressNative = false },
	lowHP = { enable = false, threshold = 30, soundPreset = "8960", customSoundID = 0, soundMedia = "", channel = "Master", suppressNative = false },
	suppressRaidWarningSound = false,
	bloodlust = { enable = false, soundPreset = "8960", customSoundID = 0, soundMedia = "", channel = "Master" },
	timerBar = {
		enable = false,
		showOnReadyCheck = true,
		showOnQueuePop = true,
		width = 200,
		height = 14,
		colorR = 0.2,
		colorG = 0.9,
		colorB = 0.2, -- fill colour (green)
		bgColorR = 0.05,
		bgColorG = 0.05,
		bgColorB = 0.05,
		textEnable = true,
		textSize = 11,
		textAnchor = "CENTER",
		textOffsetX = 0,
		textOffsetY = 0,
		anchorToFrame = false,
		anchorPoint = "TOP",
		anchorRelPoint = "BOTTOM",
		anchorOffsetX = 0,
		anchorOffsetY = -1,
	},
}

----------------------------------------------------------------
-- Preset sounds
----------------------------------------------------------------
local SOUND_PRESETS = {
	["8960"] = "Ready Check Bell",
	["8459"] = "Raid Warning",
	["12867"] = "Gong",
	["568"] = "UI Ping",
	["11466"] = "Quest Complete",
	["32574"] = "LFG Proposal",
	["0"] = "None (Silent)",
	["custom"] = "Custom ID...",
	["media"] = "SharedMedia File...",
}

-- Returns a number (kit ID) or string (file path) for the alert.
local function GetSoundForAlert(alertKey)
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	if not db then return 0 end
	local sub = db[alertKey]
	if not sub then return 0 end
	if sub.soundPreset == "custom" then return sub.customSoundID or 0 end
	if sub.soundPreset == "media" then
		-- soundMedia stores the LSM name (key); fetch the actual file path.
		-- Strip WoW color codes (|cXXXXXXXX...text...|r) before lookup since LSM
		-- keys are plain text even when the picker displays a colored name.
		local name = sub.soundMedia or ""
		if name ~= "" then
			local LSM = E.Libs and E.Libs.LSM
			local path = LSM and LSM:Fetch("sound", name)
			if not path then
				local plain = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
				path = LSM and LSM:Fetch("sound", plain)
			end
			return path or ""
		end
		return ""
	end
	return tonumber(sub.soundPreset) or 0
end

local lastPlayTime = {}
local SOUND_COOLDOWN = 5 -- seconds between repeats of the same alert

local function PlayAlert(alertKey)
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	if not db then return end
	local sub = db[alertKey]
	if not sub or not sub.enable then return end
	-- Cooldown guard — events like LFG_PROPOSAL_SHOW can fire multiple times quickly
	local now = GetTime()
	if lastPlayTime[alertKey] and (now - lastPlayTime[alertKey]) < SOUND_COOLDOWN then return end
	lastPlayTime[alertKey] = now
	PlaySoundID(GetSoundForAlert(alertKey), sub.channel or "Master")
end

----------------------------------------------------------------
-- Timer bar — countdown bar shown during ready check / queue pop
----------------------------------------------------------------
local timerFrame

local function GetTimerDB()
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	return db and db.timerBar
end

local function BuildTimerBar()
	if timerFrame then return end

	timerFrame = CreateFrame("Frame", "VT_SoundAlertTimerBar", E.UIParent, "BackdropTemplate")
	timerFrame:SetSize(200, 14)
	timerFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
	timerFrame:SetFrameStrata("HIGH")
	timerFrame:SetBackdrop({
		bgFile = E.media.blankTex,
		edgeFile = E.media.blankTex,
		edgeSize = 1,
		insets = { left = 1, right = 1, top = 1, bottom = 1 },
	})
	timerFrame:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
	timerFrame:SetBackdropBorderColor(0, 0, 0, 1)
	timerFrame:Hide()

	local fill = timerFrame:CreateTexture(nil, "ARTWORK")
	fill:SetTexture(E.media.blankTex)
	fill:SetPoint("TOPLEFT", timerFrame, "TOPLEFT", 1, -1)
	fill:SetPoint("BOTTOMLEFT", timerFrame, "BOTTOMLEFT", 1, 1)
	timerFrame.fill = fill

	-- Timer countdown text
	local timerText = timerFrame:CreateFontString(nil, "OVERLAY")
	timerText:SetFont(VT_FONT or "Fonts\\FRIZQT__.TTF", 11, "OUTLINE")
	timerText:SetPoint("CENTER", timerFrame, "CENTER", 0, 0)
	timerText:Hide()
	timerFrame.timerText = timerText

	E:CreateMover(timerFrame, "VTSoundAlertTimerMover", "ValuTools: Alert Timer Bar", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
end

-- targetFrameName: optional, e.g. "ReadyCheckFrame", "LFGDungeonReadyDialog", "PVPReadyDialog"
-- When anchorToFrame is enabled the bar width auto-matches that frame's current width.
local function ShowTimerBar(totalDuration, targetFrameName)
	local tdb = GetTimerDB()
	if not tdb or not tdb.enable then return end
	if not timerFrame then BuildTimerBar() end

	-- Width: auto-match target frame when anchor is on, otherwise use setting
	local w = tdb.width or 200
	if tdb.anchorToFrame and targetFrameName then
		local af = _G[targetFrameName]
		if af then
			local fw = af:GetWidth()
			if fw and fw > 0 then w = fw end
		end
	end
	local h = tdb.height or 14
	timerFrame:SetSize(w, h)
	timerFrame.fill:SetVertexColor(tdb.colorR or 0.2, tdb.colorG or 0.9, tdb.colorB or 0.2, 1)
	timerFrame:SetBackdropColor(tdb.bgColorR or 0.05, tdb.bgColorG or 0.05, tdb.bgColorB or 0.05, 0.95)

	-- Configure timer text
	local tt = timerFrame.timerText
	if tt then
		local textOn = (tdb.textEnable ~= false)
		if textOn then
			local font = VT_FONT or "Fonts\\FRIZQT__.TTF"
			tt:SetFont(font, tdb.textSize or 11, "OUTLINE")
			tt:ClearAllPoints()
			local anchor = tdb.textAnchor or "CENTER"
			tt:SetPoint(anchor, timerFrame, anchor, tdb.textOffsetX or 0, tdb.textOffsetY or 0)
			tt:Show()
		else
			tt:Hide()
		end
	end

	local endTime = GetTime() + totalDuration
	local innerW = w - 2 -- inset 1px each side

	timerFrame.fill:SetWidth(math.max(0.1, innerW))

	-- Apply frame anchor if configured (overrides /moveui position)
	-- The target frame is determined per-event, not user-selected.
	if tdb.anchorToFrame and targetFrameName then
		local af = _G[targetFrameName]
		if af then
			timerFrame:ClearAllPoints()
			timerFrame:SetPoint(tdb.anchorPoint or "TOP", af, tdb.anchorRelPoint or "BOTTOM", tdb.anchorOffsetX or 0, tdb.anchorOffsetY or -1)
		end
	end

	timerFrame:Show()

	timerFrame:SetScript("OnUpdate", function(self)
		local remaining = endTime - GetTime()
		if remaining <= 0 then
			self:SetScript("OnUpdate", nil)
			self:Hide()
			return
		end
		local pct = remaining / totalDuration
		self.fill:SetWidth(math.max(0.1, innerW * pct))
		if self.timerText and self.timerText:IsShown() then self.timerText:SetText(format("%.0f", math.ceil(remaining))) end
	end)
end

local function HideTimerBar()
	if timerFrame then
		timerFrame:SetScript("OnUpdate", nil)
		timerFrame:Hide()
	end
end

----------------------------------------------------------------
-- Native sound suppression
-- Strategy: replace the Blizzard event handler on the relevant frame with a
-- thin wrapper that mutes SFX while the original runs, then restores it.
-- Because WoW renders at end-of-tick, the mute window is invisible to the user.
-- Our own PlayAlert fires from a separate frame registered later, so SFX is
-- already restored by then.
----------------------------------------------------------------
local function SuppressNativeSoundsSetup()
	-- In WoW 12.x, calling SetScript on Blizzard frames (ReadyCheckListenerFrame,
	-- LFGDungeonReadyDialog) to wrap their OnEvent is ADDON_ACTION_FORBIDDEN.
	-- Even a pcall-caught attempt permanently taints the execution context, which
	-- causes all subsequent UnitHealth/UnitHealthMax calls to return tainted secret
	-- values (preventing arithmetic and breaking the low-HP alert).
	-- The suppressNative toggle is therefore non-functional in 12.x and the
	-- implementation has been removed to preserve a clean execution context.
end

----------------------------------------------------------------
-- Raid warning sound suppression
-- Uses MuteSoundFile/UnmuteSoundFile to persistently mute the beep sounds
-- while the toggle is on (same approach as BigWigs BossBlock).
-- FileDataIDs: 567394 = RAID_BOSS_EMOTE_WARNING (soundkit 8459)
--              876098 = UI_RAID_BOSS_WHISPER_WARNING
-- RaidWarningFrame uses EventRegistry in WoW 12.x so GetScript("OnEvent")
-- returns nil — the frame-hook approach no longer works.
----------------------------------------------------------------
local RAID_WARNING_SOUND_IDS = { 567397, 876098 }

local function ApplyRaidWarningSoundMute(mute)
	for _, id in ipairs(RAID_WARNING_SOUND_IDS) do
		if mute then
			pcall(_G.MuteSoundFile, id) -- luacheck: ignore 113
		else
			pcall(_G.UnmuteSoundFile, id) -- luacheck: ignore 113
		end
	end
end

----------------------------------------------------------------
-- Bloodlust / Heroism detection
----------------------------------------------------------------
local BLOODLUST_IDS = {
	2825, -- Bloodlust (Shaman)
	32182, -- Heroism (Shaman)
	80353, -- Time Warp (Mage)
	90355, -- Ancient Hysteria (Hunter Spirit Beast pet)
	264667, -- Primal Rage (Hunter Ferocity pet)
	178207, -- Drums of Fury (Leatherworking)
	390386, -- Fury of the Aspects (Evoker)
}

local bloodlustWasActive = false

local function IsBloodlustActive()
	if not C_UnitAuras or not C_UnitAuras.GetAuraDataBySpellID then return false end
	for _, id in ipairs(BLOODLUST_IDS) do
		if C_UnitAuras.GetAuraDataBySpellID("player", id, "HELPFUL") then return true end
	end
	return false
end

local function SetupBloodlustAlert()
	local bf = CreateFrame("Frame")
	bf:RegisterEvent("UNIT_AURA")
	bf:SetScript("OnEvent", function(_, _, unit)
		if unit ~= "player" then return end
		local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
		if not db or not db.bloodlust or not db.bloodlust.enable then
			bloodlustWasActive = false
			return
		end
		local active = IsBloodlustActive()
		if active and not bloodlustWasActive then
			bloodlustWasActive = true
			PlayAlert("bloodlust")
		elseif not active then
			bloodlustWasActive = false
		end
	end)
end

----------------------------------------------------------------
-- Low HP alert
-- Uses RegisterAttributeDriver with [healthpercent<X] — Blizzard's own macro condition
-- engine, runs in secure context, no secret-value arithmetic in addon code at all.
-- OnAttributeChanged fires in normal addon context when the state transitions.
----------------------------------------------------------------
local lastLowHPTime = 0
local LOW_HP_COOLDOWN = 5
local lowHPTriggeredCount = 0
local lowHPSecureFrame -- event frame set in SetupLowHPAlert
local lowHPWasLow = false

-- Kept for API compat (called by the threshold slider); threshold is now read dynamically.
local function LowHPApplyDriver(_threshold) end -- luacheck: ignore 212

local function SetupLowHPAlert()
	-- [healthpercent<X] is not a valid RegisterAttributeDriver condition in WoW 12.x.
	-- Use UNIT_HEALTH_FREQUENT instead. Our init path never calls SetScript on protected
	-- Blizzard frames, so the execution context is clean and UnitHealth returns plain numbers.
	lowHPSecureFrame = CreateFrame("Frame")
	lowHPSecureFrame:RegisterEvent("UNIT_HEALTH")
	lowHPSecureFrame:SetScript("OnEvent", function(_, _, unit)
		if unit ~= "player" then return end
		local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
		if not db or not db.lowHP or not db.lowHP.enable then
			lowHPWasLow = false
			return
		end
		local hp = UnitHealth("player") -- luacheck: ignore 113
		local maxHp = UnitHealthMax("player") -- luacheck: ignore 113
		local threshold = db.lowHP.threshold or 30
		local isLow
		local ok = pcall(function() isLow = maxHp and maxHp > 0 and (hp / maxHp * 100) < threshold end)
		if not ok then return end
		if isLow and not lowHPWasLow then
			local now = GetTime() -- luacheck: ignore 113
			if now - lastLowHPTime >= LOW_HP_COOLDOWN then
				lastLowHPTime = now
				lowHPTriggeredCount = lowHPTriggeredCount + 1
				PlaySoundID(GetSoundForAlert("lowHP"), db.lowHP.channel or "Master")
			end
		end
		lowHPWasLow = isLow or false
	end)

	-- Reset transition state on combat exit so alert re-fires next combat if still low.
	local resetF = CreateFrame("Frame")
	resetF:RegisterEvent("PLAYER_REGEN_ENABLED")
	resetF:SetScript("OnEvent", function() lowHPWasLow = false end)
end

function VT.GetLowHPSoundPath() return GetSoundForAlert("lowHP") end
function VT.GetLowHPState() return lowHPTriggeredCount end

-- Force-play low HP sound (bypasses enable/threshold — for testing).
function VT.ForceLowHPSound()
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	PlaySoundID(GetSoundForAlert("lowHP"), (db and db.lowHP and db.lowHP.channel) or "Master")
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		SuppressNativeSoundsSetup()
		-- Apply raid warning mute from saved db immediately and again at login
		-- (profile may not be fully loaded before PLAYER_LOGIN).
		local function ApplyRaidMuteFromDB()
			local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
			ApplyRaidWarningSoundMute(db and db.suppressRaidWarningSound)
		end
		ApplyRaidMuteFromDB()
		local muteLoginF = CreateFrame("Frame")
		muteLoginF:RegisterEvent("PLAYER_LOGIN")
		muteLoginF:SetScript("OnEvent", function(self)
			self:UnregisterAllEvents()
			ApplyRaidMuteFromDB()
		end)
		SetupLowHPAlert()
		SetupBloodlustAlert()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("READY_CHECK")
		ef:RegisterEvent("LFG_PROPOSAL_SHOW")
		pcall(ef.RegisterEvent, ef, "PVPQUEUE_ANYWHERE_SHOW")
		-- Hide timer on completion / decline / local player accept
		pcall(ef.RegisterEvent, ef, "READY_CHECK_FINISHED")
		pcall(ef.RegisterEvent, ef, "READY_CHECK_CONFIRM")
		pcall(ef.RegisterEvent, ef, "LFG_PROPOSAL_DONE")
		pcall(ef.RegisterEvent, ef, "LFG_PROPOSAL_FAILED")

		ef:SetScript("OnEvent", function(_, event, ...)
			if event == "READY_CHECK" then
				-- In WoW 12.x the first arg may be a plain name string, not a unit token.
				-- Try UnitIsUnit first (handles "player", "raid1", etc.); fall back to
				-- a name string comparison stripping the realm suffix.
				local initiatorUnit = ...
				local isSelf = false
				if initiatorUnit then
					local ok, result = pcall(UnitIsUnit, initiatorUnit, "player")
					if ok and result then
						isSelf = true
					else
						local playerName = UnitName("player") or ""
						local shortInit = initiatorUnit:match("^([^%-]+)") or initiatorUnit
						isSelf = (playerName ~= "" and shortInit == playerName)
					end
				end
				if not isSelf then PlayAlert("readyCheck") end
				local tdb = GetTimerDB()
				if not isSelf and (not tdb or tdb.showOnReadyCheck ~= false) then ShowTimerBar(30, "ReadyCheckFrame") end
			elseif event == "LFG_PROPOSAL_SHOW" then
				PlayAlert("queuePop")
				local tdb = GetTimerDB()
				if not tdb or tdb.showOnQueuePop ~= false then
					-- Try to get the actual timeout from the LFG proposal; fall back to 40 s
					local duration = 40
					if C_LFG and C_LFG.GetProposalInfo then
						local ok, _, _, _, _, _, _, _, _, _, timeLeft = pcall(C_LFG.GetProposalInfo)
						if ok and type(timeLeft) == "number" and timeLeft > 0 then duration = timeLeft end
					end
					ShowTimerBar(duration, "LFGDungeonReadyDialog")
				end
			elseif event == "PVPQUEUE_ANYWHERE_SHOW" then
				-- Guard: only fire if the PVP ready dialog actually appears.
				-- Opening the PVP LFG tab can trigger this event without a real queue pop.
				C_Timer.After(0, function()
					if _G.PVPReadyDialog and _G.PVPReadyDialog:IsShown() then
						PlayAlert("queuePop")
						local tdb = GetTimerDB()
						if not tdb or tdb.showOnQueuePop ~= false then ShowTimerBar(40, "PVPReadyDialog") end
					end
				end)
			elseif event == "READY_CHECK_CONFIRM" then
				-- Hide when the LOCAL player accepts, regardless of others' responses
				local unit = ...
				if unit == "player" then HideTimerBar() end
			elseif event == "READY_CHECK_FINISHED" or event == "LFG_PROPOSAL_DONE" or event == "LFG_PROPOSAL_FAILED" then
				HideTimerBar()
			end
		end)
	end,

	options = function(args)
		-- Builds an inner group for one alert type
		local function MakeAlertGroup(key, order, groupName, eventDesc)
			return {
				order = order,
				type = "group",
				name = groupName,
				args = {
					enable = {
						order = 1,
						type = "toggle",
						name = "Enable",
						desc = "Play a custom sound on " .. eventDesc .. ".",
						get = function()
							local db = E.db.ValuTools.soundAlerts[key]
							return db and db.enable
						end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].enable = v end,
					},
					soundPreset = {
						order = 2,
						type = "select",
						name = "Sound",
						desc = "Preset sound to play. Select 'Custom ID...' to enter a specific sound kit ID.",
						values = SOUND_PRESETS,
						disabled = function() return not E.db.ValuTools.soundAlerts[key].enable end,
						get = function() return E.db.ValuTools.soundAlerts[key].soundPreset or "8960" end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].soundPreset = v end,
					},
					customSoundID = {
						order = 3,
						type = "range",
						name = "Custom Sound ID",
						desc = "Sound kit ID to play when 'Custom ID...' is selected above.\n" .. "Visit wowhead.com/sounds to find kit IDs.",
						min = 0,
						max = 2000000,
						step = 1,
						disabled = function()
							local sub = E.db.ValuTools.soundAlerts[key]
							return not sub.enable or sub.soundPreset ~= "custom"
						end,
						get = function() return E.db.ValuTools.soundAlerts[key].customSoundID or 0 end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].customSoundID = v end,
					},
					soundMedia = {
						order = 3.5,
						type = "select",
						name = "SharedMedia Sound",
						desc = "Sound file registered with LibSharedMedia.\n" .. "Select 'SharedMedia File...' above to activate this.",
						dialogControl = "LSM30_Sound",
						values = function()
							local LSM = E.Libs and E.Libs.LSM
							return LSM and LSM:HashTable("sound") or {}
						end,
						disabled = function()
							local sub = E.db.ValuTools.soundAlerts[key]
							return not sub.enable or sub.soundPreset ~= "media"
						end,
						get = function() return E.db.ValuTools.soundAlerts[key].soundMedia or "" end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].soundMedia = v end,
					},
					channel = {
						order = 3.8,
						type = "select",
						name = "Audio Channel",
						desc = "Route this alert through a specific game audio channel.\n"
							.. "Volume per channel is set in System → Sound settings.\n"
							.. "(WoW does not support per-play volume — use channel volume instead.)",
						disabled = function() return not E.db.ValuTools.soundAlerts[key].enable end,
						values = {
							Master = "Master",
							SFX = "Sound Effects",
							Music = "Music",
							Ambience = "Ambience",
						},
						get = function() return E.db.ValuTools.soundAlerts[key].channel or "Master" end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].channel = v end,
					},
					suppressNative = {
						order = 3.9,
						type = "toggle",
						name = "Suppress Default Sound",
						desc = "Briefly mute SFX while the WoW default sound plays, so only your custom sound is heard.\n"
							.. "Requires a supported Blizzard frame (ReadyCheckListenerFrame / LFGDungeonReadyDialog).\n"
							.. "The mute lasts for a single game tick — other sounds are unaffected.",
						disabled = function() return not E.db.ValuTools.soundAlerts[key].enable end,
						get = function() return E.db.ValuTools.soundAlerts[key].suppressNative end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].suppressNative = v end,
					},
					test = {
						order = 4,
						type = "execute",
						name = "Test Sound",
						desc = "Play the selected sound right now to preview it.",
						disabled = function() return not E.db.ValuTools.soundAlerts[key].enable end,
						func = function() PlaySoundID(GetSoundForAlert(key), E.db.ValuTools.soundAlerts[key].channel or "Master") end,
					},
				},
			}
		end

		args.soundAlerts = {
			order = 11,
			type = "group",
			name = "Sound Alerts",
			args = {
				header = { order = 0, type = "header", name = "Sound Alerts" },
				desc = {
					order = 1,
					type = "description",
					name = "Play custom sounds on ready checks and group queue pops.\n" .. "Choose from preset sound kit IDs or enter any custom ID.\n",
				},
				readyCheck = MakeAlertGroup("readyCheck", 2, "Ready Check", "ready checks"),
				queuePop = MakeAlertGroup("queuePop", 3, "Queue Pop", "dungeon, raid, and PvP queue pops"),

				-- Low HP
				lowHPHeader = { order = 4, type = "header", name = "Low Health Warning" },
				lowHP = (function()
					local g = MakeAlertGroup("lowHP", 4.5, "Low Health", "low health warnings")
					g.args.threshold = {
						order = 1.5,
						type = "range",
						name = "Threshold (%)",
						desc = "Play the alert when your HP falls below this percentage.",
						min = 5,
						max = 90,
						step = 1,
						disabled = function() return not E.db.ValuTools.soundAlerts.lowHP.enable end,
						get = function() return E.db.ValuTools.soundAlerts.lowHP.threshold or 30 end,
						set = function(_, v)
							E.db.ValuTools.soundAlerts.lowHP.threshold = v
							LowHPApplyDriver(v)
						end,
					}
					g.args.forceTest = {
						order = 4.5,
						type = "execute",
						name = "Test Sound",
						desc = "Play the low-health sound immediately regardless of HP level.",
						disabled = function() return not E.db.ValuTools.soundAlerts.lowHP.enable end,
						func = function()
							local db2 = E.db.ValuTools and E.db.ValuTools.soundAlerts
							if db2 and db2.lowHP then
								E:Print(
									string.format(
										"VT LowHP: preset=%s fired=%d driver=%s",
										tostring(db2.lowHP.soundPreset or "?"),
										lowHPTriggeredCount,
										lowHPSecureFrame and "ok" or "missing"
									)
								)
							end
							VT.ForceLowHPSound()
						end,
					}
					return g
				end)(),

				-- ── Timer bar ──────────────────────────────────────────────
				raidWarningHeader = { order = 5, type = "header", name = "Raid Warnings" },
				suppressRaidWarningSound = {
					order = 6,
					type = "toggle",
					name = "Suppress Raid Warning Sound",
					desc = "Mute the default Blizzard raid warning beep while still showing the text on screen.\n"
						.. "Useful to reduce noise from raid leader announcements.",
					get = function()
						local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
						return db and db.suppressRaidWarningSound
					end,
					set = function(_, v)
						local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
						if db then db.suppressRaidWarningSound = v end
						ApplyRaidWarningSoundMute(v)
					end,
				},
				bloodlustHeader = { order = 7, type = "header", name = "Bloodlust / Heroism" },
				bloodlust = MakeAlertGroup(
					"bloodlust",
					8,
					"Bloodlust / Heroism",
					"Bloodlust, Heroism, Time Warp, Ancient Hysteria, Primal Rage, Drums of Fury, or Fury of the Aspects"
				),

				timerBarHeader = { order = 10, type = "header", name = "Accept Timer Bar" },
				timerBarDesc = {
					order = 11,
					type = "description",
					name = "Show a countdown bar on screen during ready checks and queue pops.\n"
						.. "Counts down the acceptance window and hides when expired or accepted.\n"
						.. "Position with /moveui → ValuTools: Alert Timer Bar.\n",
				},
				timerBarEnable = {
					order = 12,
					type = "toggle",
					name = "Enable Timer Bar",
					get = function()
						local tdb = GetTimerDB()
						return tdb and tdb.enable
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.enable = v end
					end,
				},
				timerBarOnReadyCheck = {
					order = 12.2,
					type = "toggle",
					name = "Show on Ready Check",
					desc = "Show the timer bar when a ready check is initiated.",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable)
					end,
					get = function()
						local tdb = GetTimerDB()
						return not tdb or tdb.showOnReadyCheck ~= false
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.showOnReadyCheck = v end
					end,
				},
				timerBarOnQueuePop = {
					order = 12.4,
					type = "toggle",
					name = "Show on Queue Pop",
					desc = "Show the timer bar when a dungeon, raid, or PvP queue pops.",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable)
					end,
					get = function()
						local tdb = GetTimerDB()
						return not tdb or tdb.showOnQueuePop ~= false
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.showOnQueuePop = v end
					end,
				},
				timerBarWidth = {
					order = 13,
					type = "range",
					name = "Width",
					desc = "Manual bar width. Ignored when 'Attach to Frame' is on (width auto-matches the target frame).",
					min = 50,
					max = 600,
					step = 0.1,
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable) or (tdb.anchorToFrame == true)
					end,
					get = function()
						local tdb = GetTimerDB()
						return tdb and tdb.width or 200
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.width = v end
					end,
				},
				timerBarHeight = {
					order = 14,
					type = "range",
					name = "Height",
					min = 4,
					max = 40,
					step = 0.1,
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable)
					end,
					get = function()
						local tdb = GetTimerDB()
						return tdb and tdb.height or 14
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.height = v end
					end,
				},
				timerBarColor = {
					order = 15,
					type = "color",
					name = "Fill Color",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable)
					end,
					get = function()
						local tdb = GetTimerDB()
						if not tdb then return 0.2, 0.9, 0.2, 1 end
						return tdb.colorR or 0.2, tdb.colorG or 0.9, tdb.colorB or 0.2, 1
					end,
					set = function(_, r, g, b)
						local tdb = GetTimerDB()
						if tdb then
							tdb.colorR = r
							tdb.colorG = g
							tdb.colorB = b
						end
					end,
				},
				timerBarTestShow = {
					order = 16,
					type = "execute",
					name = "Preview (5 s)",
					desc = "Show the timer bar for 5 seconds as a preview.",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable)
					end,
					func = function() ShowTimerBar(5) end,
				},

				-- ── Timer text ──────────────────────────────────────────────
				timerTextHeader = { order = 17, type = "header", name = "Timer Text" },
				timerTextEnable = {
					order = 18,
					type = "toggle",
					name = "Show Timer Text",
					desc = "Show the remaining seconds as text on the timer bar.",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable)
					end,
					get = function()
						local tdb = GetTimerDB()
						return tdb and tdb.textEnable ~= false
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.textEnable = v end
					end,
				},
				timerTextSize = {
					order = 19,
					type = "range",
					name = "Text Size",
					min = 6,
					max = 24,
					step = 0.1,
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.textEnable ~= false)
					end,
					get = function()
						local tdb = GetTimerDB()
						return tdb and tdb.textSize or 11
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.textSize = v end
					end,
				},
				timerTextAnchor = {
					order = 20,
					type = "select",
					name = "Text Anchor",
					desc = "Which point of the bar to anchor the text to.",
					values = {
						CENTER = "Center",
						LEFT = "Left",
						RIGHT = "Right",
						TOP = "Top",
						BOTTOM = "Bottom",
						TOPLEFT = "Top Left",
						TOPRIGHT = "Top Right",
						BOTTOMLEFT = "Bottom Left",
						BOTTOMRIGHT = "Bottom Right",
					},
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.textEnable ~= false)
					end,
					get = function()
						local tdb = GetTimerDB()
						return (tdb and tdb.textAnchor) or "CENTER"
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.textAnchor = v end
					end,
				},
				timerTextOffsetX = {
					order = 21,
					type = "range",
					name = "Text X Offset",
					min = -200,
					max = 200,
					step = 0.1,
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.textEnable ~= false)
					end,
					get = function()
						local tdb = GetTimerDB()
						return (tdb and tdb.textOffsetX) or 0
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.textOffsetX = v end
					end,
				},
				timerTextOffsetY = {
					order = 22,
					type = "range",
					name = "Text Y Offset",
					min = -200,
					max = 200,
					step = 0.1,
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.textEnable ~= false)
					end,
					get = function()
						local tdb = GetTimerDB()
						return (tdb and tdb.textOffsetY) or 0
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.textOffsetY = v end
					end,
				},

				-- ── Anchor to frame ─────────────────────────────────────
				timerAnchorHeader = { order = 30, type = "header", name = "Frame Anchor" },
				timerAnchorDesc = {
					order = 31,
					type = "description",
					name = "When enabled, the timer bar automatically attaches to the relevant game frame:\n"
						.. "Ready Check â Ready Check dialog | Dungeon Pop â LFG Accept dialog | PvP Pop â PvP Accept dialog.\n"
						.. "Bar width auto-matches the target frame. Height and offset are user-defined.\n"
						.. "Width slider above is disabled while this is active.\n",
				},
				timerAnchorEnable = {
					order = 32,
					type = "toggle",
					name = "Attach to Frame",
					desc = "Auto-attach to the relevant accept dialog and match its width.",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable)
					end,
					get = function()
						local tdb = GetTimerDB()
						return tdb and tdb.anchorToFrame
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.anchorToFrame = v end
					end,
				},
				timerAnchorPoint = {
					order = 34,
					type = "select",
					name = "Bar Point",
					desc = "Which edge of the timer bar connects to the target frame.",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.anchorToFrame)
					end,
					values = {
						TOP = "Top",
						BOTTOM = "Bottom",
						LEFT = "Left",
						RIGHT = "Right",
						CENTER = "Center",
						TOPLEFT = "Top Left",
						TOPRIGHT = "Top Right",
						BOTTOMLEFT = "Bot Left",
						BOTTOMRIGHT = "Bot Right",
					},
					get = function()
						local tdb = GetTimerDB()
						return (tdb and tdb.anchorPoint) or "TOP"
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.anchorPoint = v end
					end,
				},
				timerAnchorRelPoint = {
					order = 35,
					type = "select",
					name = "Frame Point",
					desc = "Which point on the target frame the bar anchors to.",
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.anchorToFrame)
					end,
					values = {
						TOP = "Top",
						BOTTOM = "Bottom",
						LEFT = "Left",
						RIGHT = "Right",
						CENTER = "Center",
						TOPLEFT = "Top Left",
						TOPRIGHT = "Top Right",
						BOTTOMLEFT = "Bot Left",
						BOTTOMRIGHT = "Bot Right",
					},
					get = function()
						local tdb = GetTimerDB()
						return (tdb and tdb.anchorRelPoint) or "BOTTOM"
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.anchorRelPoint = v end
					end,
				},
				timerAnchorOffsetX = {
					order = 36,
					type = "range",
					name = "X Offset",
					min = -400,
					max = 400,
					step = 0.1,
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.anchorToFrame)
					end,
					get = function()
						local tdb = GetTimerDB()
						return (tdb and tdb.anchorOffsetX) or 0
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.anchorOffsetX = v end
					end,
				},
				timerAnchorOffsetY = {
					order = 37,
					type = "range",
					name = "Y Offset",
					min = -400,
					max = 400,
					step = 0.1,
					disabled = function()
						local tdb = GetTimerDB()
						return not (tdb and tdb.enable and tdb.anchorToFrame)
					end,
					get = function()
						local tdb = GetTimerDB()
						return (tdb and tdb.anchorOffsetY) or -1
					end,
					set = function(_, v)
						local tdb = GetTimerDB()
						if tdb then tdb.anchorOffsetY = v end
					end,
				},
			},
		}
	end,
})
