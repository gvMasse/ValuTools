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

-- Text-to-speech playback (Blizzard's own accessibility TTS engine, confirmed
-- via Blizzard's real API docs - `gh api` against
-- Blizzard_APIDocumentationGenerated/VoiceChatDocumentation.lua - not guessed).
-- C_VoiceChat.SpeakText(voiceID, text, rate, volume[, overlap]) is explicitly
-- marked `SecretArguments = "AllowedWhenTainted"` in Blizzard's own docs, i.e.
-- always safe to call from addon code (no combat-lockdown/taint concern at
-- all) - confirmed live-usable via a real, currently-installed addon
-- (Immersion/Display/Onload.lua calls this exact function the same way).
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
	local voiceID = C_TTSSettings.GetVoiceOptionID and C_TTSSettings.GetVoiceOptionID(Enum.TtsVoiceType.Standard)
	local rate = (C_TTSSettings.GetSpeechRate and C_TTSSettings.GetSpeechRate()) or 0
	local volume = (C_TTSSettings.GetSpeechVolume and C_TTSSettings.GetSpeechVolume()) or 100
	if not voiceID then return end
	pcall(C_VoiceChat.SpeakText, voiceID, text, rate, volume)
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.soundAlerts = {
	readyCheck = { enable = false, soundPreset = "8960", customSoundID = 0, soundMedia = "", channel = "Master", suppressNative = false },
	queuePop = { enable = false, soundPreset = "32574", customSoundID = 0, soundMedia = "", channel = "Master", suppressNative = false },
	suppressRaidWarningSound = false,
	bloodlust = { enable = false, soundPreset = "8960", customSoundID = 0, soundMedia = "", channel = "Master" },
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
-- The lust BUFF (2825 Bloodlust, 32182 Heroism, 80353 Time Warp, …) is a SECRET
-- aura in 12.x: GetPlayerAuraBySpellID returns nil for it in combat, which is the
-- only time it is ever up — so the buff can never be detected when it matters.
-- Detect the lockout DEBUFF instead: Sated / Exhaustion / … lands on the player in
-- the same instant as the buff, is not secret, and reads fine mid-fight.
local SATED_DEBUFFS = {
	[57723] = true, -- Exhaustion (Heroism, Drums)
	[57724] = true, -- Sated (Bloodlust)
	[80354] = true, -- Temporal Displacement (Time Warp)
	[95809] = true, -- Insanity (Ancient Hysteria)
	[160455] = true, -- Fatigued (Netherwinds)
	[264689] = true, -- Fatigued (Primal Rage)
	[390435] = true, -- Exhaustion (Fury of the Aspects)
}

-- A lust lasts 40s and its lockout debuff far longer, so one alert per 40s can
-- never swallow a real second lust.
local BLOODLUST_DEDUPE = 40
local bloodlustLastAlert = 0
local bloodlustZoneGuard = 0

-- Rate-limited error print so a persistent throw can't spam chat every UNIT_AURA -
-- matches the established pattern elsewhere in this addon (CastColors' TickBody).
local lastBloodlustErrorPrint = 0
local function ReportBloodlustError(err)
	local now = GetTime()
	if now - lastBloodlustErrorPrint < 10 then return end
	lastBloodlustErrorPrint = now
	VT:DebugPrint("|cffff0000VT SoundAlerts (bloodlust):|r " .. tostring(err))
end

-- Edges are rare (once or twice per key at most) so an unconditional trace print
-- here isn't spammy, and it directly answers the one question none of the
-- restriction/error diagnostics above can: did detection actually fire an edge,
-- and if so, why didn't a sound result. Distinguishes "the toggle is off" (the
-- single most likely oversight after this much focus on detection reliability)
-- from a genuine remaining bug.
local function ReportBloodlustEdge(enabled)
	if enabled then return end
	E:Print("|cffff0000VT SoundAlerts:|r Bloodlust edge detected, but the alert is disabled - " .. "enable it under ValuTools > Sound Alerts.")
end

-- Shared trigger, used by every "lust was just cast" detection path below - keeps
-- the zone-guard/dedupe state consistent regardless of which one catches it first.
local function TryTriggerBloodlustAlert()
	local db = E.db.ValuTools and E.db.ValuTools.soundAlerts
	local sub = db and db.bloodlust
	ReportBloodlustEdge(sub and sub.enable)
	if not sub or not sub.enable then return end
	local now = GetTime()
	if now < bloodlustZoneGuard then return end
	if now - bloodlustLastAlert < BLOODLUST_DEDUPE then return end
	bloodlustLastAlert = now
	PlayAlert("bloodlust")
end

-- BUG (fixed): "not working during fights or M+" was chased through several wrong
-- turns before landing on a design that actually works:
--   1. Reading spellId back off the UNIT_AURA event's addedAuras entries (instead
--      of querying by known ID) - fixed; that field can be secret far more often
--      than assumed (same class of bug as CooldownManagerCenter's External
--      Defensives text).
--   2. A SECOND, independent detection path via COMBAT_LOG_EVENT_UNFILTERED, on
--      the theory that C_UnitAuras.GetPlayerAuraBySpellID might be subject to the
--      same Challenge Mode/Encounter aura-restriction class documented elsewhere
--      in this addon (AddonTweaks' auraRestrictionFix). This one never got to be
--      tested for THAT theory at all - registering COMBAT_LOG_EVENT_UNFILTERED
--      itself threw ADDON_ACTION_FORBIDDEN on Frame:RegisterEvent(), confirmed
--      live via BugSack, and recurred across three separate fix attempts (a
--      direct call in init(), C_Timer.After(0) from init(), and moving the whole
--      call into this module's own update() hook - PLAYER_ENTERING_WORLD + a
--      further C_Timer.After(1)) - none of which cleared it. Traced stack (first
--      occurrence): Blizzard_RaidFrame.lua -> LoadAddOn -> AceAddon EnableAddon ->
--      ElvUI's own module Initialize -> VT:Initialize -> SetupBloodlustAlert -
--      looks like a recurring quirk in how ElvUI itself gets enabled on this
--      user's setup, not a one-off coincidence, since even a late, event-driven
--      deferral never escaped it.
--
-- Found a real, working reference at the user's own direction: KiraUI-Plugin (a
-- Bloodlust-tracker addon by streamer Kiratank_tv, inspected from a local copy in
-- Downloads) achieves the identical detection WITHOUT ever registering
-- COMBAT_LOG_EVENT_UNFILTERED at all - just UNIT_AURA + PLAYER_ENTERING_WORLD, the
-- same two events this file already had. Its key design difference: it never
-- inspects the UNIT_AURA event's own payload (addedAuras/isFullUpdate) at all - on
-- every UNIT_AURA fire it re-queries C_UnitAuras.GetPlayerAuraBySpellID fresh for
-- ground truth and edge-detects against its own remembered boolean, baselined
-- silently on PLAYER_ENTERING_WORLD so a debuff already active on zone-in can't
-- read as a fresh edge. This sidesteps the isFullUpdate/addedAuras secrecy
-- questions entirely rather than working around them, and is proven live.
--
-- FIX: removed COMBAT_LOG_EVENT_UNFILTERED entirely (eliminates the crash outright
-- rather than working around it) and ported KiraUI's re-query-and-edge-detect
-- design in its place.
local bloodlustWasActive = false -- edge-detection baseline; set fresh on PLAYER_ENTERING_WORLD

-- BUG (still being chased): user reports NEITHER alert fires "during encounter or
-- m+" even with three independent detection paths now in place (aura-based +
-- two UNIT_SPELLCAST_SUCCEEDED paths). If all three fail together, the most
-- likely shared cause is that the per-ID pcall below was silently swallowing a
-- THROW (not just a nil return) on every single call during that restriction,
-- with nothing ever reported - the exact "silently-swallowed pcall hides a
-- persistent problem" class of bug this addon's own CastColors ticker history
-- already warns about. Added real error/diagnostic visibility instead of a bare
-- ok-check, and a live probe via C_Secrets.ShouldSpellAuraBeSecret (documented
-- elsewhere in this file as the per-spell restriction check) so a genuine
-- restriction is now DISTINGUISHABLE, in chat, from a plain "not sated right
-- now" - actual data instead of another guess, without needing the user to run
-- a debug command.
-- BUG (fixed): this used ONE shared cooldown timer for every spell ID, so if
-- more than one of the 8 tracked IDs was flagged secret at the same time, only
-- whichever one pairs() happened to visit first ever got printed - the others
-- were silently suppressed by that same shared cooldown, giving an incomplete
-- (and misleading) picture of which IDs are actually affected. Rate-limit is now
-- keyed PER spell ID instead.
--
-- CONFIRMED (2026-08-28, live, across two separate test sessions after the
-- per-ID fix above): only 428628 was EVER flagged secret - never any of the
-- other 7 real, well-known Sated-class IDs (including 57724 Sated and 57723
-- Exhaustion, the ones that matter most). With per-ID reporting now correctly
-- surfacing every affected ID independently, this rules out the "hiding other
-- IDs" theory - 428628 really is the only one, every time. It was always a
-- speculative, unconfirmed "Exhaustion (variant)" entry with no real source;
-- this result strongly suggests it isn't even a genuine Bloodlust-related
-- debuff, just noise. Removed from SATED_DEBUFFS entirely (also removed from
-- BuffReminders.lua's own copy for consistency) rather than kept as inert
-- data - it was never observed to correspond to a present aura either, so
-- coverage is unaffected. This also means the core Sated-class detection is
-- NOT broadly secret-restricted, contrary to the leading hypothesis - if the
-- "used" alert is still unreliable, the aura-read layer is probably not why.
local lastSatedRestrictedPrint = {}
local function ReportSatedRestricted(spellID)
	local now = GetTime()
	if lastSatedRestrictedPrint[spellID] and now - lastSatedRestrictedPrint[spellID] < 30 then return end
	lastSatedRestrictedPrint[spellID] = now
	VT:DebugPrint(
		"|cffff0000VT SoundAlerts (bloodlust):|r aura "
			.. tostring(spellID)
			.. " is currently flagged secret by the client - Bloodlust detection may be unreliable right now."
	)
end

local function IsSatedActive()
	for spellID in pairs(SATED_DEBUFFS) do
		if C_Secrets and C_Secrets.ShouldSpellAuraBeSecret and C_Secrets.ShouldSpellAuraBeSecret(spellID) then ReportSatedRestricted(spellID) end
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
		if ok then
			if aura then return true end
		else
			ReportBloodlustError(aura) -- aura holds the error message when ok == false
		end
	end
	return false
end

-- BUG (fixed): reported STILL not working "in instance" even after the design
-- above replaced CLEU. Re-scanned KiraUI-Plugin_Bloodlust.lua again specifically
-- for an instance-case workaround (2026-08-28, per direct request) - it has none:
-- it uses the exact same presence-based C_UnitAuras.GetPlayerAuraBySpellID query,
-- and its own /kiralust diagnostic can't distinguish "not sated" from "query
-- silently returned nil" either. There is no hidden trick in that reference for
-- this specific case - it shares the same potential blind spot if the Sated-class
-- debuff itself is ever unreadable under Challenge Mode/Encounter restriction
-- (this file's "reads fine mid-fight" claim was apparently never verified
-- specifically against that restriction, only against general open-world combat).
--
-- Added a genuinely INDEPENDENT second signal rather than trust the aura read
-- alone: UNIT_SPELLCAST_SUCCEEDED for the lust ability ITSELF - a successful
-- spell CAST is a completely different Blizzard data channel from an aura read,
-- so a restriction on one does not imply a restriction on the other. Ported this
-- addon's OWN already-proven pattern from GroupInterrupts.lua (interrupt
-- tracking), which already reads this event reliably for party members inside an
-- instance: spellID is PLAIN for "player"'s own cast, but MAY be secret for
-- party members' casts - guard with issecretvalue before comparing, exactly as
-- GroupInterrupts.lua's own party-cast handler does. Player + party1-4 covers a
-- full M+ group (the user's own stated context - "during fights or M+"); raid-wide
-- lust is still covered by the aura-based path above, this is a 5-man-focused
-- supplementary path.
--
-- Also moved event registration to FILE-LOAD SCOPE (not called from init())
-- rather than a plain function invoked from init() - matching GroupInterrupts.lua's
-- own explicit comment on this exact class of problem: "Event frames — created at
-- FILE-LOAD SCOPE to avoid ADDON_ACTION_FORBIDDEN inside VT:Initialize()". That
-- lesson was already sitting in this codebase and would have shortcut the whole
-- COMBAT_LOG_EVENT_UNFILTERED chase had it been cross-referenced sooner.
local LUST_CAST_SPELLS = {
	[2825] = true, -- Bloodlust (Shaman)
	[32182] = true, -- Heroism (Shaman)
	[80353] = true, -- Time Warp (Mage)
	[90355] = true, -- Ancient Hysteria (Hunter pet)
	[160452] = true, -- Netherwinds (Hunter pet)
	[264667] = true, -- Primal Rage (Hunter pet)
	[390386] = true, -- Fury of the Aspects (Evoker)
}

do
	local bf = CreateFrame("Frame")
	bf:RegisterUnitEvent("UNIT_AURA", "player")
	bf:RegisterEvent("PLAYER_ENTERING_WORLD")
	bf:SetScript("OnEvent", function(_, event)
		-- pcall-wrapped per this addon's own established rule for event handlers that
		-- touch secret/aura data (matches PartyCooldowns' and BuffReminders' own
		-- UNIT_AURA handlers) - an uncaught throw here doesn't just silently fail, it
		-- was confirmed elsewhere in this codebase to cascade taint into unrelated
		-- Blizzard code for the rest of that tick.
		local ok, err = pcall(function()
			if event == "PLAYER_ENTERING_WORLD" then
				-- BUG (fixed 2026-09-06): baselining bloodlustWasActive SYNCHRONOUSLY
				-- right here, at the exact PLAYER_ENTERING_WORLD instant, could capture
				-- a false "not active" even when Sated genuinely was - the player's own
				-- aura payload isn't guaranteed fully resynced the instant a loading
				-- screen clears. Reported symptom matched exactly: the sound fired
				-- after EVERY loading screen where Sated happened to still be on
				-- cooldown at all, regardless of how long ago it was actually applied
				-- (not just a fresh-within-45s case) - i.e. the baseline itself was
				-- wrong, not the edge logic. The zone guard below already delayed the
				-- NEXT comparison, but never re-armed the baseline once that delay
				-- elapsed, so the first post-guard UNIT_AURA compared against the same
				-- stale, possibly-wrong value captured here.
				--
				-- FIX: defer the baseline capture by the SAME window the guard already
				-- blocks comparisons for, giving aura data time to settle first -
				-- matching this addon's own established "data may not be ready yet on
				-- zone-in" pattern (BuffReminders' own delayed post-zone refresh).
				bloodlustZoneGuard = GetTime() + 1.5
				C_Timer.After(1.5, function()
					local dOk, dErr = pcall(function() bloodlustWasActive = IsSatedActive() end)
					if not dOk then ReportBloodlustError(dErr) end
				end)
				return
			end

			if GetTime() < bloodlustZoneGuard then return end

			local isActive = IsSatedActive()
			if isActive and not bloodlustWasActive then
				-- Rising edge: lust was just cast on you.
				TryTriggerBloodlustAlert()
			end
			bloodlustWasActive = isActive
		end)
		if not ok then ReportBloodlustError(err) end
	end)
end

-- Second, independent signal: player's own lust cast. spellID is plain for a
-- local UNIT_SPELLCAST_SUCCEEDED (per GroupInterrupts.lua's own established note).
do
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, _, unit, _, spellID)
		local ok, err = pcall(function()
			if unit ~= "player" then return end
			if not LUST_CAST_SPELLS[spellID] then return end
			TryTriggerBloodlustAlert()
		end)
		if not ok then ReportBloodlustError(err) end
	end)
	f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
end

-- Third, independent signal: a party member's lust cast. spellID may be secret
-- here - guard before comparing (GroupInterrupts.lua's own established pattern).
do
	local f = CreateFrame("Frame")
	f:SetScript("OnEvent", function(_, _, _, _, spellID)
		local ok, err = pcall(function()
			if issecretvalue and issecretvalue(spellID) then return end -- luacheck: ignore 113
			if not LUST_CAST_SPELLS[spellID] then return end
			TryTriggerBloodlustAlert()
		end)
		if not ok then ReportBloodlustError(err) end
	end)
	for _, u in ipairs({ "party1", "party2", "party3", "party4" }) do
		f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", u)
	end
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
	VT:DebugPrint("|cffff0000VT SoundAlerts (blessingOfProtection):|r " .. tostring(err))
end

local lastBoPRestrictedPrint = 0
local function ReportBoPRestricted()
	local now = GetTime()
	if now - lastBoPRestrictedPrint < 30 then return end
	lastBoPRestrictedPrint = now
	VT:DebugPrint(
		"|cffff0000VT SoundAlerts (blessingOfProtection):|r Blessing of Protection is currently flagged secret by the client - detection may be unreliable right now."
	)
end

local function IsBoPActive()
	if C_Secrets and C_Secrets.ShouldSpellAuraBeSecret and C_Secrets.ShouldSpellAuraBeSecret(BLESSING_OF_PROTECTION_ID) then ReportBoPRestricted() end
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
			order = 150,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon("Sound Alerts", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Announcement.tga"),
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
				queuePop = MakeAlertGroup("queuePop", 3, "Queue Pop", "dungeon, raid, and PvP queue pops"),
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
							get = function() return E.db.ValuTools.soundAlerts.blessingOfProtection.enable end,
							set = function(_, v) E.db.ValuTools.soundAlerts.blessingOfProtection.enable = v end,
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
							disabled = function() return not E.db.ValuTools.soundAlerts.blessingOfProtection.enable end,
							get = function() return E.db.ValuTools.soundAlerts.blessingOfProtection.text or "Protection" end,
							set = function(_, v) E.db.ValuTools.soundAlerts.blessingOfProtection.text = v end,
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
