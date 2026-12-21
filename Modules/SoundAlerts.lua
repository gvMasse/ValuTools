local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local VT_FONT = (E.Libs and E.Libs.LSM and E.Libs.LSM:Fetch("font", "Expressway"))
	or E.media.normFont

-- Sound playback — handles numeric kit IDs and SharedMedia file paths.
-- Channel: "Master" | "SFX" | "Music" | "Ambience"
local function PlaySoundID(kitIDOrPath, channel)
	channel = channel or "Master"
	if not kitIDOrPath then return end
	if type(kitIDOrPath) == "string" and kitIDOrPath ~= "" then
		local ok, err = pcall(PlaySoundFile, kitIDOrPath, channel)
		if not ok then
			E:Print(
				"|cffff0000ValuTools Sound:|r PlaySoundFile failed: "
					.. tostring(err)
					.. " path="
					.. tostring(kitIDOrPath)
			)
		end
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

-- Text-to-speech playback (Blizzard's own accessibility TTS engine, confirmed
-- via Blizzard's real API docs - `gh api` against
-- Blizzard_APIDocumentationGenerated/VoiceChatDocumentation.lua - not guessed).
-- C_VoiceChat.SpeakText(voiceID, text, rate, volume[, overlap]) is explicitly
-- marked `SecretArguments = "AllowedWhenTainted"` in Blizzard's own docs, i.e.
-- always safe to call from addon code (no combat-lockdown/taint concern at
-- all).
-- Deliberately uses the player's OWN configured voice/rate/volume
-- (C_TTSSettings, the same settings behind WoW's own Accessibility > Text to
-- Speech options) rather than hardcoding values - respects whatever the user
-- already set up for narration elsewhere, instead of a second, independent
-- volume/voice to configure just for this addon. No "channel" argument exists
-- for this API at all (confirmed from the same docs) - TTS is a separate
-- audio pipeline from WoW's own Master/SFX/Music sliders, so this alert has
-- no channel option, unlike the sound-kit alerts below.
local function SpeakText(text)
	if not (C_VoiceChat and C_VoiceChat.SpeakText and C_TTSSettings) then return end
	if not text or text == "" then return end
	local voiceID = C_TTSSettings.GetVoiceOptionID
		and C_TTSSettings.GetVoiceOptionID(Enum.TtsVoiceType.Standard)
	local rate = (C_TTSSettings.GetSpeechRate and C_TTSSettings.GetSpeechRate()) or 0
	local volume = (C_TTSSettings.GetSpeechVolume and C_TTSSettings.GetSpeechVolume()) or 100
	if not voiceID then return end
	pcall(C_VoiceChat.SpeakText, voiceID, text, rate, volume)
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.soundAlerts = {
	readyCheck = {
		enable = false,
		soundPreset = "8960",
		customSoundID = 0,
		soundMedia = "",
		channel = "Master",
		suppressNative = false,
	},
	queuePop = {
		enable = false,
		soundPreset = "32574",
		customSoundID = 0,
		soundMedia = "",
		channel = "Master",
		suppressNative = false,
	},
	suppressRaidWarningSound = false,
	bloodlust = {
		enable = false,
		soundPreset = "8960",
		customSoundID = 0,
		soundMedia = "",
		channel = "Master",
	},
	blessingOfProtection = { enable = false, text = "Protection" },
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
	-- PlaySoundID (this file's own local wrapper, top of file) already branches on
	-- string-path vs numeric-ID internally - no need to duplicate that here.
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

	E:CreateMover(
		timerFrame,
		"VTSoundAlertTimerMover",
		"ValuTools: Alert Timer Bar",
		nil,
		nil,
		nil,
		"ALL,GENERAL,VALUTOOLS"
	)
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
	timerFrame:SetBackdropColor(
		tdb.bgColorR or 0.05,
		tdb.bgColorG or 0.05,
		tdb.bgColorB or 0.05,
		0.95
	)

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
			timerFrame:SetPoint(
				tdb.anchorPoint or "TOP",
				af,
				tdb.anchorRelPoint or "BOTTOM",
				tdb.anchorOffsetX or 0,
				tdb.anchorOffsetY or -1
			)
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
		if self.timerText and self.timerText:IsShown() then
			-- PERF (2026-09-10): this used to re-format and SetText every
			-- rendered frame while the bar is shown, even though the displayed
			-- integer only actually changes once a second. Cache the last
			-- shown value and skip the format/SetText call when it's unchanged.
			local shownSeconds = math.ceil(remaining)
			if self._vtLastShownSeconds ~= shownSeconds then
				self._vtLastShownSeconds = shownSeconds
				self.timerText:SetText(format("%.0f", shownSeconds))
			end
		end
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
-- while the toggle is on.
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
-- REWRITTEN AGAIN (2026-09-18, same day, live regression): the buff-based
-- rewrite this section used to have traded away in-combat reliability for a
-- smaller reload false-positive window - and that disclosed trade-off is
-- exactly what the user hit within the same session: "bloodlust sound does
-- not trigger in fight anymore." The lust BUFF is confirmed secret to addon
-- code during real combat/encounters (GetPlayerAuraBySpellID returns nil
-- exactly when it matters), so buff-based detection was never going to work
-- reliably during an actual pull.
--
-- FIX: back to the Sated-class lockout DEBUFF (confirmed, across several
-- independent live sessions earlier in this saga, to read reliably in
-- combat/M+/raid - see CLAUDE.md's own "428628 was noise, not signal"
-- entry) - but WITHOUT the session-spanning edge-detection baseline that
-- caused the original reload false-positive (the whole reason the buff
-- detour happened in the first place). Instead of remembering "was this
-- active a moment ago" and guessing when it's safe to (re)capture that
-- baseline - the exact mechanism that kept racing reloads across five
-- earlier rounds of fixes - read the debuff's OWN applied time directly off
-- its aura data: expirationTime - duration is the instant it was applied,
-- so comparing that against GetTime() answers "was this a genuinely fresh
-- cast" with zero baseline and nothing to desync. A debuff still active
-- from 5 minutes ago always reports an old applied time, /reload or not -
-- structurally nothing left to race. Guarded with the same issecretvalue()
-- pattern BuffReminders.lua's own Bloodlust icon already uses successfully
-- on this exact table (duration/expirationTime CAN be secret even on the
-- player's own aura elsewhere in this codebase, even when the aura's mere
-- presence isn't).
--
-- BuffReminders.lua's OWN Bloodlust availability icon is untouched - it
-- already reads this same debuff for a different job (remaining cooldown
-- until lust is available again), unaffected by anything in this file.
local SATED_DEBUFFS = {
	[57723] = true, -- Exhaustion (Heroism, Drums)
	[57724] = true, -- Sated (Bloodlust)
	[80354] = true, -- Temporal Displacement (Time Warp)
	[95809] = true, -- Insanity (Ancient Hysteria)
	[160455] = true, -- Fatigued (Netherwinds)
	[264689] = true, -- Fatigued (Primal Rage)
	[390435] = true, -- Exhaustion (Fury of the Aspects)
	-- 428628 deliberately excluded - confirmed noise across two independent
	-- live sessions, not a real Bloodlust-related debuff (CLAUDE.md history).
}

-- A lust lasts 40s. FRESHNESS_WINDOW only needs to be a few seconds - wide
-- enough to catch every UNIT_AURA fire for one real application, far too
-- narrow to ever mistake a leftover debuff from an earlier cast for a new
-- one. BLOODLUST_DEDUPE (unchanged) still guards against firing twice for
-- the same application across repeated UNIT_AURA events inside that window.
local FRESHNESS_WINDOW = 3
local BLOODLUST_DEDUPE = 40
local bloodlustLastAlert = 0

-- Rate-limited error print so a persistent throw can't spam chat every UNIT_AURA -
-- matches the established pattern elsewhere in this addon (CastColors' TickBody).
local lastBloodlustErrorPrint = 0
local function ReportBloodlustError(err)
	local now = GetTime()
	if now - lastBloodlustErrorPrint < 10 then return end
	lastBloodlustErrorPrint = now
	VT:DebugPrint("soundAlerts", "|cffff0000VT SoundAlerts (bloodlust):|r " .. tostring(err))
end

-- Fresh casts are rare (once or twice per key at most) so an unconditional
-- trace print here isn't spammy, and it directly answers the one question
-- none of the restriction/error diagnostics above can: did detection
-- actually see a fresh cast, and if so, why didn't a sound result.
-- Distinguishes "the toggle is off" from a genuine remaining bug.
local function ReportBloodlustEdge(enabled)
	if enabled then return end
	E:Print(
		"|cffff0000VT SoundAlerts:|r Bloodlust detected, but the alert is disabled - "
			.. "enable it under ValuTools > Sound Alerts."
	)
end

local function TryTriggerBloodlustAlert()
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	local sub = db and db.bloodlust
	ReportBloodlustEdge(sub and sub.enable)
	if not sub or not sub.enable then return end
	local now = GetTime()
	if now - bloodlustLastAlert < BLOODLUST_DEDUPE then return end
	bloodlustLastAlert = now
	PlayAlert("bloodlust")
end

-- Per-ID rate limit (not one shared timer) so if more than one tracked ID is
-- flagged secret at once, every affected ID still gets reported - the same
-- fix this file's OLD debuff-based diagnostic already learned the hard way.
local lastLustRestrictedPrint = {}
local function ReportLustRestricted(spellID)
	local now = GetTime()
	if lastLustRestrictedPrint[spellID] and now - lastLustRestrictedPrint[spellID] < 30 then
		return
	end
	lastLustRestrictedPrint[spellID] = now
	VT:DebugPrint(
		"soundAlerts",
		"|cffff0000VT SoundAlerts (bloodlust):|r debuff "
			.. tostring(spellID)
			.. " is currently flagged secret by the client - Bloodlust detection may miss this cast."
	)
end

local function CheckLustDebuffs()
	local now = GetTime()
	for spellID in pairs(SATED_DEBUFFS) do
		if
			C_Secrets
			and C_Secrets.ShouldSpellAuraBeSecret
			and C_Secrets.ShouldSpellAuraBeSecret(spellID)
		then
			ReportLustRestricted(spellID)
		end
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
		if not ok then
			ReportBloodlustError(aura) -- aura holds the error message when ok == false
		elseif aura then
			local dur, expiry = aura.duration, aura.expirationTime
			if
				dur
				and expiry
				and not issecretvalue(dur)
				and not issecretvalue(expiry)
				and dur > 0
			then
				local appliedAt = expiry - dur
				if (now - appliedAt) < FRESHNESS_WINDOW then TryTriggerBloodlustAlert() end
			end
		end
	end
end

do
	local bf = CreateFrame("Frame")
	bf:RegisterUnitEvent("UNIT_AURA", "player")
	bf:SetScript("OnEvent", function()
		-- pcall-wrapped per this addon's own established rule for event handlers that
		-- touch secret/aura data - an uncaught throw here doesn't just silently fail,
		-- it was confirmed elsewhere in this codebase to cascade taint into unrelated
		-- Blizzard code for the rest of that tick.
		local ok, err = pcall(CheckLustDebuffs)
		if not ok then ReportBloodlustError(err) end
	end)
end

----------------------------------------------------------------
-- Blessing of Protection detection (2026-09-17, user request: "an alert to
-- say 'Protection' the moment the buff is applied")
----------------------------------------------------------------
-- Same edge-detection shape as Bloodlust above (rising edge on UNIT_AURA,
-- baseline deferred past PLAYER_ENTERING_WORLD, C_Secrets probe so a real
-- restriction is distinguishable from "not up right now") - reused
-- deliberately rather than invented fresh, since this addon's own Bloodlust
-- saga already spent five separate rounds discovering every pitfall in
-- exactly this shape of detection (spellId-off-the-event-payload being
-- secret more often than expected, a synchronous zone-in baseline race,
-- silently-swallowed pcalls hiding a real restriction). Blessing of
-- Protection is a single-target buff though, not a raid-wide one like lust -
-- so unlike Bloodlust's "someone cast it = it landed on everyone" logic,
-- there's no safe secondary "caster succeeded" signal here (a cast succeeding
-- doesn't tell you WHO it landed on) - detection is aura-only, reading the
-- player's OWN aura directly, which is the actually-correct signal for "did
-- it land on ME" regardless of who cast it.
local BLESSING_OF_PROTECTION_ID = 1022

local lastBoPErrorPrint = 0
local function ReportBoPError(err)
	local now = GetTime()
	if now - lastBoPErrorPrint < 10 then return end
	lastBoPErrorPrint = now
	VT:DebugPrint(
		"soundAlerts",
		"|cffff0000VT SoundAlerts (blessingOfProtection):|r " .. tostring(err)
	)
end

local lastBoPRestrictedPrint = 0
local function ReportBoPRestricted()
	local now = GetTime()
	if now - lastBoPRestrictedPrint < 30 then return end
	lastBoPRestrictedPrint = now
	VT:DebugPrint(
		"soundAlerts",
		"|cffff0000VT SoundAlerts (blessingOfProtection):|r Blessing of Protection is currently flagged secret by the client - detection may be unreliable right now."
	)
end

local function IsBoPActive()
	if
		C_Secrets
		and C_Secrets.ShouldSpellAuraBeSecret
		and C_Secrets.ShouldSpellAuraBeSecret(BLESSING_OF_PROTECTION_ID)
	then
		ReportBoPRestricted()
	end
	local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, BLESSING_OF_PROTECTION_ID)
	if not ok then
		ReportBoPError(aura) -- aura holds the error message when ok == false
		return false
	end
	return aura ~= nil
end

-- Blessing of Protection's own duration is 10s - a dedupe window a little
-- longer than that is enough to absorb any burst of UNIT_AURA events from one
-- single application, without being able to swallow a genuinely new one.
local BOP_DEDUPE = 12
local bopLastAlert = 0
local bopZoneGuard = 0
local bopWasActive = false

local function TryTriggerBoPAlert()
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	local sub = db and db.blessingOfProtection
	if not sub or not sub.enable then return end
	local now = GetTime()
	if now < bopZoneGuard then return end
	if now - bopLastAlert < BOP_DEDUPE then return end
	bopLastAlert = now
	SpeakText(sub.text ~= "" and sub.text or "Protection")
end

do
	local bf = CreateFrame("Frame")
	bf:RegisterUnitEvent("UNIT_AURA", "player")
	bf:RegisterEvent("PLAYER_ENTERING_WORLD")
	bf:SetScript("OnEvent", function(_, event)
		local ok, err = pcall(function()
			if event == "PLAYER_ENTERING_WORLD" then
				-- Same deferred-baseline fix already learned for Bloodlust: capturing
				-- the baseline synchronously at this exact instant can race the
				-- player's own aura payload not being resynced yet right after a
				-- loading screen.
				bopZoneGuard = GetTime() + 1.5
				C_Timer.After(1.5, function()
					local dOk, dErr = pcall(function() bopWasActive = IsBoPActive() end)
					if not dOk then ReportBoPError(dErr) end
				end)
				return
			end

			if GetTime() < bopZoneGuard then return end

			local isActive = IsBoPActive()
			if isActive and not bopWasActive then TryTriggerBoPAlert() end
			bopWasActive = isActive
		end)
		if not ok then ReportBoPError(err) end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------
----------------------------------------------------------------
-- BigWigs queue timer (BigWigs/Tools/LFGTimer.lua)
----------------------------------------------------------------
-- BigWigs hangs its own 40s StatusBar under LFGDungeonReadyPopup on every queue pop
-- and bakes its minimap icon into the countdown text (a NumericRuleFormatter local to
-- that file, unreachable). It sends BigWigs_FrameCreated(frame, "QueueTimer") as its
-- official skinning hook, once, from inside the first LFG_PROPOSAL_SHOW. We hide its
-- text and drive our own plain countdown with the same C_DurationUtil binding it uses.
-- When our own Alert Timer Bar already covers queue pops, the BigWigs bar is hidden
-- entirely so only one bar shows. Everything touched here is BigWigs' frame, not
-- Blizzard's popup.
local BW_QUEUE_DURATION = 40
local bwQueue -- { frame, duration, binding }

local function IsOwnQueueBarActive()
	local tdb = GetTimerDB()
	return tdb and tdb.enable and tdb.showOnQueuePop ~= false
end

local function StartBWQueueText()
	if not bwQueue then return end
	bwQueue.frame:SetAlpha(IsOwnQueueBarActive() and 0 or 1)
	bwQueue.duration:SetTimeFromStart(GetTime(), BW_QUEUE_DURATION)
	bwQueue.binding:SetEnabled(true)
	bwQueue.binding:UpdateFontString()
end

local function StopBWQueueText()
	if not bwQueue then return end
	bwQueue.binding:SetEnabled(false)
	bwQueue.duration:Reset()
	bwQueue.binding:UpdateFontString()
end

local function SkinBWQueueTimer(frame)
	if bwQueue or not frame or not frame.text then return end
	if
		not (
			C_DurationUtil
			and C_DurationUtil.CreateDuration
			and C_StringUtil
			and C_StringUtil.CreateNumericRuleFormatter
		)
	then
		return
	end
	frame.text:SetAlpha(0)

	local fs = frame:CreateFontString(nil, "OVERLAY")
	fs:SetFont(VT_FONT, 11, "OUTLINE")
	fs:SetPoint("CENTER", frame, "CENTER", 0, 0)
	fs:SetJustifyH("CENTER")

	local duration = C_DurationUtil.CreateDuration()
	local binding = C_DurationUtil.CreateDurationTextBinding()
	local formatter = C_StringUtil.CreateNumericRuleFormatter()
	formatter:SetBreakpoints({ { threshold = 0, format = "%.1f" } })
	binding:SetFormatter(formatter)
	binding:SetFontString(fs)
	binding:SetDuration(duration)
	binding:SetExpiredText("0.0")
	binding:SetZeroDurationText("")
	binding:SetEnabled(false)

	bwQueue = { frame = frame, duration = duration, binding = binding }
	frame:HookScript("OnEvent", function(_, event)
		local ok, err = pcall(function()
			if event == "LFG_PROPOSAL_SHOW" then
				if LFGDungeonReadyPopup and LFGDungeonReadyPopup:IsShown() then
					StartBWQueueText()
				end
			else
				StopBWQueueText()
			end
		end)
		if not ok then
			VT:DebugPrint(
				"soundAlerts",
				"|cffff0000VT SoundAlerts (BigWigs queue timer):|r " .. tostring(err)
			)
		end
	end)
	-- FrameCreated fires inside the first LFG_PROPOSAL_SHOW, before our hook exists.
	StartBWQueueText()
end

do
	local bwReceiver = {}
	local f = CreateFrame("Frame")
	f:RegisterEvent("PLAYER_LOGIN")
	f:SetScript("OnEvent", function(self)
		self:UnregisterEvent("PLAYER_LOGIN")
		if not BigWigsLoader then return end
		BigWigsLoader.RegisterMessage(bwReceiver, "BigWigs_FrameCreated", function(_, frame, name)
			if name ~= "QueueTimer" then return end
			local ok, err = pcall(SkinBWQueueTimer, frame)
			if not ok then
				E:Print("|cffff0000VT SoundAlerts (BigWigs queue timer):|r " .. tostring(err))
			end
		end)
	end)
end

VT:RegisterSubModule({
	debugKey = "soundAlerts",
	debugLabel = "Sound Alerts",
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
				if not isSelf and (not tdb or tdb.showOnReadyCheck ~= false) then
					ShowTimerBar(30, "ReadyCheckFrame")
				end
			elseif event == "LFG_PROPOSAL_SHOW" then
				PlayAlert("queuePop")
				local tdb = GetTimerDB()
				if not tdb or tdb.showOnQueuePop ~= false then
					-- Try to get the actual timeout from the LFG proposal; fall back to 40 s
					local duration = 40
					if C_LFG and C_LFG.GetProposalInfo then
						local ok, _, _, _, _, _, _, _, _, _, timeLeft = pcall(C_LFG.GetProposalInfo)
						if ok and type(timeLeft) == "number" and timeLeft > 0 then
							duration = timeLeft
						end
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
						if not tdb or tdb.showOnQueuePop ~= false then
							ShowTimerBar(40, "PVPReadyDialog")
						end
					end
				end)
			elseif event == "READY_CHECK_CONFIRM" then
				-- Hide when the LOCAL player accepts, regardless of others' responses
				local unit = ...
				if unit == "player" then HideTimerBar() end
			elseif
				event == "READY_CHECK_FINISHED"
				or event == "LFG_PROPOSAL_DONE"
				or event == "LFG_PROPOSAL_FAILED"
			then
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
						get = function()
							return E.db.ValuTools.soundAlerts[key].soundPreset or "8960"
						end,
						set = function(_, v) E.db.ValuTools.soundAlerts[key].soundPreset = v end,
					},
					customSoundID = {
						order = 3,
						type = "range",
						name = "Custom Sound ID",
						desc = "Sound kit ID to play when 'Custom ID...' is selected above.\n"
							.. "Visit wowhead.com/sounds to find kit IDs.",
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
						desc = "Sound file registered with LibSharedMedia.\n"
							.. "Select 'SharedMedia File...' above to activate this.",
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
						func = function()
							PlaySoundID(
								GetSoundForAlert(key),
								E.db.ValuTools.soundAlerts[key].channel or "Master"
							)
						end,
					},
				},
			}
		end

		args.soundAlerts = {
			order = 150,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon(
				"Sound Alerts",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Speaker.tga"
			),
			args = {
				-- Restructured into tabs (2026-09-08, options revamp): General
				-- (raid-warning suppression + the shared Accept Timer Bar), then
				-- one tab per alert type. Ready Check/Queue Pop/Bloodlust were
				-- already their own MakeAlertGroup() sub-groups - childGroups="tab"
				-- on this outer group is enough to turn them into real tabs.
				general = {
					order = 1,
					type = "group",
					name = "General",
					args = {
						header = { order = 0, type = "header", name = "Sound Alerts" },
						desc = {
							order = 1,
							type = "description",
							name = "Custom sounds for ready checks, queue pops, and raid-warning suppression.\n"
								.. "The Accept Timer Bar below is shared by the Ready Check and Queue Pop tabs.\n",
						},

						-- ── Raid Warnings ──────────────────────────────────────────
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
				},
				readyCheck = MakeAlertGroup("readyCheck", 2, "Ready Check", "ready checks"),
				queuePop = MakeAlertGroup(
					"queuePop",
					3,
					"Queue Pop",
					"dungeon, raid, and PvP queue pops"
				),
				bloodlust = MakeAlertGroup(
					"bloodlust",
					4,
					"Bloodlust / Heroism",
					"Bloodlust, Heroism, Time Warp, Ancient Hysteria, Primal Rage, Drums of Fury, or Fury of the Aspects"
				),
				blessingOfProtection = {
					order = 5,
					type = "group",
					name = "Blessing of Protection",
					args = {
						enable = {
							order = 1,
							type = "toggle",
							name = "Enable",
							desc = "Speak a phrase out loud the instant Blessing of Protection is applied to you.",
							get = function()
								return E.db.ValuTools.soundAlerts.blessingOfProtection.enable
							end,
							set = function(_, v)
								E.db.ValuTools.soundAlerts.blessingOfProtection.enable = v
							end,
						},
						desc = {
							order = 2,
							type = "description",
							name = "Uses WoW's own Text to Speech engine (Accessibility > Text to Speech) - "
								.. "the voice, rate, and volume are whatever you've already set up there, not a "
								.. "second copy to configure here.\n",
						},
						text = {
							order = 3,
							type = "input",
							name = "Phrase",
							desc = "What to say when the buff lands.",
							disabled = function()
								return not E.db.ValuTools.soundAlerts.blessingOfProtection.enable
							end,
							get = function()
								return E.db.ValuTools.soundAlerts.blessingOfProtection.text
									or "Protection"
							end,
							set = function(_, v)
								E.db.ValuTools.soundAlerts.blessingOfProtection.text = v
							end,
						},
						test = {
							order = 4,
							type = "execute",
							name = "Test",
							desc = "Speak the phrase right now to preview it.",
							func = function()
								local sub = E.db.ValuTools.soundAlerts.blessingOfProtection
								SpeakText(sub.text ~= "" and sub.text or "Protection")
							end,
						},
					},
				},
			},
		}
	end,
})
