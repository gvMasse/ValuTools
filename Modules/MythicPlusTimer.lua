local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local LSM = E.Libs.LSM

-- Mythic+ Timer: one compact frame for the running key. Key level, dungeon, affixes, deaths, the
-- timer (colored by the chest you are on pace for), a bar with the +3/+2 marks and the time left for
-- each, one line per boss with the time it died, and the enemy forces bar with the time it was done.
-- No run history or comparison on purpose.
--
-- Data: C_ChallengeMode (active map / keystone / deaths / completion), GetWorldElapsedTime for the
-- timer, C_ScenarioInfo.GetCriteriaInfo for bosses and forces. None of these are secret (Blizzard's
-- API docs: the scenario calls only restrict SECRET ARGUMENTS for tainted callers, our arguments are
-- plain numbers). A criteria's `elapsed` is the time since it was completed, so a boss's kill time is
-- (timer now - elapsed) and survives a /reload mid-key. Enemy forces: quantityString holds the raw
-- count with a "%" suffix, totalQuantity the count needed.
-- Written from Blizzard's own ScenarioObjectiveTracker code and API docs.

local MOVER = "VTMythicPlusTimerMover"
local ICONS = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\"
local PAD = 4 -- border to content; set from db.padding on every render
local MAX_BOSSES = 8
local MAX_AFFIXES = 5
local TIMER_TYPE = Enum.WorldElapsedTimerTypes and Enum.WorldElapsedTimerTypes.ChallengeMode or 2
local PLUS3, PLUS2 = 0.6, 0.8 -- share of the time limit for +3 / +2
local BLOCKS = { "header", "timer", "deaths", "bar", "bosses", "forces" }
local BLOCK_NAMES = {
	header = "Key Info",
	timer = "Timer",
	deaths = "Deaths",
	bar = "Timer Bar / Chest Timers",
	bosses = "Bosses",
	forces = "Enemy Forces",
}
local ALIGN = { LEFT = "Left", CENTER = "Center", RIGHT = "Right" }

P.ValuTools.mplusTimer = {
	enable = false,
	hideTracker = true, -- Blizzard's objective tracker (it shows the same timer) while a key runs
	testMode = false,

	width = 260,
	font = "",
	fontSize = 12,
	fontOutline = "OUTLINE",
	timerFontSize = 22,
	texture = "ElvUI Norm",
	barHeight = 6,
	forcesHeight = 16,
	background = true,
	padding = 4, -- border to content
	blockGap = 3, -- between two blocks

	order = { "header", "timer", "deaths", "bar", "bosses", "forces" },
	titleAlign = "LEFT",
	affixSide = "RIGHT",
	timerAlign = "LEFT",
	deathsAlign = "RIGHT",
	chestPosition = "BELOW", -- BELOW / ABOVE: a row under / over the bar | INSIDE: in the bar, before each tick
	bossAlign = "LEFT",
	bossTimeAlign = "RIGHT", -- LEFT | RIGHT | INLINE ("name [time]")
	forcesPosition = "INSIDE", -- INSIDE the bar | BELOW / ABOVE: a row under / over it
	forcesAlign = "CENTER",

	showAffixes = true,
	showDeaths = true,
	showDeathIcon = true,
	chestMode = "ALL", -- ALL | RELEVANT (only the best chest still reachable)
	chestLabels = true,
	showPlus1 = false, -- in ALL mode, also the time left in the limit
	showChests = true,
	showHeader = true,
	showTimer = true,
	showBar = true,
	showBosses = true,
	showForces = true,
	showPull = true, -- overlay on the forces bar for the enemies you are fighting

	colors = {
		plus3 = { r = 0.35, g = 0.85, b = 1 },
		plus2 = { r = 0.3, g = 0.9, b = 0.35 },
		plus1 = { r = 1, g = 0.82, b = 0.1 },
		over = { r = 0.95, g = 0.25, b = 0.25 },
		done = { r = 0.3, g = 0.9, b = 0.35 },
		pending = { r = 1, g = 1, b = 1 },
		bar = { r = 0.3, g = 0.55, b = 0.9 },
		tick = { r = 1, g = 1, b = 1 },
		forces = { r = 0.75, g = 0.55, b = 0.95 },
		pull = { r = 1, g = 1, b = 1, a = 0.45 },
	},
}

local function DB() return E.db.ValuTools.mplusTimer end
local function Color(key) return DB().colors[key] end

local frame
local state = {
	active = false,
	timerID = nil,
	baseElapsed = 0, -- seconds from GetWorldElapsedTime at baseTime
	baseTime = 0,
	mapID = nil,
	timeLimit = 0,
	level = 0,
	affixes = nil,
	bossTimes = {},
	forcesTime = nil,
	last = nil, -- latest snapshot of the running key
	recap = nil, -- the finished key, shown until we leave the instance
	recapInstance = nil,
}
local trackerAlpha -- Blizzard objective tracker alpha before we hid it
local restyle = true -- fonts / backdrop need re-applying (settings changed)

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function FormatTime(seconds, tenths)
	if not seconds then return "" end
	local neg = seconds < 0
	seconds = math.abs(seconds)
	local m = math.floor(seconds / 60)
	local s = seconds - m * 60
	local text
	if tenths then
		text = ("%d:%04.1f"):format(m, s)
	else
		text = ("%d:%02d"):format(m, math.floor(s))
	end
	return neg and ("-" .. text) or text
end

local function Hex(c) return E:RGBToHex(c.r, c.g, c.b) end

local function Font(fs, size)
	if not restyle then return fs end
	local cfg = DB()
	fs:FontTemplate(
		cfg.font ~= "" and LSM:Fetch("font", cfg.font) or nil,
		size or cfg.fontSize,
		cfg.fontOutline
	)
	fs.vtStale = true
	return fs
end

local function Elapsed()
	if not state.timerID then return state.baseElapsed or 0 end
	return state.baseElapsed + (GetTime() - state.baseTime)
end

local function FindTimer()
	state.timerID = nil
	state.baseElapsed = 0
	state.baseTime = GetTime()
	local timers = { GetWorldElapsedTimers() }
	for _, id in ipairs(timers) do
		local _, elapsed, kind = GetWorldElapsedTime(id)
		if kind == TIMER_TYPE then
			state.timerID = id
			state.baseElapsed = elapsed or 0
			state.baseTime = GetTime()
			return
		end
	end
end

local function CompletionInfo()
	local ok, info = pcall(C_ChallengeMode.GetChallengeCompletionInfo)
	if ok and info and info.time and info.time > 0 then return info end
end

-- The completion info stays filled after a key until the next one; only trust it inside that dungeon.
local function CompletedHere()
	local info = CompletionInfo()
	if not info then return nil end
	local mapID = C_ChallengeMode.GetActiveChallengeMapID()
	if not (IsInInstance() and mapID and info.mapChallengeModeID == mapID) then return nil end
	return info
end

---------------------------------------------------------------------------
-- Blizzard objective tracker
---------------------------------------------------------------------------
-- Alpha only, never Show/Hide: the tracker is a container framework that desyncs when a frame of it
-- is shown/hidden from outside (see CLAUDE.md, BlizzardTweaks WQ popup history).
local function SetTrackerHidden(hide)
	local tracker = _G.ObjectiveTrackerFrame
	if not tracker then return end
	if hide then
		if trackerAlpha == nil then trackerAlpha = tracker:GetAlpha() end
		tracker:SetAlpha(0)
	elseif trackerAlpha ~= nil then
		tracker:SetAlpha(trackerAlpha)
		trackerAlpha = nil
	end
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local function NewText(parent, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	Font(fs)
	fs:SetJustifyH(justify or "LEFT")
	fs:SetWordWrap(false)
	return fs
end

local function NewBar(parent)
	local bar = CreateFrame("StatusBar", nil, parent)
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(0)
	bar.bg = bar:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	bar:CreateBackdrop("Transparent")
	bar.backdrop.ignoreFrameTemplates = true
	return bar
end

local function DeathTooltip(self)
	local count, lost = C_ChallengeMode.GetDeathCount()
	if DB().testMode and not state.active then
		count, lost = 3, 15
	elseif state.recap then
		count, lost = state.recap.deaths, state.recap.lost
	end
	if not count then return end
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
	GameTooltip:SetText((_G.CHALLENGE_MODE_DEATH_COUNT_TITLE or "%d Deaths"):format(count), 1, 1, 1)
	GameTooltip:AddLine(
		(_G.CHALLENGE_MODE_DEATH_COUNT_DESCRIPTION or "Time lost: %s"):format(
			SecondsToClock(lost or 0)
		),
		nil,
		nil,
		nil,
		true
	)
	GameTooltip:Show()
end

local function AffixTooltip(self)
	if not self.affixID then return end
	local name, desc = C_ChallengeMode.GetAffixInfo(self.affixID)
	if not name then return end
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
	GameTooltip:SetText(name, 1, 1, 1)
	if desc then GameTooltip:AddLine(desc, nil, nil, nil, true) end
	GameTooltip:Show()
end

local function CreateFrames()
	frame = CreateFrame("Frame", "VT_MythicPlusTimer", E.UIParent)
	frame:SetPoint("TOPRIGHT", E.UIParent, "TOPRIGHT", -250, -250)
	frame:SetSize(260, 200)
	frame:SetFrameStrata("LOW")
	frame:Hide()

	frame.title = NewText(frame)
	frame.affixes = {}
	for i = 1, MAX_AFFIXES do
		local b = CreateFrame("Frame", nil, frame)
		b.tex = b:CreateTexture(nil, "ARTWORK")
		b.tex:SetAllPoints()
		b.tex:SetTexCoord(unpack(E.TexCoords))
		b:CreateBackdrop()
		b.backdrop.ignoreFrameTemplates = true
		b:SetScript("OnEnter", AffixTooltip)
		b:SetScript("OnLeave", GameTooltip_Hide)
		b:Hide()
		frame.affixes[i] = b
	end

	frame.timer = NewText(frame)
	frame.deaths = CreateFrame("Frame", nil, frame)
	frame.deaths.text = NewText(frame.deaths, "RIGHT")
	frame.deaths.text:SetAllPoints()
	frame.deaths:SetScript("OnEnter", DeathTooltip)
	frame.deaths:SetScript("OnLeave", GameTooltip_Hide)

	frame.bar = NewBar(frame)
	frame.bar.ticks = {}
	for i = 1, 2 do
		local t = frame.bar:CreateTexture(nil, "OVERLAY")
		t:SetColorTexture(1, 1, 1, 0.8)
		frame.bar.ticks[i] = t
	end
	-- Texts that can sit on a bar live on their own layer above every bar (a FontString draws with its
	-- parent's frame level, and the bars are child frames, so texts parented to `frame` were behind them).
	frame.textLayer = CreateFrame("Frame", nil, frame)
	frame.textLayer:SetAllPoints()
	frame.textLayer:SetFrameLevel(frame:GetFrameLevel() + 10)
	frame.chests = { NewText(frame.textLayer), NewText(frame.textLayer), NewText(frame.textLayer) } -- +3, +2, +1

	frame.bosses = {}
	for i = 1, MAX_BOSSES do
		local row = {}
		row.name = NewText(frame)
		row.time = NewText(frame, "RIGHT")
		frame.bosses[i] = row
	end

	frame.forces = NewBar(frame)
	-- current pull: drawn right after the fill, over it (ARTWORK 7) and under the text (OVERLAY)
	frame.forces.pull = frame.forces:CreateTexture(nil, "ARTWORK", nil, 7)
	frame.forces.pull:SetTexture(E.media.blankTex)
	frame.forces.pull:Hide()
	-- hidden (secret) unit values: one StatusBar each, chained fill-to-fill, clipped to the forces bar
	frame.forces.clip = CreateFrame("Frame", nil, frame.forces)
	frame.forces.clip:SetAllPoints()
	frame.forces.clip:SetClipsChildren(true)
	frame.forces.segs = {}
	-- on the text layer so the pull segments (child frames) never cover it
	frame.forces.text = NewText(frame.textLayer, "CENTER")
	frame.forces.text:SetPoint("CENTER", frame.forces)

	E:CreateMover(frame, MOVER, "ValuTools: Mythic+ Timer", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
end

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------
-- { { name, completed, killTime } ... }, forces = { current, total, completed, time } or nil
-- Blizzard's boss objective text is "<Boss> Defeated" (also before the kill). Keep the name only.
-- The suffix is localized; the ones below cover the main clients, anything else shows the full text.
local DEFEATED_PATTERNS = {
	"%s+[Dd]efeated$", -- enUS
	"%s+vaincue?$",
	"%s+vaincu%(e%)$", -- frFR
	"%s+besiegt$", -- deDE
	"%s+derrotad[oa]$",
	"%s+derrotado%(a%)$", -- esES / esMX / ptBR
	"%s+sconfitt[oa]$", -- itIT
}
local function BossName(text)
	if not text or issecretvalue(text) then return text or "" end
	for _, pat in ipairs(DEFEATED_PATTERNS) do
		local name, n = text:gsub(pat, "")
		if n > 0 and name ~= "" then return name end
	end
	return text
end

local function ReadCriteria()
	local bosses, forces = {}, nil
	local ok, _, _, numCriteria = pcall(C_Scenario.GetStepInfo)
	if not ok or not numCriteria then return bosses, forces end
	local now = Elapsed()
	for i = 1, numCriteria do
		local cOk, info = pcall(C_ScenarioInfo.GetCriteriaInfo, i)
		if cOk and info then
			local done = info.completed
			local doneAt
			if done then
				-- elapsed = seconds since it was completed; cache the first reading
				local key = info.isWeightedProgress and "forces" or i
				if key == "forces" then
					state.forcesTime = state.forcesTime or math.max(0, now - (info.elapsed or 0))
					doneAt = state.forcesTime
				else
					state.bossTimes[key] = state.bossTimes[key]
						or math.max(0, now - (info.elapsed or 0))
					doneAt = state.bossTimes[key]
				end
			end
			if info.isWeightedProgress then
				local total = info.totalQuantity or 0
				local current = tonumber((info.quantityString or ""):match("[%d%.]+")) or 0
				if done then current = math.max(current, total) end
				forces = { current = current, total = total, completed = done, time = doneAt }
			else
				bosses[#bosses + 1] =
					{ name = BossName(info.description), completed = done, time = doneAt }
			end
		end
	end
	return bosses, forces
end

local function Preview()
	local limit = 33 * 60
	return {
		level = 12,
		name = "Preview Dungeon",
		affixes = { 9, 10, 147 },
		limit = limit,
		elapsed = 19 * 60 + 42,
		deaths = 3,
		lost = 15,
		bosses = {
			{ name = "First Boss", completed = true, time = 5 * 60 + 12 },
			{ name = "Second Boss", completed = true, time = 12 * 60 + 3 },
			{ name = "Third Boss", completed = false },
			{ name = "Final Boss", completed = false },
		},
		forces = { current = 318, total = 460, completed = false, pull = 22 },
	}
end

-- Enemy forces the enemies you are fighting are worth: every hostile nameplate in combat, summed through
-- C_ScenarioInfo.GetUnitCriteriaProgressValues (the same value Blizzard's tooltip shows in a key). The API is
-- SecretWhenUnitIdentityRestricted.
-- First live test (2026-12-19): nothing showed and no error. Values can come back secret, which Lua cannot add:
-- plain values are summed (bar + text), secret ones go to a chain of StatusBars (SetValue accepts a secret; each
-- starts where the previous fill ends, same trick as GroupKicks) and get no text. If a key's first pull reads
-- nothing usable, one unconditional chat line per key says why (counts per failure kind), since a silent no-op
-- is indistinguishable from "no pull".
-- Limits: only units with a nameplate (in nameplate range) count, and mobs in combat with someone else too.
local pullHidden = {}
local pullReported = false
local function ReadPull()
	wipe(pullHidden)
	if not UnitAffectingCombat("player") then return 0, pullHidden end
	local sum = 0
	local plates, combatSecret, notInCombat, noValue, plain = 0, 0, 0, 0, 0
	for i = 1, 40 do
		local unit = "nameplate" .. i
		if UnitExists(unit) and UnitCanAttack("player", unit) then
			plates = plates + 1
			local inCombat = UnitAffectingCombat(unit)
			if issecretvalue(inCombat) then
				combatSecret = combatSecret + 1
			elseif not inCombat then
				notInCombat = notInCombat + 1
			else
				local ok, value = pcall(C_ScenarioInfo.GetUnitCriteriaProgressValues, unit)
				if not ok or value == nil then
					noValue = noValue + 1
				elseif issecretvalue(value) then
					pullHidden[#pullHidden + 1] = value
				elseif type(value) == "number" then
					plain = plain + 1
					sum = sum + value
				end
			end
		end
	end
	if
		not pullReported
		and plates > 0
		and (plain > 0 or #pullHidden > 0 or combatSecret > 0 or noValue > 0)
	then
		pullReported = true
		local msg = ("Mythic+ Timer current pull: %d enemy plates, %d readable, %d hidden values, %d no value, %d hidden combat state, %d not in combat."):format(
			plates,
			plain,
			#pullHidden,
			noValue,
			combatSecret,
			notInCombat
		)
		if plain == 0 and #pullHidden == 0 then
			E:Print(msg .. " Nothing to show.")
		else
			VT:DebugPrint("mplusTimer", msg)
		end
	end
	return sum, pullHidden
end

-- The game stops describing the key once it is completed, so the recap is our last snapshot of it.
-- A key only completes with every boss dead and the forces full: what was still open ended with it.
local function FinishedBosses(bosses, endTime)
	local out = {}
	for i, boss in ipairs(bosses) do
		out[i] = { name = boss.name, completed = true, time = boss.time or endTime }
	end
	return out
end

local function FinishedForces(forces, endTime)
	if not forces then return nil end
	local total = forces.total
	return { current = total, total = total, completed = true, time = forces.time or endTime }
end

local function BuildRecap(last, info)
	local finished = info and info.time / 1000
	local endTime = finished or last.elapsed
	return {
		level = last.level,
		name = last.name,
		affixes = last.affixes,
		limit = last.limit,
		elapsed = endTime,
		deaths = last.deaths,
		lost = last.lost,
		bosses = FinishedBosses(last.bosses, endTime),
		forces = FinishedForces(last.forces, endTime),
		finished = finished,
		onTime = info and info.onTime,
		upgrades = info and info.keystoneUpgradeLevels or 0,
	}
end

local function InstanceID() return (select(8, GetInstanceInfo())) end

local function ForgetRun()
	state.last, state.recap, state.recapInstance = nil, nil, nil
end

local function LeftRecapInstance(event)
	if not state.recap then return false end
	if event ~= "PLAYER_ENTERING_WORLD" and event ~= "ZONE_CHANGED_NEW_AREA" then return false end
	return InstanceID() ~= state.recapInstance
end

local function KeepRecap()
	if not state.last then return end
	state.recap = BuildRecap(state.last, CompletionInfo())
	state.recapInstance = InstanceID()
end

local function Snapshot()
	if state.recap then return state.recap end
	if not state.active then
		if DB().testMode then return Preview() end
		return nil
	end
	local name, _, limit = C_ChallengeMode.GetMapUIInfo(state.mapID)
	local count, lost = C_ChallengeMode.GetDeathCount()
	local bosses, forces = ReadCriteria()
	if forces and not forces.completed and DB().showPull then
		forces.pull, forces.hidden = ReadPull()
	end
	local snap = {
		level = state.level,
		name = name or "",
		affixes = state.affixes,
		limit = limit or state.timeLimit,
		elapsed = Elapsed(),
		deaths = count or 0,
		lost = lost or 0,
		bosses = bosses,
		forces = forces,
	}
	local done = CompletedHere()
	if done then
		snap.finished = done.time / 1000
		snap.onTime = done.onTime
		snap.upgrades = done.keystoneUpgradeLevels or 0
		snap.elapsed = snap.finished
	elseif state.timerID and #bosses > 0 then
		state.last = snap
	end
	return snap
end

---------------------------------------------------------------------------
-- Layout + render
---------------------------------------------------------------------------
local function PaceColor(elapsed, limit)
	if limit <= 0 then return Color("pending") end
	if elapsed <= limit * PLUS3 then return Color("plus3") end
	if elapsed <= limit * PLUS2 then return Color("plus2") end
	if elapsed <= limit then return Color("plus1") end
	return Color("over")
end

-- Saved block order, repaired: unknown / duplicate entries dropped, a missing block inserted after the block
-- before it in the default order (so a new block lands where it belongs, not at the bottom).
local function BlockOrder()
	local cfg = DB()
	local out, seen = {}, {}
	for _, key in ipairs(cfg.order or {}) do
		if BLOCK_NAMES[key] and not seen[key] then
			out[#out + 1] = key
			seen[key] = true
		end
	end
	for k, key in ipairs(BLOCKS) do
		if not seen[key] then
			local at = 1
			for pos, existing in ipairs(out) do
				if existing == BLOCKS[k - 1] then at = pos + 1 end
			end
			table.insert(out, at, key)
			seen[key] = true
		end
	end
	return out
end

-- A FontString does not redraw a new justification until its text changes, and in Preview (or for the forces
-- text) the text stays the same - so a changed alignment marks it stale and the next SetText re-sets it.
-- SetText also skips identical text (the ticker re-renders 4x per second).
local function Justify(fs, align)
	if fs:GetJustifyH() ~= align then
		fs:SetJustifyH(align)
		fs.vtStale = true
	end
end

local function SetText(fs, text)
	if fs.vtStale or fs.vtText ~= text then
		if fs.vtStale then fs:SetText("") end
		fs:SetText(text)
		fs.vtText, fs.vtStale = text, nil
	end
end

-- Width changes are not redrawn either until the text changes: re-set the text.
local function Width(fs, width)
	if fs.vtWidth ~= width then
		fs:SetWidth(width)
		fs.vtWidth = width
		if fs.vtText then
			fs:SetText("")
			fs:SetText(fs.vtText)
		end
	end
end

-- Real height of a line of text (outline included), so block spacing is measured from what is drawn.
local function TextH(fs, fallback)
	local h = fs:GetStringHeight()
	if not h or h <= 0 then return fallback end
	return math.ceil(h)
end

-- ElvUI draws a bar's backdrop border OUTSIDE the bar (SetOutside by E:Scale(E.Border)). Insetting the bar
-- by that border makes the border's outer edge the content edge, in line with the texts.
local function Edge() return E:Scale(E.Border or 1) end

local function PlaceBar(bar, y, inner, h)
	local b = Edge()
	bar:ClearAllPoints()
	bar:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + b, y - b)
	bar:SetSize(inner - b * 2, h)
	return h + b * 2, inner - b * 2
end

-- Anchors a text at the frame's left / center / right, x pixels in from that side.
local function Place(fs, align, y, width, x)
	x = x or 0
	fs:ClearAllPoints()
	Justify(fs, align)
	if align == "RIGHT" then
		fs:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD - x, y)
	elseif align == "CENTER" then
		fs:SetPoint("TOP", frame, "TOP", 0, y)
	else
		fs:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + x, y)
	end
	Width(fs, math.max(10, width))
	fs:Show()
end

-- Each block draws itself at y (from the top) and returns its height; Render stacks them in order.
local Blocks = {}

function Blocks.header(snap, y, inner, lineH)
	local size = lineH + 2
	local cfg = DB()
	local side = cfg.affixSide
	local affixW = 0
	local n = 0
	if cfg.showAffixes and snap.affixes then
		for i = 1, MAX_AFFIXES do
			local id = snap.affixes[i]
			local icon
			if id then icon = select(3, C_ChallengeMode.GetAffixInfo(id)) end
			local b = frame.affixes[i]
			if id and icon then
				n = n + 1
				b.affixID = id
				b.tex:SetTexture(icon)
				local e = Edge()
				b:SetSize(size - e * 2, size - e * 2)
				b:ClearAllPoints()
				local x = PAD + e + (n - 1) * (size + 2)
				if side == "RIGHT" then
					b:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -x, y - e)
				else
					b:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y - e)
				end
				b:Show()
			else
				b:Hide()
			end
		end
		affixW = n > 0 and n * (size + 2) or 0
	end
	for i = n + 1, MAX_AFFIXES do
		frame.affixes[i]:Hide()
	end
	-- the title keeps clear of the affixes: pushed past them on their side, narrowed on both sides when centered
	local align = cfg.titleAlign
	if align == "CENTER" then
		Place(frame.title, align, y, inner - affixW * 2)
	elseif align == side then
		Place(frame.title, align, y, inner - affixW - 4, affixW + 2)
	else
		Place(frame.title, align, y, inner - affixW - 4)
	end
	SetText(frame.title, ("|cffffd100+%d|r %s"):format(snap.level or 0, snap.name or ""))
	local th = TextH(frame.title, lineH)
	-- title centered on the affix icons when they are taller
	local point, rel, relPoint, x = frame.title:GetPoint()
	frame.title:SetPoint(point, rel, relPoint, x, y - math.max(0, math.floor((size - th) / 2)))
	return n > 0 and math.max(size, th) or th
end

function Blocks.timer(snap, y, inner)
	local cfg = DB()
	local limitText = FormatTime(snap.limit)
	local text
	if snap.finished then
		local c = snap.onTime and Color("done") or Color("over")
		local result = snap.onTime and ("+" .. math.max(1, snap.upgrades)) or "Depleted"
		text = ("%s%s|r |cff999999/ %s|r  %s%s|r"):format(
			Hex(c),
			FormatTime(snap.finished, true),
			limitText,
			Hex(c),
			result
		)
	else
		text = ("%s%s|r |cff999999/ %s|r"):format(
			Hex(PaceColor(snap.elapsed, snap.limit)),
			FormatTime(snap.elapsed),
			limitText
		)
	end
	Place(frame.timer, cfg.timerAlign, y, inner)
	SetText(frame.timer, text)
	return TextH(frame.timer, cfg.timerFontSize)
end

-- Its own line, so it can sit above / below the timer and be aligned on its own. Always shown (0 too) so
-- the frame does not jump on the first death. The frame is sized to the text so the tooltip hit box is too.
function Blocks.deaths(snap, y, inner, lineH)
	local cfg = DB()
	local d = frame.deaths
	local align = cfg.deathsAlign
	local icon = cfg.showDeathIcon and "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:0|t "
		or ""
	local lost = (snap.lost or 0) > 0 and (" |cffff6060-" .. FormatTime(snap.lost) .. "|r") or ""
	Justify(d.text, align)
	SetText(d.text, ("%s%d%s"):format(icon, snap.deaths or 0, lost))
	d:ClearAllPoints()
	if align == "LEFT" then
		d:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y)
	elseif align == "CENTER" then
		d:SetPoint("TOP", frame, "TOP", 0, y)
	else
		d:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, y)
	end
	local th = TextH(d.text, lineH)
	d:SetSize(math.min(inner, d.text:GetUnboundedStringWidth() + 4), th)
	d:Show()
	return th
end

local function StyleBar(bar, texture)
	bar:SetStatusBarTexture(texture)
	bar.bg:SetTexture(texture)
	bar.bg:SetVertexColor(0.1, 0.1, 0.1, 0.6)
end

local CHESTS = {
	{ label = "+3", share = PLUS3, color = "plus3", need = 3 },
	{ label = "+2", share = PLUS2, color = "plus2", need = 2 },
	{ label = "+1", share = 1, color = "plus1", need = 1 },
}

-- { { i = chest index (1 = +3, 2 = +2, 3 = +1), text }, ... } in chest order
local function ChestItems(snap)
	local cfg = DB()
	local items = {}
	for i, chest in ipairs(CHESTS) do
		local deadline = snap.limit * chest.share
		local label = cfg.chestLabels and (chest.label .. " ") or ""
		local text
		if snap.finished then
			local made = snap.onTime and snap.upgrades >= chest.need
			text = (made and Hex(Color("done")) or "|cff666666")
				.. label
				.. FormatTime(deadline - snap.finished)
				.. "|r"
			if cfg.chestMode == "RELEVANT" and not made then text = nil end
		else
			local left = deadline - snap.elapsed
			if left >= 0 then
				text = Hex(Color(chest.color)) .. label .. FormatTime(left) .. "|r"
			elseif cfg.chestMode == "ALL" then
				text = "|cff666666" .. label .. FormatTime(left) .. "|r"
			end
		end
		if i == 3 and cfg.chestMode == "ALL" and not cfg.showPlus1 then text = nil end
		if text then items[#items + 1] = { i = i, text = text } end
	end
	-- relevant: only the best chest still reachable (or the one earned)
	if cfg.chestMode == "RELEVANT" and #items > 1 then items = { items[1] } end
	return items
end

-- The timer bar, with the chest timers on it:
--   INSIDE:        each timer right-aligned just before its own tick (+1 just before the bar's end); the bar
--                  grows to the text height
--   BELOW / ABOVE: a row under / over the bar, +3 and +2 centered on their ticks, +1 right-aligned at the end
function Blocks.bar(snap, y, inner, lineH)
	local cfg = DB()
	local bar = frame.bar
	for _, fs in ipairs(frame.chests) do
		fs:Hide()
	end
	local items = cfg.showChests and ChestItems(snap) or {}
	local pos = #items > 0 and cfg.chestPosition or "NONE"

	-- texts first, so the chest row can be measured before anything is placed
	local chestH = 0
	for _, item in ipairs(items) do
		local fs = frame.chests[item.i]
		Justify(fs, (pos == "INSIDE" or item.i == 3) and "RIGHT" or "CENTER")
		SetText(fs, item.text)
		chestH = math.max(chestH, TextH(fs, lineH))
	end

	local h = pos == "INSIDE" and math.max(cfg.barHeight, chestH + 2) or cfg.barHeight
	local used = 0
	local rowY -- top of the chest row (BELOW / ABOVE)
	if pos == "ABOVE" then
		rowY = y
		used = chestH + 2
	end

	StyleBar(bar, LSM:Fetch("statusbar", cfg.texture) or E.media.normTex)
	local bc = Color("bar")
	bar:SetStatusBarColor(bc.r, bc.g, bc.b)
	local barH, barW = PlaceBar(bar, y - used, inner, h)
	bar:SetMinMaxValues(0, math.max(1, snap.limit))
	bar:SetValue(math.min(snap.elapsed, snap.limit))
	local tc = Color("tick")
	for i, share in ipairs({ PLUS3, PLUS2 }) do
		local t = bar.ticks[i]
		t:SetColorTexture(tc.r, tc.g, tc.b, 1)
		t:ClearAllPoints()
		t:SetPoint("TOP", bar, "TOPLEFT", E:Scale(barW * share), 0)
		t:SetSize(E:Scale(1), h)
	end
	bar:Show()
	used = used + barH
	if pos == "BELOW" then
		rowY = y - used - 2
		used = used + 2 + chestH
	end

	if pos == "INSIDE" then
		local prevX = 0
		for _, item in ipairs(items) do
			local fs = frame.chests[item.i]
			local x = barW * CHESTS[item.i].share
			fs:ClearAllPoints()
			fs:SetPoint("RIGHT", bar, "LEFT", x - 3, 0)
			Width(fs, math.max(20, x - prevX - 6))
			fs:Show()
			prevX = x
		end
	elseif rowY then
		for _, item in ipairs(items) do
			local fs = frame.chests[item.i]
			fs:ClearAllPoints()
			Width(fs, inner * 0.3)
			if item.i == 3 then
				fs:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, rowY)
			else
				fs:SetPoint(
					"TOP",
					frame,
					"TOPLEFT",
					PAD + Edge() + barW * CHESTS[item.i].share,
					rowY
				)
			end
			fs:Show()
		end
	end
	return used
end

-- "text [time]", or "[time] text" when the text is right-aligned.
local function WithTime(text, time, align)
	if align == "RIGHT" then return "[" .. time .. "] " .. text end
	return text .. " [" .. time .. "]"
end

-- Boss name: left / center / right. Boss time: its own column on the left or right, or right after the name
-- ("name [time]", "[time] name" when the name is right-aligned).
function Blocks.bosses(snap, y, inner, lineH, rowH)
	local cfg = DB()
	local done, pending = Hex(Color("done")), Hex(Color("pending"))
	local align, timeAlign = cfg.bossAlign, cfg.bossTimeAlign
	local timeW = 50
	local height = 0
	local last
	for i = 1, MAX_BOSSES do
		local row = frame.bosses[i]
		local boss = snap.bosses[i]
		row.name:Hide()
		row.time:Hide()
		if boss then
			local c = boss.completed and done or pending
			local time = boss.completed and FormatTime(boss.time) or nil
			local ry = y - height
			if timeAlign == "INLINE" then
				local text = boss.name
				if time then text = WithTime(text, time, align) end
				Place(row.name, align, ry, inner)
				SetText(row.name, c .. text .. "|r")
			else
				if align == "CENTER" then
					Place(row.name, align, ry, inner - timeW * 2)
				elseif align == timeAlign then
					Place(row.name, align, ry, inner - timeW - 4, timeW + 4)
				else
					Place(row.name, align, ry, inner - timeW - 4)
				end
				SetText(row.name, c .. boss.name .. "|r")
				if time then
					Place(row.time, timeAlign, ry, timeW)
					SetText(row.time, c .. time .. "|r")
				end
			end
			height = height + rowH
			last = row.name
		end
	end
	if not last then return 0 end
	return height - rowH + TextH(last, lineH)
end

-- Current pull overlay, capped at what is left to reach 100%. Returns what the hidden values continue from.
local function DrawPull(fbar, forces)
	local ov = fbar.pull
	local pull = math.min(forces.pull or 0, forces.total - forces.current)
	if not DB().showPull or forces.completed or pull <= 0 then
		ov:Hide()
		return fbar:GetStatusBarTexture()
	end
	local pc = Color("pull")
	ov:SetVertexColor(pc.r, pc.g, pc.b, pc.a or 0.45)
	ov:ClearAllPoints()
	ov:SetPoint("TOPLEFT", fbar:GetStatusBarTexture(), "TOPRIGHT")
	ov:SetPoint("BOTTOMLEFT", fbar:GetStatusBarTexture(), "BOTTOMRIGHT")
	ov:SetWidth(math.max(1, fbar:GetWidth() * pull / forces.total))
	ov:Show()
	return ov
end

local function PullSegment(fbar, i)
	local seg = fbar.segs[i]
	if not seg then
		seg = CreateFrame("StatusBar", nil, fbar.clip)
		seg:SetStatusBarTexture(E.media.blankTex)
		fbar.segs[i] = seg
	end
	return seg
end

local function HiddenPull(forces)
	if not DB().showPull or forces.completed or forces.total <= 0 then return nil end
	return forces.hidden
end

-- Hidden values: chained bars, each starting where the previous fill ends.
local function DrawHiddenPull(fbar, forces, anchor)
	local hidden = HiddenPull(forces)
	local n = hidden and #hidden or 0
	local pc = Color("pull")
	for i = 1, n do
		local seg = PullSegment(fbar, i)
		seg:SetStatusBarColor(pc.r, pc.g, pc.b, pc.a or 0.45)
		seg:SetMinMaxValues(0, forces.total)
		seg:SetValue(hidden[i])
		seg:ClearAllPoints()
		seg:SetPoint("TOPLEFT", anchor, "TOPRIGHT")
		seg:SetSize(fbar:GetWidth(), fbar:GetHeight())
		seg:Show()
		anchor = seg:GetStatusBarTexture()
	end
	for i = n + 1, #fbar.segs do
		fbar.segs[i]:Hide()
	end
end

-- The finish time sits on the inner side of the text, like a boss's time next to its name.
local function ForcesText(forces, align)
	if forces.completed then return WithTime("100%", FormatTime(forces.time), align) end
	local pct = forces.total > 0 and (forces.current / forces.total * 100) or 0
	return ("%d/%d  -  %.2f%%"):format(forces.current, forces.total, pct)
end

local function DrawForcesBar(fbar, forces, y, inner)
	local cfg = DB()
	StyleBar(fbar, LSM:Fetch("statusbar", cfg.texture) or E.media.normTex)
	local fc = forces.completed and Color("done") or Color("forces")
	fbar:SetStatusBarColor(fc.r, fc.g, fc.b)
	local barH, barW = PlaceBar(fbar, y, inner, cfg.forcesHeight)
	fbar:SetMinMaxValues(0, math.max(1, forces.total))
	fbar:SetValue(math.min(forces.current, forces.total))
	DrawHiddenPull(fbar, forces, DrawPull(fbar, forces))
	fbar:Show()
	return barH, barW
end

-- The text is inside the bar, or on its own row under / over it.
function Blocks.forces(snap, y, inner, lineH)
	local forces = snap.forces
	local fbar = frame.forces
	local text = fbar.text
	if not forces then
		fbar:Hide()
		text:Hide()
		return 0
	end
	local pos, align = DB().forcesPosition, DB().forcesAlign
	Justify(text, align)
	SetText(text, ForcesText(forces, align))
	if pos == "INSIDE" then
		local barH, barW = DrawForcesBar(fbar, forces, y, inner)
		text:ClearAllPoints()
		text:SetPoint("LEFT", fbar, "LEFT", 4, 0)
		Width(text, barW - 8)
		text:Show()
		return barH
	end
	local above = pos == "ABOVE"
	local rowH = TextH(text, lineH) + 2
	local barH = DrawForcesBar(fbar, forces, above and y - rowH or y, inner)
	Place(text, align, above and y or y - barH - 2, inner)
	return barH + rowH
end

local BLOCK_TOGGLE = {
	header = "showHeader",
	timer = "showTimer",
	deaths = "showDeaths",
	bar = "showBar",
	bosses = "showBosses",
	forces = "showForces",
}
local BLOCK_HIDE = {
	header = function()
		frame.title:Hide()
		for _, b in ipairs(frame.affixes) do
			b:Hide()
		end
	end,
	timer = function() frame.timer:Hide() end,
	deaths = function() frame.deaths:Hide() end,
	bar = function()
		frame.bar:Hide()
		for _, fs in ipairs(frame.chests) do
			fs:Hide()
		end
	end,
	bosses = function()
		for _, row in ipairs(frame.bosses) do
			row.name:Hide()
			row.time:Hide()
		end
	end,
	forces = function()
		frame.forces:Hide()
		frame.forces.text:Hide()
	end,
}

local function Render()
	if not frame then return end
	local cfg = DB()
	local snap = Snapshot()
	if not snap then
		frame:Hide()
		return
	end
	frame:Show()
	local styling = restyle
	if styling then
		-- style everything now, shown or not, so an element that appears later has the current font
		Font(frame.title)
		Font(frame.timer, cfg.timerFontSize)
		Font(frame.deaths.text)
		for _, fs in ipairs(frame.chests) do
			Font(fs)
		end
		for _, row in ipairs(frame.bosses) do
			Font(row.name)
			Font(row.time)
		end
		Font(frame.forces.text, math.max(8, cfg.fontSize - 1))
	end

	-- Every block reports only its own height; the same blockGap goes between any two that drew something,
	-- so the spacing does not depend on the order.
	PAD = cfg.padding
	local width = cfg.width
	local inner = width - PAD * 2
	local lineH = cfg.fontSize -- one line of text
	local rowH = cfg.fontSize + 4 -- boss line stride
	local y = -PAD
	local drawn = false
	for _, key in ipairs(BlockOrder()) do
		if cfg[BLOCK_TOGGLE[key]] then
			local top = drawn and (y - cfg.blockGap) or y
			local h = Blocks[key](snap, top, inner, lineH, rowH)
			if h > 0 then
				y = top - h
				drawn = true
			end
		else
			BLOCK_HIDE[key]()
		end
	end

	local height = -y + PAD
	if frame.vtW ~= width or frame.vtH ~= height then
		frame:SetSize(width, height)
		if frame.mover and not InCombatLockdown() then
			frame.mover:SetSize(width, height)
			frame.vtW, frame.vtH = width, height
		end
	end
	if styling then
		frame:SetTemplate(cfg.background and "Transparent" or "NoBackdrop")
		restyle = false
	end
end

---------------------------------------------------------------------------
-- Run state
---------------------------------------------------------------------------
local ticker

local function StopTicker()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
end

local function StartTicker()
	if ticker then return end
	ticker = C_Timer.NewTicker(0.25, Render)
end

local function ReadRun()
	local mapID = C_ChallengeMode.GetActiveChallengeMapID()
	if mapID ~= state.mapID then
		wipe(state.bossTimes)
		state.forcesTime = nil
		pullReported = false
	end
	state.mapID = mapID
	local level, affixes = C_ChallengeMode.GetActiveKeystoneInfo()
	state.level = level or 0
	state.affixes = affixes
	local _, _, limit = C_ChallengeMode.GetMapUIInfo(mapID or 0)
	state.timeLimit = limit or 0
	FindTimer()
end

local function TurnOff()
	StopTicker()
	ForgetRun()
	SetTrackerHidden(false)
	if frame then frame:Hide() end
end

local function Refresh()
	local cfg = DB()
	if not (cfg.enable and frame) then
		TurnOff()
		return
	end

	if state.recap then
		StopTicker()
		SetTrackerHidden(cfg.hideTracker)
		Render()
		return
	end

	local active = C_ChallengeMode.IsChallengeModeActive() or CompletedHere() ~= nil
	if active then ReadRun() end
	state.active = active and state.mapID ~= nil

	SetTrackerHidden(cfg.hideTracker and state.active)
	if state.active and not CompletedHere() then
		StartTicker()
	else
		StopTicker()
	end
	Render()
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
	if event == "CHALLENGE_MODE_START" or event == "CHALLENGE_MODE_RESET" then
		wipe(state.bossTimes)
		state.forcesTime = nil
		pullReported = false
		state.mapID = nil
		ForgetRun()
	elseif event == "CHALLENGE_MODE_COMPLETED" then
		KeepRecap()
	elseif LeftRecapInstance(event) then
		ForgetRun()
	end
	local ok, err = pcall(Refresh)
	if not ok then VT:DebugPrint("mplusTimer", "Mythic+ Timer: " .. tostring(err)) end
end)

local function RegisterEvents(on)
	local list = {
		"PLAYER_ENTERING_WORLD",
		"CHALLENGE_MODE_START",
		"CHALLENGE_MODE_COMPLETED",
		"CHALLENGE_MODE_RESET",
		"CHALLENGE_MODE_DEATH_COUNT_UPDATED",
		"SCENARIO_CRITERIA_UPDATE",
		"WORLD_STATE_TIMER_START",
		"WORLD_STATE_TIMER_STOP",
		"ZONE_CHANGED_NEW_AREA",
	}
	for _, ev in ipairs(list) do
		if on then
			events:RegisterEvent(ev)
		else
			events:UnregisterEvent(ev)
		end
	end
end

local function FullUpdate()
	if not frame then return end
	restyle = true
	RegisterEvents(DB().enable)
	Refresh()
end
VT.MythicPlusTimerUpdate = FullUpdate

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local function Options(args)
	-- Layout: the blocks top to bottom, each with a show toggle and up / down arrows
	local function LayoutArgs()
		local function disabled() return not DB().enable end
		local Registry = LibStub("AceConfigRegistry-3.0")
		local function position(key)
			for pos, k in ipairs(BlockOrder()) do
				if k == key then return pos end
			end
			return 0
		end
		local function move(key, delta)
			local order = BlockOrder()
			local cur = position(key)
			local to = cur + delta
			if to < 1 or to > #order then return end
			order[cur], order[to] = order[to], order[cur]
			DB().order = order
			Render()
			Registry:NotifyChange("ElvUI")
		end
		local arrow = E.Media.Textures.ArrowUp -- ElvUI ships only an up arrow; down is it flipped
		local t = {
			desc = VT:OptDesc(
				"Blocks from top to bottom; the arrows move a block, the frame grows or shrinks to fit. Text positions are in the Texts tab.",
				0
			),
		}
		for _, key in ipairs(BLOCKS) do
			t[key] = {
				order = function() return position(key) end,
				type = "group",
				inline = true,
				name = function() return ("%d. %s"):format(position(key), BLOCK_NAMES[key]) end,
				args = {
					show = VT:OptToggle(
						"Show",
						nil,
						1,
						function() return DB()[BLOCK_TOGGLE[key]] end,
						function(_, v)
							DB()[BLOCK_TOGGLE[key]] = v
							Render()
						end,
						{ disabled = disabled }
					),
					up = VT:OptExecute("", "Move up", 2, function() move(key, -1) end, {
						image = arrow,
						imageWidth = 16,
						imageHeight = 16,
						width = 0.2,
						disabled = function() return disabled() or position(key) == 1 end,
					}),
					down = VT:OptExecute("", "Move down", 3, function() move(key, 1) end, {
						image = arrow,
						imageCoords = { 0, 1, 1, 0 },
						imageWidth = 16,
						imageHeight = 16,
						width = 0.2,
						disabled = function() return disabled() or position(key) == #BLOCKS end,
					}),
				},
			}
		end
		return t
	end

	-- Texts: where each text sits inside its block
	local function TextArgs()
		local function disabled() return not DB().enable end
		local function sel(name, desc, order, values, key, extra)
			local e = { disabled = disabled }
			for k, v in pairs(extra or {}) do
				e[k] = v
			end
			return VT:OptSelect(
				name,
				desc,
				order,
				values,
				function() return DB()[key] end,
				function(_, v)
					DB()[key] = v
					Render()
				end,
				e
			)
		end
		local function tog(name, desc, order, key, extra)
			local e = { disabled = disabled }
			for k, v in pairs(extra or {}) do
				e[k] = v
			end
			return VT:OptToggle(name, desc, order, function() return DB()[key] end, function(_, v)
				DB()[key] = v
				Render()
			end, e)
		end
		local SIDE = { LEFT = "Left", RIGHT = "Right" }
		local noChests = function() return disabled() or not DB().showChests end
		local function group(order, name, items)
			return { order = order, type = "group", inline = true, name = name, args = items }
		end
		return {
			header = group(1, "Key Info", {
				titleAlign = sel("Key Level / Dungeon", nil, 1, ALIGN, "titleAlign"),
				affixSide = sel(
					"Affixes",
					nil,
					2,
					SIDE,
					"affixSide",
					{ disabled = function() return disabled() or not DB().showAffixes end }
				),
			}),
			timer = group(2, "Timer", {
				timerAlign = sel("Timer", nil, 1, ALIGN, "timerAlign"),
			}),
			deaths = group(2.5, "Deaths", {
				deathsAlign = sel("Deaths", nil, 2, ALIGN, "deathsAlign", {
					disabled = function() return disabled() or not DB().showDeaths end,
				}),
				showDeathIcon = tog(
					"Skull Icon",
					"The skull before the death count.",
					3,
					"showDeathIcon",
					{
						disabled = function() return disabled() or not DB().showDeaths end,
					}
				),
			}),
			chests = group(3, "Chest Timers", {
				chestPosition = sel(
					"Position",
					"Inside: each timer just before its tick (+1 before the end), the bar grows to fit the text. "
						.. "Under / Over: a row below or above the bar, +3 and +2 on their ticks, +1 at the end.",
					1,
					{ BELOW = "Under the Bar", ABOVE = "Over the Bar", INSIDE = "Inside the Bar" },
					"chestPosition",
					{ disabled = noChests }
				),
				chestMode = sel(
					"Show",
					"All: every chest timer (missed ones in grey). Only Relevant: the best chest you can still get, e.g. +2 once +3 is gone, then +1.",
					2,
					{ ALL = "All", RELEVANT = "Only Relevant" },
					"chestMode",
					{ disabled = noChests }
				),
				chestLabels = tog(
					"Labels",
					"The +3 / +2 / +1 before each time. Without them the color tells which chest it is.",
					3,
					"chestLabels",
					{ disabled = noChests }
				),
				showPlus1 = tog(
					"Show +1",
					"In All mode, also the time left before the key is over time.",
					4,
					"showPlus1",
					{
						disabled = function() return noChests() or DB().chestMode ~= "ALL" end,
					}
				),
			}),
			bosses = group(4, "Bosses", {
				bossAlign = sel("Name", nil, 1, ALIGN, "bossAlign"),
				bossTimeAlign = sel(
					"Kill Time",
					"Its own column on a side, or right after the name: name [time] ([time] name when the name is right-aligned).",
					2,
					{
						LEFT = "Left",
						RIGHT = "Right",
						INLINE = "Next to the Name",
					},
					"bossTimeAlign"
				),
			}),
			forces = group(5, "Enemy Forces", {
				forcesPosition = sel(
					"Position",
					"Inside the forces bar, or on its own row under or over it.",
					1,
					{ BELOW = "Under the Bar", ABOVE = "Over the Bar", INSIDE = "Inside the Bar" },
					"forcesPosition"
				),
				forcesAlign = sel(
					"Text",
					"Once done, the finish time follows: 100% [time], or [time] 100% when right-aligned.",
					2,
					ALIGN,
					"forcesAlign"
				),
				showPull = tog(
					"Current Pull",
					"While in combat, a lighter section after the fill for the enemies you fight (nameplates only).",
					3,
					"showPull"
				),
			}),
		}
	end
	local function get(key)
		return function() return DB()[key] end
	end
	local function set(key)
		return function(_, value)
			DB()[key] = value
			FullUpdate()
		end
	end
	local function cget(key)
		return function()
			local c = Color(key)
			return c.r, c.g, c.b
		end
	end
	local function cset(key)
		return function(_, r, g, b)
			local c = Color(key)
			c.r, c.g, c.b = r, g, b
			Render()
		end
	end
	local function disabled() return not DB().enable end
	local layout = (VT.LootCouncil and VT.LootCouncil.LayoutOptions) or function(a) return a end

	args.mplusTimer = {
		order = 107,
		type = "group",
		childGroups = "tab",
		name = VT:TabIcon("Mythic+ Timer", ICONS .. "Keystone.tga"),
		args = {
			general = {
				order = 1,
				type = "group",
				name = "General",
				args = layout({
					header = VT:OptHeader("Mythic+ Timer", 0),
					desc = VT:OptDesc(
						"A compact timer for the running key: level, dungeon, affixes, deaths, the timer colored by the chest you are "
							.. "on pace for, the time left for +3 and +2, each boss with the time it died and the enemy forces. Move it with "
							.. "/moveui (ValuTools: Mythic+ Timer). Once the key is done, the final times stay until you leave the dungeon.",
						1
					),
					enable = VT:OptToggle("Enable", nil, 2, get("enable"), set("enable")),
					testMode = VT:OptToggle(
						"Preview",
						"Show sample data outside a key, to place and style the frame.",
						3,
						get("testMode"),
						set("testMode"),
						{ disabled = disabled }
					),
					hideTracker = VT:OptToggle(
						"Hide Blizzard's Tracker",
						"Make Blizzard's objective tracker invisible while the key timer is shown (it shows the same timer). Its quest item buttons stay clickable.",
						4,
						get("hideTracker"),
						set("hideTracker"),
						{ disabled = disabled }
					),
					elements = VT:OptHeader("Elements", 10),
					showAffixes = VT:OptToggle(
						"Affixes",
						nil,
						11,
						get("showAffixes"),
						set("showAffixes"),
						{ disabled = disabled }
					),
					showChests = VT:OptToggle(
						"Chest Timers",
						"Time left for +3 / +2 (/ +1).",
						13,
						get("showChests"),
						set("showChests"),
						{ disabled = disabled }
					),
				}),
			},
			layout = {
				order = 1.5,
				type = "group",
				name = "Layout",
				args = LayoutArgs(),
			},
			texts = {
				order = 1.6,
				type = "group",
				name = "Texts",
				args = TextArgs(),
			},
			style = {
				order = 2,
				type = "group",
				name = "Style",
				args = layout({
					header = VT:OptHeader("Size", 0),
					width = VT:OptSlider(
						"Width",
						nil,
						1,
						150,
						500,
						1,
						get("width"),
						set("width"),
						{ disabled = disabled }
					),
					barHeight = VT:OptSlider(
						"Timer Bar Height",
						nil,
						2,
						2,
						30,
						1,
						get("barHeight"),
						set("barHeight"),
						{ disabled = disabled }
					),
					forcesHeight = VT:OptSlider(
						"Forces Bar Height",
						nil,
						3,
						2,
						40,
						1,
						get("forcesHeight"),
						set("forcesHeight"),
						{ disabled = disabled }
					),
					padding = VT:OptSlider(
						"Padding",
						"Space between the border and the content.",
						3.6,
						0,
						20,
						1,
						get("padding"),
						set("padding"),
						{ disabled = disabled }
					),
					blockGap = VT:OptSlider(
						"Block Spacing",
						"Space between two blocks (key info, timer, deaths, bar, bosses, forces).",
						3.7,
						0,
						20,
						1,
						get("blockGap"),
						set("blockGap"),
						{ disabled = disabled }
					),
					background = VT:OptToggle(
						"Background",
						nil,
						4,
						get("background"),
						set("background"),
						{ disabled = disabled }
					),
					texture = VT:OptSelect(
						"Bar Texture",
						nil,
						5,
						function() return LSM:HashTable("statusbar") end,
						get("texture"),
						set("texture"),
						{
							dialogControl = "LSM30_Statusbar",
							disabled = disabled,
						}
					),
					fontHeader = VT:OptHeader("Font", 10),
					font = VT:OptSelect(
						"Font",
						nil,
						11,
						function()
							local t = LSM:HashTable("font")
							return t
						end,
						function() return DB().font ~= "" and DB().font or E.db.general.font end,
						set("font"),
						{ dialogControl = "LSM30_Font", disabled = disabled }
					),
					fontSize = VT:OptSlider(
						"Font Size",
						nil,
						12,
						8,
						24,
						1,
						get("fontSize"),
						set("fontSize"),
						{ disabled = disabled }
					),
					timerFontSize = VT:OptSlider(
						"Timer Font Size",
						nil,
						13,
						10,
						40,
						1,
						get("timerFontSize"),
						set("timerFontSize"),
						{ disabled = disabled }
					),
					fontOutline = VT:OptSelect("Font Outline", nil, 14, {
						NONE = "None",
						OUTLINE = "Outline",
						THICKOUTLINE = "Thick",
						MONOCHROMEOUTLINE = "Monochrome",
					}, get("fontOutline"), set("fontOutline"), { disabled = disabled }),
				}),
			},
			colors = {
				order = 3,
				type = "group",
				name = "Colors",
				args = layout({
					header = VT:OptHeader("Timer", 0),
					plus3 = VT:OptColor(
						"On Pace for +3",
						nil,
						1,
						cget("plus3"),
						cset("plus3"),
						{ disabled = disabled }
					),
					plus2 = VT:OptColor(
						"On Pace for +2",
						nil,
						2,
						cget("plus2"),
						cset("plus2"),
						{ disabled = disabled }
					),
					plus1 = VT:OptColor(
						"On Pace for +1",
						nil,
						3,
						cget("plus1"),
						cset("plus1"),
						{ disabled = disabled }
					),
					over = VT:OptColor(
						"Over Time / Depleted",
						nil,
						4,
						cget("over"),
						cset("over"),
						{ disabled = disabled }
					),
					objHeader = VT:OptHeader("Objectives", 10),
					done = VT:OptColor(
						"Completed",
						"Killed bosses, finished forces, a timed key.",
						11,
						cget("done"),
						cset("done"),
						{ disabled = disabled }
					),
					pending = VT:OptColor(
						"Not Completed",
						nil,
						12,
						cget("pending"),
						cset("pending"),
						{ disabled = disabled }
					),
					bar = VT:OptColor(
						"Timer Bar",
						nil,
						13,
						cget("bar"),
						cset("bar"),
						{ disabled = disabled }
					),
					tick = VT:OptColor(
						"Timer Bar Ticks",
						"The +3 / +2 marks on the timer bar.",
						13.5,
						cget("tick"),
						cset("tick"),
						{ disabled = disabled }
					),
					forces = VT:OptColor(
						"Forces Bar",
						nil,
						14,
						cget("forces"),
						cset("forces"),
						{ disabled = disabled }
					),
					pull = VT:OptColor(
						"Current Pull",
						"The overlay on the forces bar.",
						15,
						function()
							local c = Color("pull")
							return c.r, c.g, c.b, c.a or 0.45
						end,
						function(_, r, g, b, a)
							local c = Color("pull")
							c.r, c.g, c.b, c.a = r, g, b, a
							Render()
						end,
						{ hasAlpha = true, disabled = disabled }
					),
				}),
			},
		},
	}
end

VT:RegisterSubModule({
	debugKey = "mplusTimer",
	debugLabel = "Mythic+ Timer",
	init = function()
		-- earlier builds: boss "name [time]" was bossStyle = INLINE; chests were their own block (BlockOrder drops it)
		local cfg = DB()
		if rawget(cfg, "bossStyle") == "INLINE" then cfg.bossTimeAlign = "INLINE" end
		cfg.bossStyle, cfg.chestAlign = nil, nil
		if cfg.chestPosition == "OUTSIDE" then cfg.chestPosition = "BELOW" end
		CreateFrames()
		FullUpdate()
	end,
	update = function() FullUpdate() end,
	options = Options,
})
