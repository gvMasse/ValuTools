local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

-- Architecture: the player's own interrupt cooldown is a SECRET value in 12.x
-- (C_Spell.GetSpellCooldownDuration():GetRemainingDuration()/:IsZero() are safe for
-- Blizzard C fns but throw in Lua < > == math / boolean tests). So both the colour
-- and the tick are driven straight off that duration object — never compared in Lua.
--
-- COLOR DECISION (kickDown): plain-only.
-- Whether to override is decided ENTIRELY from already-plain sources
-- (ReadRealKickRemaining / GetKickState, both issecretvalue-guarded) - never from
-- icd/ni. A prior version tried chaining EvaluateColorValueFromBoolean into a single
-- float and comparing it (`> 0.5`) in Lua on the theory that its documented-plain
-- return made that safe; it still threw in-game. Every OTHER use of that function in
-- this file only ever feeds its result to a Blizzard C fn (SetAlpha) and never
-- compares it in Lua - that turned out to be the load-bearing distinction, not the
-- "plain float" claim itself.
--
-- COLOR APPLICATION: never cache, always recompute fresh. Only when the plain
-- decision says "on CD AND interruptible" do we paint the kickDown colour; every
-- other case repaints ElvUI's OWN true current colour, computed FRESH from ElvUI's
-- own live config via ElvUI's own public color functions (UF.GetInterruptColor /
-- NP.Castbar_CheckInterrupt) - never by capturing and replaying whatever ElvUI
-- last happened to paint. An earlier design DID cache/replay a captured colour
-- (hooking SetStatusBarColor, storing _vtBase) and went through four rounds of
-- fixes chasing staleness bugs in it (latching, a hardcoded seed, a missing
-- NAME_PLATE_UNIT_REMOVED reset) before still reproducing - see CLAUDE.md for the
-- full history. The current design sidesteps the entire bug class structurally by
-- never caching a base colour at all. Nothing here is ever captured from "whatever was last painted", so
-- there's nothing to leak across pooled nameplate frame reuse in the first place.
--
-- TICK POSITION: duration-object APIs only.
-- :GetElapsedDuration() / :GetRemainingDuration() passed directly to StatusBar
-- SetValue() — Blizzard C fn, no Lua arithmetic, no taint.
-- The geometry trick self-hides the tick when kick won't be ready in time,
-- with zero Lua comparison of secret values.
--
-- notInterruptible is a secret boolean: select it with a PLAIN branch and pass it
-- straight to EvaluateColorValueFromBoolean. NEVER use `and`/`or` on it (that threw
-- for channels and wrongly showed the ready-window fill on uninterruptible casts).

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.castColors = {
	enable = false,
	kickDownR = 0.80,
	kickDownG = 0.10,
	kickDownB = 0.10,
	kickTick = {
		enable = true,
		r = 1.0,
		g = 0.8,
		b = 0.0,
		width = 2,
	},
	kickReadyFill = {
		enable = true,
		r = 0.318,
		g = 0.820,
		b = 0.357,
	},
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB() return E.db.ValuTools and E.db.ValuTools.castColors end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

-- A silently-discarded pcall() around a fire-and-forget call is how the OLD
-- SetCastbarColor staleness bug went unnoticed for so long (see CLAUDE.md) - the
-- error fired repeatedly with nothing ever printed. Capture and report every pcall
-- result in this file instead of discarding it, rate-limited so a persistent error
-- can't spam chat. Declared early (moved up from near the ticker) so ClearCastbarColor
-- can use it too - it's the very call that most needs this after almost repeating the
-- same silent-pcall mistake during the 2026-08-24 color-caching rewrite.
-- BUG (2026-09-13): this used to go through VT:DebugPrint, which is gated
-- behind E.db.ValuTools.debugMode (OFF by default) - the exact same class of
-- "the diagnostic exists but nobody not already in Debug Mode would ever see
-- it" gap already found and fixed once in AddonTweaks.lua's
-- GameTooltip_ClearWidgetSet history. This file's own CLAUDE.md history flags
-- "if a VT CastColors: error appears in chat... read it before guessing
-- further" as the standing next step for the STILL-OPEN stuck-pink bug below -
-- that instruction was never actually actionable for a user who never turned
-- Debug Mode on. Switched to E:Print (unconditional, still rate-limited),
-- matching the AddonTweaks precedent exactly.
local lastCastColorsErrorPrint = 0
local function ReportCastColorsError(err)
	local now = GetTime() -- luacheck: ignore 113
	if now - lastCastColorsErrorPrint < 10 then return end
	lastCastColorsErrorPrint = now
	E:Print("|cffff0000VT CastColors:|r " .. tostring(err))
end

----------------------------------------------------------------
-- Event-based cast tracking (plain GetTime() only — no secret values).
----------------------------------------------------------------
local castActive = {} -- [unit] = true while cast is in flight
local castStartSec = {} -- [unit] = GetTime() when cast started
local castEndSec = {} -- [unit] = estimated end time, or nil when castTime was secret
local castIsChannel = {} -- [unit] = true if channeling
local castInterruptible = {} -- [unit] = true only when cast CAN be interrupted

-- Diagnostic only - NOT read by any color-decision code. Records the last
-- wantOverride this file itself computed for a unit, so the options panel's
-- "Print State" button (PrintDebugState) can show it next to the castbar's
-- actual rendered color. A live mismatch
-- (lastWantOverride correctly false, but actual color still reads as the
-- configured Kick Down color) bisects the two remaining hypotheses from this
-- file's own history: false+stuck-pink points at ClearCastbarColor's repaint
-- call not actually taking effect; true+stuck-pink points back at the
-- ReadRealKickRemaining/GetKickState decision itself reading wrong. Plain
-- string keys only (unit tokens), never a Blizzard/oUF frame field.
local lastWantOverride = {}

local function GetSpellBaseDuration(spellID)
	if not spellID then return nil end
	if C_Spell and C_Spell.GetSpellInfo then -- luacheck: ignore 113
		local ok, info = pcall(C_Spell.GetSpellInfo, spellID) -- luacheck: ignore 113
		if ok and info then
			local ok2, dur = pcall(function()
				if info.castTime and info.castTime > 0 then return info.castTime / 1000 end
			end)
			if ok2 and dur then return dur end
		end
	end
	if GetSpellInfo then -- luacheck: ignore 113
		local ok, _, _, _, ct = pcall(GetSpellInfo, spellID) -- luacheck: ignore 113
		if ok and ct then
			local ok2, dur = pcall(function()
				if ct > 0 then return ct / 1000 end
			end)
			if ok2 and dur then return dur end
		end
	end
	return nil
end

-- castInterruptible is set to false on cast start, then flipped to true by
-- UNIT_SPELLCAST_INTERRUPTIBLE (fires in the same event batch as UNIT_SPELLCAST_START
-- for interruptible casts).  No UnitCastingInfo call needed — its notInterruptible
-- return is a secret boolean in 12.x and cannot safely be evaluated in Lua.
local function RecordCastStart(unit, spellID, isChannel)
	local dur = GetSpellBaseDuration(spellID)
	local now = GetTime() -- luacheck: ignore 113
	castActive[unit] = true
	castStartSec[unit] = now
	castEndSec[unit] = dur and (now + dur) or nil
	castIsChannel[unit] = isChannel
	-- interruptibility is NOT set here; the event handler sets it so UF hooks
	-- calling RecordCastStart cannot accidentally overwrite the event-driven value.
end

local function RecordCastEnd(unit)
	castActive[unit] = false
	castStartSec[unit] = nil
	castEndSec[unit] = nil
	castIsChannel[unit] = nil
	castInterruptible[unit] = nil
end

-- Returns (isChannel, startSec, endSec) — all plain numbers.
-- startSec == nil means no active cast.  endSec == nil means duration unknown.
local function GetCastInfo(unit)
	if not castActive[unit] then return nil, nil, nil end
	local endSec = castEndSec[unit]
	local now = GetTime() -- luacheck: ignore 113
	if endSec and now >= endSec then
		castActive[unit] = false
		return nil, nil, nil
	end
	return castIsChannel[unit], castStartSec[unit] or now, endSec
end

----------------------------------------------------------------
-- Event-based kick CD tracking (plain GetTime() only).
----------------------------------------------------------------
local KICK_SPELLS = {
	DEATHKNIGHT = { 47528 },
	DEMONHUNTER = { 183752 },
	DRUID = { 38675, 78675, 106839 },
	EVOKER = { 351338 },
	HUNTER = { 187707, 147362 },
	MAGE = { 2139 },
	MONK = { 116705 },
	PALADIN = { 96231 },
	PRIEST = { 15487 },
	ROGUE = { 1766 },
	SHAMAN = { 57994 },
	WARLOCK = { 19647, 89766, 119910, 132409 },
	WARRIOR = { 6552 },
}

local KICK_SPELL_SET = {}
for _, ids in pairs(KICK_SPELLS) do
	for _, id in ipairs(ids) do
		KICK_SPELL_SET[id] = true
	end
end

-- Approximate base CDs (without haste) — used only for event-based color decision.
local KICK_BASE_CD = {
	[47528] = 15,
	[183752] = 15,
	[38675] = 15,
	[78675] = 15,
	[106839] = 15,
	[351338] = 40,
	[187707] = 15,
	[147362] = 24,
	[2139] = 24,
	[116705] = 15,
	[96231] = 15,
	[15487] = 45,
	[1766] = 15,
	[57994] = 12,
	[19647] = 24,
	[89766] = 24,
	[119910] = 24,
	[132409] = 24,
	[6552] = 15,
}

local activeKickSpell
local kickCooldownEndTime = 0 -- 0 = ready; GetTime()+baseCD when kick is cast (FALLBACK only)

-- Primary source of truth for the colour decision: the player's OWN interrupt
-- cooldown read as PLAIN numbers.  Unlike the enemy-side duration objects, the
-- player's own C_Spell.GetSpellCooldown() returns plain startTime/duration, so it
-- can be compared in Lua — and it already reflects spec/talent CD reductions
-- (e.g. Evoker's Imposing Presence cutting Quell 40s -> 20s), which the static
-- KICK_BASE_CD table cannot.  Guarded so that if a build ever marks these secret
-- we fall back to the event-tracked estimate instead of throwing.
--
-- Returns kick remaining in seconds (0 = ready), or nil when unavailable/secret.
local function ReadRealKickRemaining()
	if not activeKickSpell then return nil end
	if not (C_Spell and C_Spell.GetSpellCooldown) then return nil end -- luacheck: ignore 113
	local ok, info = pcall(C_Spell.GetSpellCooldown, activeKickSpell) -- luacheck: ignore 113
	if not ok or type(info) ~= "table" then return nil end
	local startTime, duration = info.startTime, info.duration
	if type(startTime) ~= "number" or type(duration) ~= "number" then return nil end
	if issecretvalue(startTime) or issecretvalue(duration) then return nil end -- luacheck: ignore 113
	-- duration 0 = ready.  Interrupts are off-GCD, but if an on-GCD one ever slips
	-- through, a <=1.6s "cooldown" is just GCD bleed, not the real interrupt CD.
	if duration <= 1.6 then return 0 end
	local remaining = (startTime + duration) - GetTime() -- luacheck: ignore 113
	if remaining < 0 then remaining = 0 end
	return remaining
end

local function GetKickState()
	if not activeKickSpell then return nil, nil end

	-- Preferred: real, talent-adjusted cooldown (plain numbers).
	local realRem = ReadRealKickRemaining()
	if realRem ~= nil then
		if realRem <= 0 then return true, 0 end
		return false, realRem
	end

	-- Fallback: event-tracked estimate from KICK_BASE_CD.
	if kickCooldownEndTime == 0 then return true, 0 end
	local remaining = kickCooldownEndTime - GetTime() -- luacheck: ignore 113
	if remaining <= 0 then
		kickCooldownEndTime = 0
		return true, 0
	end
	return false, remaining
end

-- True when the player (or their active pet, for Warlock) actually knows this
-- interrupt.  Lets us pick the right spell per spec/talent/pet instead of always
-- assuming the first id listed for the class.
local function IsKickKnown(id)
	local API = VT.API
	return API.IsPlayerSpell(id) or API.IsSpellKnown(id) or API.IsSpellKnown(id, true) -- true = pet spellbook
end

local function RefreshKickAbility()
	local playerClass = UnitClassBase("player") -- luacheck: ignore 113
	local classKicks = KICK_SPELLS[playerClass]
	if not classKicks then
		activeKickSpell = nil
		return
	end
	-- Prefer the interrupt the player currently knows (spec/talent/pet aware).
	for _, id in ipairs(classKicks) do
		if IsKickKnown(id) then
			activeKickSpell = id
			return
		end
	end
	activeKickSpell = classKicks[1] -- fallback: first listed for the class
end

----------------------------------------------------------------
-- Duration-object helpers — used ONLY for SetValue calls (tick positioning).
-- :GetRemainingDuration() returns a secret number safe for Blizzard C fns
-- but throwing in Lua arithmetic/comparison.  Never compare these in Lua.
----------------------------------------------------------------
local function GetInterruptCD()
	if not activeKickSpell then return nil end
	if not (C_Spell and C_Spell.GetSpellCooldownDuration) then return nil end -- luacheck: ignore 113
	return C_Spell.GetSpellCooldownDuration(activeKickSpell) -- luacheck: ignore 113
end

local function GetCastDurObj(unit)
	if not UnitCastingDuration then return nil end -- luacheck: ignore 113
	if castIsChannel[unit] then
		local d = UnitEmpoweredChannelDuration and UnitEmpoweredChannelDuration(unit, true) -- luacheck: ignore 113
		if not d then d = UnitChannelDuration and UnitChannelDuration(unit) end -- luacheck: ignore 113
		return d
	else
		local d = UnitCastingDuration(unit) -- luacheck: ignore 113
		if not d then d = UnitChannelDuration and UnitChannelDuration(unit) end -- luacheck: ignore 113
		return d
	end
end

-- Secret notInterruptible boolean for the unit's current cast/channel.
-- CRITICAL: never use `and`/`or` on the result — a secret boolean throws the
-- instant Lua tests its truthiness (that bug made uninterruptible channels show
-- the ready-window fill).  We select the field with a PLAIN branch (castIsChannel
-- is our own plain flag) and hand the secret value straight to Blizzard's
-- EvaluateColorValueFromBoolean.
local function GetNotInterruptible(unit)
	local ni
	pcall(function()
		if castIsChannel[unit] then
			ni = select(7, UnitChannelInfo(unit)) -- luacheck: ignore 113
		else
			ni = select(8, UnitCastingInfo(unit)) -- luacheck: ignore 113
		end
	end)
	-- CONFIRMED in-game: EvaluateColorValueFromBoolean requires an ACTUAL boolean and
	-- throws on nil ("bad argument #1... Usage: ...(boolean, valueIfTrue, valueIfFalse)")
	-- - it does NOT treat nil like false the way a plain Lua `if` would. ni is nil
	-- whenever there's no active cast info at read time (pcall failed, or the unit
	-- simply has nothing casting). Do NOT fix this with `ni or false` - and/or on this
	-- secret value already caused a DIFFERENT bug once (see comment above). `== nil`
	-- is a safe existence check (never tests truthiness), unlike `or`.
	if ni == nil then ni = false end
	return ni
end

----------------------------------------------------------------
-- Castbar lookup
----------------------------------------------------------------
local UF_UNITS = { "target", "focus" }
local UF_NAMES = { target = "ElvUF_Target", focus = "ElvUF_Focus" }

local function GetCastbarForUnit(unit)
	local fname = UF_NAMES[unit]
	if fname then
		local uf = _G[fname] -- luacheck: ignore 113
		return uf and uf.Castbar
	end
	if C_NamePlate then -- luacheck: ignore 113
		local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit) -- luacheck: ignore 113
		if ok and plate and plate.unitFrame then return plate.unitFrame.Castbar end
	end
end

----------------------------------------------------------------
-- Per-castbar color: paint our own override, or repaint ElvUI's OWN true current
-- colour - recomputed FRESH via ElvUI's own public color functions every call,
-- never cached, never read back from the bar. See the top-of-file comment for why.
----------------------------------------------------------------
local function SetCastbarColor(castbar, r, g, b) castbar:SetStatusBarColor(r, g, b) end

-- Repaint ElvUI's own true current colour for this castbar/unit.
--
-- Nameplates: castbar:CheckInterrupt(unit) IS ElvUI's own NP.Castbar_CheckInterrupt,
-- unconditionally wired onto every nameplate castbar at construction (Nameplates/
-- Elements/Castbar.lua) - it reads NP.db.colors.castColor/castNoInterruptColor
-- fresh from self.notInterruptible every call. We also hook this exact function
-- below (to re-run our own UpdateCastbar whenever ElvUI repaints); _vtApplyingNative
-- guards against that hook re-entering here, which would otherwise be infinite
-- recursion (our call -> ElvUI's function -> our hook -> our call -> ...).
--
-- Target/Focus unit frames: UF.GetInterruptColor(castbar, db, unit) is ElvUI's own
-- pure getter (Elements/Castbar.lua) - reads ElvUF.colors.castColor/castNoInterrupt,
-- or a custom/class-color/reaction-color override, fresh every call. It returns
-- r,g,b for us to paint; it never paints anything itself, so no recursion risk here.
local function ClearCastbarColor(castbar, unit)
	if castbar.CheckInterrupt then
		castbar._vtApplyingNative = true
		local ok, err = pcall(castbar.CheckInterrupt, castbar, unit)
		castbar._vtApplyingNative = false
		-- CONFIRMED near-miss (2026-08-25 review): this pcall's result used to be
		-- discarded entirely. If CheckInterrupt ever throws, the repaint silently
		-- never happens and the bar is left stuck on whatever was painted before -
		-- e.g. stuck on our own kickDown color even after the kick comes back off
		-- cooldown, matching a reported "stays fully pink" symptom. Report it
		-- instead of hiding it, same as every other pcall in this file.
		if not ok then ReportCastColorsError(err) end
		return
	end

	local fname = UF_NAMES[unit]
	local frame = fname and _G[fname] -- luacheck: ignore 113
	local db = frame and frame.db
	if db and UF and UF.GetInterruptColor then
		local ok, r, g, b = pcall(UF.GetInterruptColor, castbar, db, unit)
		if ok and r then castbar:SetStatusBarColor(r, g, b) end
	end
end

----------------------------------------------------------------
-- Kick tick + ready-window fill.
-- Tick position comes from duration-object SetValue only — no Lua comparison.
-- The fill self-hides via geometry when kick won't be ready in time.
----------------------------------------------------------------
local function DisableSnap(tex)
	if tex and tex.SetSnapToPixelGrid then
		tex:SetSnapToPixelGrid(false)
		tex:SetTexelSnappingBias(0)
	end
end

-- PERF (2026-09-10): used to be declared as `local function RefreshSilentBar`
-- INSIDE UpdateTickPosition, allocating a new closure every time any unit is
-- actively casting (called from the 0.2s TickBody ticker below, for every
-- active castbar). It captures nothing from that scope besides DisableSnap
-- (already a module-level upvalue either way), so hoisting it here makes it a
-- one-time allocation instead of a per-call one.
-- SetFillStyle remints the texture, resetting snap and alpha. Re-apply both.
local function RefreshSilentBar(bar)
	local tex = bar:GetStatusBarTexture()
	DisableSnap(tex)
	tex:SetAlpha(0)
end

local function EnsureTickFrames(castbar)
	if castbar.vtKickTick then return end

	-- Clip frame: all kick elements live inside this so the tick can never render
	-- past the bar's right edge when kick won't be ready in time.
	local clipFrame = CreateFrame("Frame", nil, castbar) -- luacheck: ignore 113
	clipFrame:SetAllPoints(castbar)
	clipFrame:SetClipsChildren(true)
	castbar.vtKickClipFrame = clipFrame

	-- Silent StatusBars: texture invisible (alpha=0), frame hidden.
	-- Hidden frames still participate in layout, so their texture edges are valid
	-- anchor targets. Frame alpha would suppress layout; texture alpha does not.
	local function MakeSilentBar(parent)
		local bar = CreateFrame("StatusBar", nil, parent)
		bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
		bar:GetStatusBarTexture():SetAlpha(0)
		DisableSnap(bar:GetStatusBarTexture())
		bar:SetMinMaxValues(0, 1)
		bar:SetValue(0)
		bar:Hide()
		return bar
	end

	local positioner = MakeSilentBar(clipFrame)
	positioner:SetPoint("TOPLEFT", castbar, "TOPLEFT", 0, 0)
	positioner:SetPoint("BOTTOMLEFT", castbar, "BOTTOMLEFT", 0, 0)
	castbar.vtKickPositioner = positioner

	local marker = MakeSilentBar(clipFrame)
	marker:SetPoint("TOP", castbar, "TOP", 0, 0)
	marker:SetPoint("BOTTOM", castbar, "BOTTOM", 0, 0)
	castbar.vtKickMarker = marker

	-- Tick: child of marker so it inherits clip through the frame hierarchy.
	-- Anchors re-applied per cast in UpdateTickPosition (direction flips for channels).
	local tick = marker:CreateTexture(nil, "OVERLAY", nil, 3)
	tick:SetColorTexture(1, 1, 1, 1)
	tick:SetWidth(2)
	tick:SetPoint("TOP", marker, "TOP", 0, 0)
	tick:SetPoint("BOTTOM", marker, "BOTTOM", 0, 0)
	tick:SetPoint("LEFT", marker:GetStatusBarTexture(), "RIGHT")
	tick:Hide()
	castbar.vtKickTick = tick

	-- Fill: the "kick available" window from marker texture edge to bar edge.
	-- ARTWORK 1: above the StatusBar fill, below OVERLAY text/spark.
	-- Collapses to zero width via geometry when kick won't be ready in time.
	-- Alpha controlled by EvaluateColorValueFromBoolean — never SetShown for state.
	local fill = castbar:CreateTexture(nil, "ARTWORK", nil, 1)
	fill:SetColorTexture(1, 1, 1, 1)
	fill:SetAlpha(0)
	fill:Hide()
	castbar.vtKickReadyFill = fill
end

local function HideTickOnCastbar(castbar)
	if not castbar.vtKickTick then return end
	castbar.vtKickTick:Hide()
	if castbar.vtKickReadyFill then castbar.vtKickReadyFill:Hide() end
	if castbar.vtKickPositioner then castbar.vtKickPositioner:Hide() end
	if castbar.vtKickMarker then castbar.vtKickMarker:Hide() end
end

-- castDur / icd are duration objects — values passed only to Blizzard C fns.
-- ni (optional) = the secret notInterruptible bool, passed in by UpdateCastbar so
-- it is only fetched once per update.
local function UpdateTickPosition(castbar, unit, castDur, icd, ni)
	local db = GetDB()
	local ktdb = db and db.kickTick
	local rfdb = db and db.kickReadyFill

	local tickOn = ktdb and ktdb.enable
	local fillOn = rfdb and rfdb.enable

	if not (tickOn or fillOn) then
		HideTickOnCastbar(castbar)
		return
	end

	local barW = castbar:GetWidth()
	if barW <= 0 then
		HideTickOnCastbar(castbar)
		return
	end

	EnsureTickFrames(castbar)

	local positioner = castbar.vtKickPositioner
	local marker = castbar.vtKickMarker
	local tick = castbar.vtKickTick
	local fill = castbar.vtKickReadyFill

	if tickOn and ktdb then
		tick:SetColorTexture(ktdb.r or 1.0, ktdb.g or 0.8, ktdb.b or 0.0, 1)
		tick:SetWidth(ktdb.width or 2)
	end
	if fillOn and rfdb then
		fill:SetVertexColor(rfdb.r or 0.318, rfdb.g or 0.820, rfdb.b or 0.357, 1)
	end

	-- Feed secret duration values into Blizzard C fns only — no Lua comparison.
	local totalDur = castDur:GetTotalDuration()
	local elapsed = castDur:GetElapsedDuration()
	local kickRem = icd:GetRemainingDuration()

	positioner:SetWidth(barW)
	marker:SetWidth(barW)
	positioner:SetMinMaxValues(0, totalDur)
	marker:SetMinMaxValues(0, totalDur)

	if castIsChannel[unit] then
		if Enum and Enum.StatusBarFillStyle then -- luacheck: ignore 113
			pcall(positioner.SetFillStyle, positioner, Enum.StatusBarFillStyle.Reverse)
			pcall(marker.SetFillStyle, marker, Enum.StatusBarFillStyle.Reverse)
		end
		RefreshSilentBar(positioner)
		RefreshSilentBar(marker)

		positioner:SetValue(elapsed)
		marker:SetValue(kickRem)

		marker:ClearAllPoints()
		marker:SetPoint("RIGHT", positioner:GetStatusBarTexture(), "LEFT")
		marker:SetPoint("TOP", castbar, "TOP", 0, 0)
		marker:SetPoint("BOTTOM", castbar, "BOTTOM", 0, 0)
		tick:ClearAllPoints()
		tick:SetPoint("TOP", marker, "TOP", 0, 0)
		tick:SetPoint("BOTTOM", marker, "BOTTOM", 0, 0)
		tick:SetPoint("RIGHT", marker:GetStatusBarTexture(), "LEFT")
		fill:ClearAllPoints()
		fill:SetPoint("TOP", castbar, "TOP", 0, 0)
		fill:SetPoint("BOTTOM", castbar, "BOTTOM", 0, 0)
		fill:SetPoint("LEFT", castbar, "LEFT", 0, 0)
		fill:SetPoint("RIGHT", marker:GetStatusBarTexture(), "LEFT")
	else
		if Enum and Enum.StatusBarFillStyle then -- luacheck: ignore 113
			pcall(positioner.SetFillStyle, positioner, Enum.StatusBarFillStyle.Standard)
			pcall(marker.SetFillStyle, marker, Enum.StatusBarFillStyle.Standard)
		end
		RefreshSilentBar(positioner)
		RefreshSilentBar(marker)

		positioner:SetValue(elapsed)
		marker:SetValue(kickRem)

		marker:ClearAllPoints()
		marker:SetPoint("LEFT", positioner:GetStatusBarTexture(), "RIGHT")
		marker:SetPoint("TOP", castbar, "TOP", 0, 0)
		marker:SetPoint("BOTTOM", castbar, "BOTTOM", 0, 0)
		tick:ClearAllPoints()
		tick:SetPoint("TOP", marker, "TOP", 0, 0)
		tick:SetPoint("BOTTOM", marker, "BOTTOM", 0, 0)
		tick:SetPoint("LEFT", marker:GetStatusBarTexture(), "RIGHT")
		fill:ClearAllPoints()
		fill:SetPoint("TOP", castbar, "TOP", 0, 0)
		fill:SetPoint("BOTTOM", castbar, "BOTTOM", 0, 0)
		fill:SetPoint("LEFT", marker:GetStatusBarTexture(), "RIGHT")
		fill:SetPoint("RIGHT", castbar, "RIGHT", 0, 0)
	end

	positioner:Show()
	marker:Show()

	-- Visibility alpha: show only when kick is on CD AND cast is interruptible.
	-- Both are secret booleans; chain EvaluateColorValueFromBoolean so no Lua
	-- comparison of secret values is needed.
	local visAlpha = 0
	if C_CurveUtil and C_CurveUtil.EvaluateColorValueFromBoolean and icd.IsZero then
		if ni == nil then ni = GetNotInterruptible(unit) end
		-- interruptible secret num: 0 when notInterruptible=true, 1 when false/nil
		local interruptible = C_CurveUtil.EvaluateColorValueFromBoolean(ni, 0, 1)
		-- visAlpha: 0 when kick is ready (off CD), interruptible when kick is on CD
		visAlpha = C_CurveUtil.EvaluateColorValueFromBoolean(icd:IsZero(), 0, interruptible)
	end

	tick:SetShown(tickOn)
	fill:SetShown(fillOn)
	tick:SetAlpha(visAlpha)
	fill:SetAlpha(visAlpha)
end

----------------------------------------------------------------
-- Core update.
-- Colour + tick both derive from the secret interrupt-cooldown duration object
-- via EvaluateColorValueFromBoolean / SetValue — no Lua comparison of secret values.
----------------------------------------------------------------
local function UpdateCastbar(castbar, unit)
	local db = GetDB()
	if not db or not db.enable then
		ClearCastbarColor(castbar, unit)
		HideTickOnCastbar(castbar)
		return
	end

	-- false = UNIT_SPELLCAST_NOT_INTERRUPTIBLE fired → definitely not interruptible.
	-- nil  = event not yet received → assume interruptible (optimistic).
	-- true = UNIT_SPELLCAST_INTERRUPTIBLE confirmed.
	if castInterruptible[unit] == false then
		ClearCastbarColor(castbar, unit)
		HideTickOnCastbar(castbar)
		return
	end

	-- Cast must be active (plain event/timestamp tracking — no secret values).
	local _, startSec, endSec = GetCastInfo(unit)
	if not startSec then
		ClearCastbarColor(castbar, unit)
		HideTickOnCastbar(castbar)
		return
	end

	local castRem = endSec and (endSec - GetTime()) or nil -- luacheck: ignore 113
	if castRem and castRem <= 0 then
		ClearCastbarColor(castbar, unit)
		HideTickOnCastbar(castbar)
		return
	end

	-- No tracked interrupt for this class/spec → leave the bar's colour alone.
	if not activeKickSpell then
		ClearCastbarColor(castbar, unit)
		HideTickOnCastbar(castbar)
		return
	end

	local icd = GetInterruptCD()
	local castDur = GetCastDurObj(unit)
	local ev = C_CurveUtil and C_CurveUtil.EvaluateColorValueFromBoolean -- luacheck: ignore 113

	if icd and icd.IsZero and ev then
		-- The player's own interrupt cooldown is a
		-- secret value in 12.x, so it cannot be compared in Lua (that is why the old
		-- event-based path fell back to a hardcoded CD and left the bar pink after a
		-- talent-shortened kick — e.g. Quell 40->20 — was already back up).
		-- The override DECISION below uses only already-plain sources
		-- (ReadRealKickRemaining / GetKickState); icd/ni stay secret and are only
		-- ever fed to Blizzard C fns (UpdateTickPosition's Evaluate.../SetValue/
		-- SetAlpha calls) for the tick/fill geometry, never compared in Lua.
		local ni = GetNotInterruptible(unit)

		-- Override ONLY when on-CD AND interruptible; otherwise defer to ElvUI's own
		-- colour entirely. This used to always call SetCastbarColor (even to just
		-- "re-paint" the base colour), which permanently latched _vtHasOverride=true -
		-- once that happened, the SetStatusBarColor hook below silently swallowed
		-- EVERY subsequent call, including ElvUI's own legitimate colour updates, so
		-- _vtBase could never refresh again and stayed stuck on whatever stale colour
		-- (e.g. ElvUI's brief post-interrupt tint) it last captured - confirmed
		-- in-game as a dark grey that didn't match any configured colour.
		--
		-- CONFIRMED BROKEN in-game: comparing ev(...)'s result with `> 0.5` in Lua
		-- (`local wantOverride = ev(zero, 0, ev(ni, 0, 1)) > 0.5`) still threw despite
		-- the documented "returns plain float" - every existing use of this pattern in
		-- the file only ever FEEDS the result to a Blizzard C fn (SetAlpha), never
		-- compares it in Lua, and that turned out to be the load-bearing distinction.
		-- The error was swallowed silently by TickBody's fire-and-forget pcall (no
		-- print), so the override just never applied - and it cascaded taint into
		-- unrelated Blizzard code (Blizzard_MawBuffs, ObjectiveTracker) every 0.2s tick,
		-- same failure mode as the DetachedDebuffs secret-table-key bug. Use the file's
		-- own already-proven-plain kick helpers instead (ReadRealKickRemaining /
		-- GetKickState, both explicitly issecretvalue-guarded) - no secret value is
		-- ever compared, not even indirectly through a "plain" chained return.
		local realRem = ReadRealKickRemaining()
		local kickReadyPlain
		if realRem ~= nil then
			kickReadyPlain = realRem <= 0
		else
			local ready = GetKickState()
			kickReadyPlain = (ready == nil) or ready
		end
		-- castInterruptible[unit] == false already returned above, so the cast is
		-- known-or-assumed interruptible here - no secret ni compare needed for the
		-- branch decision (ni is still fetched below for UpdateTickPosition's geometry).
		local wantOverride = not kickReadyPlain
		lastWantOverride[unit] = wantOverride
		if wantOverride then
			SetCastbarColor(castbar, db.kickDownR or 0.8, db.kickDownG or 0.1, db.kickDownB or 0.1)
		else
			ClearCastbarColor(castbar, unit)
		end

		if castDur then
			UpdateTickPosition(castbar, unit, castDur, icd, ni)
		else
			HideTickOnCastbar(castbar)
		end
	else
		-- Fallback (cooldown object API unavailable): best-effort plain decision
		-- using event tracking + KICK_BASE_CD.  No tick/fill without the object.
		local kickReady = GetKickState()
		if kickReady == nil or kickReady then
			ClearCastbarColor(castbar, unit)
		else
			SetCastbarColor(castbar, db.kickDownR or 0.8, db.kickDownG or 0.1, db.kickDownB or 0.1)
		end
		HideTickOnCastbar(castbar)
	end
end

local function ResetCastbar(castbar, unit)
	if not castbar then return end
	ClearCastbarColor(castbar, unit)
	HideTickOnCastbar(castbar)
end

local function ResetCastbarForUnit(unit)
	RecordCastEnd(unit)
	ResetCastbar(GetCastbarForUnit(unit), unit)
end

----------------------------------------------------------------
-- Active plate tracking + 0.2 s ticker
----------------------------------------------------------------
local activePlateUnits = {}
local castColorTicker

local function StopTicker()
	if castColorTicker then
		castColorTicker:Cancel()
		castColorTicker = nil
	end
end

-- PERF (2026-09-10): TickBody used to build a fresh closure (capturing `unit`)
-- for EVERY unit on EVERY 0.2s tick - during a busy pull with 5-10 active
-- castbars that's 25-50 closure allocations/sec. Hoisted to a named function
-- taking `unit` as a plain argument, called via pcall(TickUnit, unit) instead
-- of pcall(function() ... end) - identical behavior (pcall accepts a function
-- plus its arguments directly), zero per-call allocation.
local function TickUnit(unit)
	local cb = GetCastbarForUnit(unit)
	if cb then UpdateCastbar(cb, unit) end
end

local function TickBody()
	if not IsEnabled() then
		StopTicker()
		return
	end
	for unit in pairs(activePlateUnits) do
		local ok, err = pcall(TickUnit, unit)
		if not ok then ReportCastColorsError(err) end
	end
	for _, unit in ipairs(UF_UNITS) do
		local ok, err = pcall(TickUnit, unit)
		if not ok then ReportCastColorsError(err) end
	end
end

local function StartTickerIfNeeded()
	if castColorTicker then return end
	if not IsEnabled() then return end
	castColorTicker = C_Timer.NewTicker(0.2, TickBody)
end

----------------------------------------------------------------
-- Event handler
----------------------------------------------------------------
-- Castbars are only ever painted for target, focus and nameplates, but the cast
-- events below fire for every unit in range (a whole raid, boss units, ...) and each
-- one used to cost a pcall'd C_NamePlate lookup that throws for party/raid/boss tokens.
local PAINTED_CAST_EVENTS = {
	UNIT_SPELLCAST_START = true,
	UNIT_SPELLCAST_CHANNEL_START = true,
	UNIT_SPELLCAST_INTERRUPTIBLE = true,
	UNIT_SPELLCAST_NOT_INTERRUPTIBLE = true,
	UNIT_SPELLCAST_STOP = true,
	UNIT_SPELLCAST_INTERRUPTED = true,
	UNIT_SPELLCAST_CHANNEL_STOP = true,
}
local PAINTED_CAST_UNITS = { target = true, focus = true }
for i = 1, 60 do
	PAINTED_CAST_UNITS["nameplate" .. i] = true
end

local function OnEventBody(event, unit, ...)
	if not IsEnabled() then return end
	if
		PAINTED_CAST_EVENTS[event]
		and (unit == nil or issecretvalue(unit) or not PAINTED_CAST_UNITS[unit])
	then
		return
	end
	if event == "PLAYER_LOGIN" then
		kickCooldownEndTime = 0
		RefreshKickAbility()
		StartTickerIfNeeded()
	elseif
		event == "PLAYER_ENTERING_WORLD"
		or event == "PLAYER_SPECIALIZATION_CHANGED"
		or event == "ACTIVE_TALENT_GROUP_CHANGED"
		or event == "TRAIT_CONFIG_UPDATED"
		or event == "UNIT_PET"
	then
		-- Spec / talent / pet changes can swap which interrupt the player has
		-- (Balance -> Solar Beam, BM -> Counter Shot, Warlock pet swaps, etc.).
		RefreshKickAbility()
	elseif event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_FOCUS_CHANGED" then
		StartTickerIfNeeded()
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		activePlateUnits[unit] = true
		StartTickerIfNeeded()
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		activePlateUnits[unit] = nil
		-- Not strictly load-bearing since the color-application rewrite (nothing
		-- is cached on the castbar anymore, so a pooled frame reused for a new
		-- enemy always repaints fresh for THAT enemy regardless of what this
		-- unit's cast bar last showed) - kept as an immediate visual reset for
		-- the outgoing unit rather than waiting for the next tick/event.
		local ok, err = pcall(ResetCastbarForUnit, unit)
		if not ok then ReportCastColorsError(err) end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		if unit == "player" then
			local _, spellID = ...
			if spellID and KICK_SPELL_SET[spellID] then
				activeKickSpell = spellID
				kickCooldownEndTime = GetTime() + (KICK_BASE_CD[spellID] or 15) -- luacheck: ignore 113
			end
		end
	elseif event == "UNIT_SPELLCAST_START" then
		local _, spellID = ...
		RecordCastStart(unit, spellID, false)
		-- castInterruptible[unit] intentionally NOT reset here.
		-- nil = unknown (assume interruptible until NOT_INTERRUPTIBLE fires).
		local ok, err = pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then UpdateCastbar(cb, unit) end
		end)
		if not ok then ReportCastColorsError(err) end
	elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
		local _, spellID = ...
		RecordCastStart(unit, spellID, true)
		local ok, err = pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then UpdateCastbar(cb, unit) end
		end)
		if not ok then ReportCastColorsError(err) end
	elseif event == "UNIT_SPELLCAST_INTERRUPTIBLE" then
		castInterruptible[unit] = true
		local ok, err = pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then UpdateCastbar(cb, unit) end
		end)
		if not ok then ReportCastColorsError(err) end
	elseif event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
		castInterruptible[unit] = false
		local ok, err = pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then ResetCastbar(cb, unit) end
		end)
		if not ok then ReportCastColorsError(err) end
	elseif
		event == "UNIT_SPELLCAST_STOP"
		or event == "UNIT_SPELLCAST_INTERRUPTED"
		or event == "UNIT_SPELLCAST_CHANNEL_STOP"
	then
		local ok, err = pcall(ResetCastbarForUnit, unit)
		if not ok then ReportCastColorsError(err) end
	elseif event == "SPELL_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_USABLE" then
		for u in pairs(activePlateUnits) do
			local ok, err = pcall(function()
				local cb = GetCastbarForUnit(u)
				if cb then UpdateCastbar(cb, u) end
			end)
			if not ok then ReportCastColorsError(err) end
		end
		for _, u in ipairs(UF_UNITS) do
			local ok, err = pcall(function()
				local cb = GetCastbarForUnit(u)
				if cb then UpdateCastbar(cb, u) end
			end)
			if not ok then ReportCastColorsError(err) end
		end
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
-- One-time cleanup of dead keys from an older, since-rewritten version of this module
-- (separate "unitframes"/"nameplates" sub-tables with noKick*/kickReady* colors, plus
-- a kickComing* 3-color-state design and an even older kickIndicator table). None of
-- these are read by any current code path; CopyDefaults only ever ADDS missing keys,
-- so nothing ever removed them. Harmless to leave, but confusing to find while
-- debugging - wipe them if still present.
local function CleanupLegacyKeys()
	local db = GetDB()
	if not db then return end
	db.unitframes = nil
	db.nameplates = nil
	db.kickIndicator = nil
	db.kickComingR, db.kickComingG, db.kickComingB = nil, nil, nil
end

-- Print the castbar's actual rendered colour, for checking a "wrong colour"
-- report against live data. No more base/hasOverride to report since the
-- color-application rewrite - nothing is ever cached on the castbar anymore,
-- so "actual" IS the whole story now (compare it against the configured Kick
-- Down color and ElvUI's own castColor/castNoInterruptColor, printed below).
local function DumpCastbarColorState(label, castbar, unit)
	if not castbar then
		E:Print("  " .. label .. ": no castbar")
		return
	end
	local actR, actG, actB, actA = castbar:GetStatusBarColor()
	local lwo = unit and lastWantOverride[unit]
	local lwoStr = lwo == nil and "n/a" or tostring(lwo)
	E:Print(
		string.format(
			"  %s: actual=%.2f,%.2f,%.2f,%.2f lastWantOverride=%s",
			label,
			actR or -1,
			actG or -1,
			actB or -1,
			actA or -1,
			lwoStr
		)
	)
end

-- Reachable only from the options panel's "Print State" button (2026-09-17:
-- the standalone /vtcastcolors slash command was removed per direct user
-- request - see Core.lua's "Real-feature quick-access slash commands"
-- comment - a click-through-the-UI action is fine, a command to memorize
-- isn't).
local function PrintDebugState()
	local kickName = activeKickSpell
		and C_Spell
		and C_Spell.GetSpellName
		and C_Spell.GetSpellName(activeKickSpell) -- luacheck: ignore 113
	local kick = activeKickSpell
			and (tostring(activeKickSpell) .. (kickName and (" (" .. kickName .. ")") or ""))
		or "nil"
	local realRem = ReadRealKickRemaining()
	local ready, rem = GetKickState()
	local cd
	if ready == nil then
		cd = "n/a"
	elseif ready then
		cd = "ready"
	else
		cd = string.format("%.1fs", rem or 0)
	end
	cd = cd .. (realRem ~= nil and " [live]" or " [fallback]")
	local ticker = castColorTicker and "running" or "stopped"
	local db = GetDB()
	if db then
		E:Print(
			string.format(
				"  our Kick Down color: %.2f,%.2f,%.2f",
				db.kickDownR or -1,
				db.kickDownG or -1,
				db.kickDownB or -1
			)
		)
	end
	local cb = GetCastbarForUnit("target")
	local tCast = castActive["target"]
			and string.format("%.1fs rem", (castEndSec["target"] or 0) - GetTime()) -- luacheck: ignore 113
		or "none"
	E:Print(
		"CastColors: kick="
			.. kick
			.. " cd="
			.. cd
			.. " ticker="
			.. ticker
			.. " targetCB="
			.. tostring(cb ~= nil)
			.. " targetCast="
			.. tCast
	)

	DumpCastbarColorState("target UF", GetCastbarForUnit("target"), "target")
	DumpCastbarColorState("focus UF", GetCastbarForUnit("focus"), "focus")
	for u in pairs(activePlateUnits) do
		DumpCastbarColorState("plate:" .. tostring(u), GetCastbarForUnit(u), u)
	end
	local NP_mod = E:GetModule("NamePlates", true)
	if NP_mod and NP_mod.db and NP_mod.db.colors then
		local cc = NP_mod.db.colors.castColor
		local nic = NP_mod.db.colors.castNoInterruptColor
		if cc then
			E:Print(
				string.format(
					"  ElvUI castColor (interruptible): %.2f,%.2f,%.2f",
					cc.r or -1,
					cc.g or -1,
					cc.b or -1
				)
			)
		end
		if nic then
			E:Print(
				string.format(
					"  ElvUI castNoInterruptColor: %.2f,%.2f,%.2f",
					nic.r or -1,
					nic.g or -1,
					nic.b or -1
				)
			)
		end
	end
end

VT:RegisterSubModule({
	init = function()
		CleanupLegacyKeys()

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_LOGIN")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
		ef:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
		pcall(ef.RegisterEvent, ef, "TRAIT_CONFIG_UPDATED")
		ef:RegisterEvent("UNIT_PET")
		ef:RegisterEvent("PLAYER_TARGET_CHANGED")
		ef:RegisterEvent("PLAYER_FOCUS_CHANGED")
		ef:RegisterEvent("NAME_PLATE_UNIT_ADDED")
		ef:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
		ef:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
		ef:RegisterEvent("UNIT_SPELLCAST_START")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
		ef:RegisterEvent("UNIT_SPELLCAST_INTERRUPTIBLE")
		ef:RegisterEvent("UNIT_SPELLCAST_NOT_INTERRUPTIBLE")
		ef:RegisterEvent("UNIT_SPELLCAST_STOP")
		ef:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
		ef:RegisterEvent("SPELL_UPDATE_COOLDOWN")
		ef:RegisterEvent("SPELL_UPDATE_USABLE")

		ef:SetScript("OnEvent", function(_, event, ...)
			local ok, err = pcall(OnEventBody, event, ...)
			-- Routed through the same always-visible, rate-limited reporter as
			-- every other error in this file (not VT:DebugPrint) - this exact
			-- gap (a real throw invisible to anyone not already in Debug Mode)
			-- was already found and fixed once for ReportCastColorsError's own
			-- call sites above; this dispatcher-level catch had been missed.
			if not ok then ReportCastColorsError(err) end
		end)

		local UF_mod = E:GetModule("UnitFrames")
		if UF_mod then
			local function HookUFMethod(name, fn)
				if type(UF_mod[name]) == "function" then hooksecurefunc(UF_mod, name, fn) end
			end
			-- These run inside ElvUI's own hooksecurefunc chain (same risk class as the
			-- Castbar_CheckInterrupt hook below and DetachedDebuffs' Auras_UpdateButton
			-- hook) - capture and report errors instead of silently discarding them.
			HookUFMethod("PostCastStart", function(castbar, unit)
				if not IsEnabled() then return end
				if unit ~= "target" and unit ~= "focus" then return end
				RecordCastStart(unit, nil, false)
				local ok, err = pcall(UpdateCastbar, castbar, unit)
				if not ok then ReportCastColorsError(err) end
			end)
			HookUFMethod("PostCastChannelStart", function(castbar, unit)
				if not IsEnabled() then return end
				if unit ~= "target" and unit ~= "focus" then return end
				RecordCastStart(unit, nil, true)
				local ok, err = pcall(UpdateCastbar, castbar, unit)
				if not ok then ReportCastColorsError(err) end
			end)
			HookUFMethod("PostCastStop", function(castbar, unit)
				if not IsEnabled() then return end
				if unit ~= "target" and unit ~= "focus" then return end
				RecordCastEnd(unit)
				local ok, err = pcall(ResetCastbar, castbar, unit)
				if not ok then ReportCastColorsError(err) end
			end)
		end

		local NP_mod = E:GetModule("NamePlates", true)
		if NP_mod and NP_mod.Castbar_CheckInterrupt then
			hooksecurefunc(NP_mod, "Castbar_CheckInterrupt", function(castbar, unit)
				if not IsEnabled() then return end
				-- ClearCastbarColor calls castbar:CheckInterrupt() itself (this exact
				-- hooked function) to repaint ElvUI's true color - without this guard
				-- that call would re-trigger this hook, calling UpdateCastbar again,
				-- which could call ClearCastbarColor again: infinite recursion.
				if castbar._vtApplyingNative then return end
				local ok, err = pcall(UpdateCastbar, castbar, unit)
				if not ok then ReportCastColorsError(err) end
			end)
		end
	end,

	options = function(args)
		local function isDisabled() return not IsEnabled() end
		local function tickDisabled()
			if not IsEnabled() then return true end
			local db = GetDB()
			return not (db and db.kickTick and db.kickTick.enable)
		end
		local function fillDisabled()
			if not IsEnabled() then return true end
			local db = GetDB()
			return not (db and db.kickReadyFill and db.kickReadyFill.enable)
		end

		args.castColors = {
			order = 40,
			type = "group",
			name = VT:TabIcon(
				"Cast Colors",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\CastBar.tga"
			),
			args = {
				header = { order = 0, type = "header", name = "Cast Colors" },
				desc = {
					order = 1,
					type = "description",
					name = "Colors enemy cast bars based on your kick cooldown state.\n"
						.. "Applies to enemy nameplates and Target / Focus unit frames.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function() return IsEnabled() and true or false end,
					set = function(_, v)
						local db = GetDB()
						if db then db.enable = v end
						if v then
							RefreshKickAbility()
							StartTickerIfNeeded()
						else
							StopTicker()
						end
					end,
				},

				colorSection = { order = 10, type = "header", name = "Bar Colors" },
				kickDownColor = {
					order = 11,
					type = "color",
					name = "Kick Down",
					desc = "Cast bar color when your kick is on cooldown.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.kickDownR) or 0.80,
							(db and db.kickDownG) or 0.10,
							(db and db.kickDownB) or 0.10
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						if db then
							db.kickDownR, db.kickDownG, db.kickDownB = r, g, b
						end
					end,
				},

				tickSection = { order = 20, type = "header", name = "Kick Tick" },
				tickDesc = {
					order = 21,
					type = "description",
					name = "A vertical line marking exactly when your kick comes off cooldown on the cast bar.\n",
				},
				tickEnable = {
					order = 22,
					type = "toggle",
					name = "Enable",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.kickTick and db.kickTick.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if db and db.kickTick then db.kickTick.enable = v end
					end,
				},
				tickColor = {
					order = 23,
					type = "color",
					name = "Tick Color",
					disabled = tickDisabled,
					get = function()
						local db = GetDB()
						local k = db and db.kickTick
						return (k and k.r) or 1.0, (k and k.g) or 0.8, (k and k.b) or 0.0
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local k = db and db.kickTick
						if k then
							k.r, k.g, k.b = r, g, b
						end
					end,
				},
				tickWidth = {
					order = 24,
					type = "range",
					name = "Tick Width",
					min = 1,
					max = 6,
					step = 1,
					disabled = tickDisabled,
					get = function()
						local db = GetDB()
						local k = db and db.kickTick
						return (k and k.width) or 2
					end,
					set = function(_, v)
						local db = GetDB()
						local k = db and db.kickTick
						if k then k.width = v end
					end,
				},

				fillSection = { order = 30, type = "header", name = "Ready Window Fill" },
				fillDesc = {
					order = 31,
					type = "description",
					name = "Highlights the portion of the cast bar during which your kick will be available — "
						.. "from when your interrupt comes off cooldown until the cast ends.\n",
				},
				fillEnable = {
					order = 32,
					type = "toggle",
					name = "Enable",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.kickReadyFill and db.kickReadyFill.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if db and db.kickReadyFill then db.kickReadyFill.enable = v end
					end,
				},
				fillColor = {
					order = 33,
					type = "color",
					name = "Fill Color",
					disabled = fillDisabled,
					get = function()
						local db = GetDB()
						local f = db and db.kickReadyFill
						return (f and f.r) or 0.318, (f and f.g) or 0.820, (f and f.b) or 0.357
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local f = db and db.kickReadyFill
						if f then
							f.r, f.g, f.b = r, g, b
						end
					end,
				},

				debugHeader = { order = 98, type = "header", name = "Debug" },
				debugState = {
					order = 99,
					type = "execute",
					name = "Print State",
					desc = "Print kick tracking state to chat.",
					func = PrintDebugState,
				},
			},
		}
	end,
})
