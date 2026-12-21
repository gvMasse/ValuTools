local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Lockouts: a panel with one column per character and one row per element - keystone, Great Vault
-- (raid / dungeons / world) and one row per instance that at least one shown character is saved to
-- ("8/8H 4/8M" for raids, the Mythic lockout for dungeons). Hovering an instance cell lists the bosses,
-- green when killed, red when not. Open it with /vt saved (or the "ValuTools Lockouts" datatext).
--
-- Each character records its own data on login and when something changes, into E.global (account-wide),
-- so a character only appears after it logged in once with this module on. Whether a column shows is
-- per character (options): SHOW = when it has anything to show, HIDE, ALWAYS = even with no data.
--
-- Week boundaries: every record carries weekEnd (now + GetSecondsUntilWeeklyReset at scan time). Past it,
-- the key and vault progress are last week's: the key is not shown, and a vault with unlocked slots
-- shows "rewards waiting" instead. Each instance save carries its own expiry.
--
-- APIs: GetSavedInstanceInfo / GetSavedInstanceEncounterInfo (plain globals, still in Blizzard's own
-- RaidFrame code), C_WeeklyRewards.GetActivities, C_MythicPlus.GetOwnedKeystone*. Nothing secret.

local ICONS = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\"
local DUNGEON_MYTHIC = 23
local VAULT_TYPES = {
	{ key = "raid", label = "Vault: Raid", enum = "Raid" },
	{ key = "dungeons", label = "Vault: Dungeons", enum = "Activities" },
	{ key = "world", label = "Vault: World", enum = "World" },
}
local DIFF_LETTER = {
	[17] = "L",
	[7] = "L",
	[14] = "N",
	[15] = "H",
	[16] = "M",
	[3] = "10N",
	[4] = "25N",
	[5] = "10H",
	[6] = "25H",
	[9] = "40",
	[33] = "TW",
	[151] = "TW",
}
local DIFF_ORDER = {
	[17] = 1,
	[7] = 1,
	[14] = 2,
	[3] = 2,
	[4] = 2,
	[9] = 2,
	[33] = 2,
	[151] = 2,
	[15] = 3,
	[5] = 3,
	[6] = 3,
	[16] = 4,
}

P.ValuTools.lockouts = {
	enable = false,
	fontSize = 12,
	labelWidth = 150,
	columnWidth = 95,
	rowHeight = 18,
	maxColumns = 8,
	showKey = true,
	showVault = true,
	showRaids = true,
	showDungeons = true,
}

G.ValuTools = G.ValuTools or {}
G.ValuTools.lockouts = { chars = {}, display = {} }

local function DB() return E.db.ValuTools.lockouts end
local function Store() return E.global.ValuTools.lockouts end

local myKey

---------------------------------------------------------------------------
-- Scan (current character)
---------------------------------------------------------------------------
local function ScanSaves()
	local saves = {}
	local now = time()
	for i = 1, GetNumSavedInstances() do
		local name, _, reset, diff, locked, extended, _, isRaid, _, diffName, numEnc, progress, _, instanceID =
			GetSavedInstanceInfo(i)
		if
			name
			and (locked or extended)
			and reset
			and reset > 0
			and (isRaid or diff == DUNGEON_MYTHIC)
		then
			local key = instanceID and instanceID > 0 and instanceID or name
			local inst = saves[key]
				or { name = name, isRaid = isRaid and true or false, diffs = {} }
			saves[key] = inst
			local bosses = {}
			for j = 1, numEnc or 0 do
				local ok, bossName, _, killed = pcall(GetSavedInstanceEncounterInfo, i, j)
				if ok and bossName then
					bosses[#bosses + 1] = { name = bossName, killed = killed and true or false }
				end
			end
			local killed = progress or 0
			if #bosses > 0 then
				killed = 0
				for _, b in ipairs(bosses) do
					if b.killed then killed = killed + 1 end
				end
			end
			inst.diffs[diff] = {
				name = diffName,
				expires = now + reset,
				killed = killed,
				total = numEnc or #bosses,
				bosses = bosses,
			}
		end
	end
	return saves
end

local function ScanVault()
	local vault = {}
	if
		not (
			C_WeeklyRewards
			and C_WeeklyRewards.GetActivities
			and Enum.WeeklyRewardChestThresholdType
		)
	then
		return vault
	end
	for _, vt in ipairs(VAULT_TYPES) do
		local enum = Enum.WeeklyRewardChestThresholdType[vt.enum]
		local ok, list = pcall(C_WeeklyRewards.GetActivities, enum)
		local slots = {}
		if ok and list then
			table.sort(list, function(a, b) return a.index < b.index end)
			for _, a in ipairs(list) do
				local heroic
				if vt.key == "dungeons" and C_WeeklyRewards.GetDifficultyIDForActivityTier then
					local dOk, diff =
						pcall(C_WeeklyRewards.GetDifficultyIDForActivityTier, a.activityTierID)
					heroic = dOk and diff == 2
				end
				slots[#slots + 1] = {
					threshold = a.threshold,
					progress = a.progress,
					level = a.level,
					heroic = heroic,
				}
			end
		end
		vault[vt.key] = slots
	end
	return vault
end

local function Scan()
	if not DB().enable then return end
	local store = Store()
	local now = time()
	local c = store.chars[myKey] or {}
	store.chars[myKey] = c
	c.name = E.myname
	c.realm = E.myrealm
	c.class = E.myclass
	c.level = UnitLevel("player")
	c.updated = now
	local secs = C_DateAndTime.GetSecondsUntilWeeklyReset
		and C_DateAndTime.GetSecondsUntilWeeklyReset()
	c.weekEnd = secs and (now + secs) or c.weekEnd

	local mapID = C_MythicPlus.GetOwnedKeystoneChallengeMapID
		and C_MythicPlus.GetOwnedKeystoneChallengeMapID()
	local level = C_MythicPlus.GetOwnedKeystoneLevel and C_MythicPlus.GetOwnedKeystoneLevel()
	if mapID and mapID > 0 and level and level > 0 then
		c.key = { mapID = mapID, level = level }
	else
		c.key = nil
	end

	c.vault = ScanVault()
	local okR, rewards = pcall(C_WeeklyRewards.HasAvailableRewards)
	c.vaultWaiting = okR and rewards or false
	c.saves = ScanSaves()
	if store.display[myKey] == nil then store.display[myKey] = "SHOW" end
end

---------------------------------------------------------------------------
-- Display data
---------------------------------------------------------------------------
local function ThisWeek(c) return c.weekEnd and c.weekEnd > time() end

local function ActiveSaves(c)
	local out = {}
	local now = time()
	for key, inst in pairs(c.saves or {}) do
		local diffs
		for diff, d in pairs(inst.diffs or {}) do
			if d.expires and d.expires > now then
				diffs = diffs or {}
				diffs[diff] = d
			end
		end
		if diffs then out[key] = { name = inst.name, isRaid = inst.isRaid, diffs = diffs } end
	end
	return out
end

local function UnlockedSlots(slots)
	local n = 0
	for _, s in ipairs(slots or {}) do
		if s.progress >= s.threshold then n = n + 1 end
	end
	return n
end

-- Rewards waiting: Blizzard said so at the last scan, or last week's vault had unlocked slots.
local function VaultWaiting(c)
	if c.vaultWaiting then return true end
	if ThisWeek(c) then return false end
	for _, vt in ipairs(VAULT_TYPES) do
		if UnlockedSlots(c.vault and c.vault[vt.key]) > 0 then return true end
	end
	return false
end

local function HasData(c)
	if next(ActiveSaves(c)) then return true end
	if ThisWeek(c) then
		if c.key then return true end
		for _, vt in ipairs(VAULT_TYPES) do
			for _, s in ipairs(c.vault and c.vault[vt.key] or {}) do
				if s.progress > 0 then return true end
			end
		end
	end
	return VaultWaiting(c)
end

-- Column order: the saved order (the arrows in the Characters options) first, then characters that
-- aren't in it yet: the current one, then by realm and name.
local function CharOrder()
	local store = Store()
	local list, seen = {}, {}
	for _, key in ipairs(store.order or {}) do
		if store.chars[key] and not seen[key] then
			list[#list + 1] = key
			seen[key] = true
		end
	end
	local rest = {}
	for key in pairs(store.chars) do
		if not seen[key] then rest[#rest + 1] = key end
	end
	table.sort(rest, function(a, b)
		if a == myKey then return true end
		if b == myKey then return false end
		local ca, cb = store.chars[a], store.chars[b]
		if ca.realm ~= cb.realm then return (ca.realm or "") < (cb.realm or "") end
		return (ca.name or "") < (cb.name or "")
	end)
	for _, key in ipairs(rest) do
		list[#list + 1] = key
	end
	return list
end

local function VisibleChars()
	local store = Store()
	local list = {}
	for _, key in ipairs(CharOrder()) do
		local c = store.chars[key]
		local mode = store.display[key] or "SHOW"
		if mode == "ALWAYS" or (mode == "SHOW" and HasData(c)) then
			list[#list + 1] = { key = key, c = c }
		end
	end
	return list
end

-- Short dungeon name for the key cell: the initials ("Voidscar Arena" -> "VA"), built from the
-- localized name so it works in every language. Lower-case words ("of", "de") and "The" are skipped;
-- hyphens split words. A one-word name (one initial) stays whole. The tooltip keeps the full name.
local SKIP_WORDS = { The = true }
local function ShortName(name)
	local letters = {}
	for word in name:gsub("%-", " "):gsub("%p", ""):gmatch("%S+") do
		local first = not SKIP_WORDS[word]
			and not word:find("^%l")
			and word:match("^[%z\1-\127\194-\244][\128-\191]*")
		if first then letters[#letters + 1] = first:upper() end
		if #letters == 4 then break end
	end
	return #letters > 1 and table.concat(letters) or name
end

local function ClassHex(class)
	local c = E:ClassColor(class) or RAID_CLASS_COLORS[class]
	if not c then return "|cffffffff" end
	return E:RGBToHex(c.r, c.g, c.b)
end

local function DiffSorted(diffs)
	local list = {}
	for diff, d in pairs(diffs) do
		list[#list + 1] = { id = diff, d = d }
	end
	table.sort(list, function(a, b) return (DIFF_ORDER[a.id] or 9) < (DIFF_ORDER[b.id] or 9) end)
	return list
end

local function ProgressHex(killed, total)
	if total > 0 and killed >= total then return "|cff4ce64c" end
	return "|cffffd100"
end

local function SlotText(vtKey, s)
	if s.progress < s.threshold then return "|cff555555-|r" end
	local text
	if vtKey == "raid" then
		text = DIFF_LETTER[s.level] or tostring(s.level)
	elseif vtKey == "dungeons" then
		text = s.heroic and "H" or ("+" .. s.level)
	else
		text = "T" .. s.level
	end
	return "|cff4ce64c" .. text .. "|r"
end

local function SlotReward(vtKey, s)
	if vtKey == "raid" then
		return DifficultyUtil
				and DifficultyUtil.GetDifficultyName
				and DifficultyUtil.GetDifficultyName(s.level)
			or tostring(s.level)
	elseif vtKey == "dungeons" then
		return s.heroic and (_G.WEEKLY_REWARDS_HEROIC or "Heroic")
			or ((_G.WEEKLY_REWARDS_MYTHIC or "Mythic %d"):format(s.level))
	end
	return (_G.GREAT_VAULT_WORLD_TIER or "Tier %d"):format(s.level)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local window
local cells, labels = {}, {}

local function Font(fs, size) fs:FontTemplate(nil, size or DB().fontSize, "OUTLINE") end

local function CellTooltip(self)
	if not self.tip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	self.tip(GameTooltip)
	GameTooltip:Show()
end

local function GetCell(i)
	local cell = cells[i]
	if not cell then
		cell = CreateFrame("Button", nil, window.scroll.child)
		cell.text = cell:CreateFontString(nil, "OVERLAY")
		cell.text:SetAllPoints()
		cell.text:SetJustifyH("CENTER")
		cell.text:SetWordWrap(false)
		cell.hl = cell:CreateTexture(nil, "HIGHLIGHT")
		cell.hl:SetAllPoints()
		cell.hl:SetColorTexture(1, 1, 1, 0.08)
		cell:SetScript("OnEnter", CellTooltip)
		cell:SetScript("OnLeave", GameTooltip_Hide)
		cells[i] = cell
	end
	return cell
end

local function GetLabel(i)
	local fs = labels[i]
	if not fs then
		fs = window:CreateFontString(nil, "OVERLAY")
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
		labels[i] = fs
	end
	return fs
end

local function SavePosition()
	local point, _, rel, x, y = window:GetPoint()
	Store().point = { point, rel, x, y }
end

local function CreateWindow()
	window = CreateFrame("Frame", "VT_LockoutsWindow", E.UIParent)
	window:SetFrameStrata("HIGH")
	window:SetTemplate("Transparent")
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		SavePosition()
	end)
	local pt = Store().point
	if pt then
		window:SetPoint(pt[1], E.UIParent, pt[2], pt[3], pt[4])
	else
		window:SetPoint("CENTER")
	end
	window:Hide()

	window.title = window:CreateFontString(nil, "OVERLAY")
	Font(window.title, DB().fontSize + 2)
	window.title:SetPoint("TOPLEFT", 8, -7)
	window.title:SetText("Lockouts")

	window.hint = window:CreateFontString(nil, "OVERLAY")
	Font(window.hint, math.max(8, DB().fontSize - 2))
	window.hint:SetPoint("BOTTOMRIGHT", -8, 6)
	window.hint:SetTextColor(0.5, 0.5, 0.5)

	window.close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
	window.close:SetPoint("TOPRIGHT", 2, 2)
	E:GetModule("Skins"):HandleCloseButton(window.close)

	-- character columns scroll sideways (mouse wheel) when there are more than maxColumns
	local scroll = CreateFrame("ScrollFrame", nil, window)
	scroll.child = CreateFrame("Frame", nil, scroll)
	scroll:SetScrollChild(scroll.child)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local max = math.max(0, self.child:GetWidth() - self:GetWidth())
		local h = math.min(max, math.max(0, self:GetHorizontalScroll() - delta * DB().columnWidth))
		self:SetHorizontalScroll(h)
	end)
	window.scroll = scroll
end

local function Layout()
	if not (window and window:IsShown()) then return end
	local cfg = DB()
	local chars = VisibleChars()
	local rowH, colW, labelW = cfg.rowHeight, cfg.columnWidth, cfg.labelWidth
	Font(window.title, cfg.fontSize + 2)
	Font(window.hint, math.max(8, cfg.fontSize - 2))

	-- rows: { label, cellFn(c) -> text, tipFn }
	local rows = {}
	rows[#rows + 1] = {
		label = "",
		cell = function(c)
			local text = ClassHex(c.class) .. (c.name or "?") .. "|r"
			if VaultWaiting(c) then text = "|TInterface\\Icons\\INV_Misc_Lockbox_1:0|t " .. text end
			return text,
				function(tt)
					tt:AddLine(ClassHex(c.class) .. (c.name or "?") .. "|r - " .. (c.realm or ""))
					tt:AddLine(("Level %d"):format(c.level or 0), 0.8, 0.8, 0.8)
					if VaultWaiting(c) then
						tt:AddLine("Great Vault rewards waiting", 0.3, 0.9, 0.3)
					end
					if c.updated then
						tt:AddLine("Updated " .. date("%d/%m %H:%M", c.updated), 0.5, 0.5, 0.5)
					end
				end
		end,
	}
	if cfg.showKey then
		rows[#rows + 1] = {
			label = "Keystone",
			cell = function(c)
				if not (c.key and ThisWeek(c)) then return "|cff555555-|r" end
				local name = C_ChallengeMode.GetMapUIInfo(c.key.mapID) or "?"
				return ("|cffffd100%d|r %s"):format(c.key.level, ShortName(name)),
					function(tt) tt:AddLine(("%s +%d"):format(name, c.key.level), 1, 1, 1) end
			end,
		}
	end
	if cfg.showVault then
		for _, vt in ipairs(VAULT_TYPES) do
			rows[#rows + 1] = {
				label = vt.label,
				cell = function(c)
					local slots = ThisWeek(c) and c.vault and c.vault[vt.key]
					if not (slots and #slots > 0) then return "|cff555555-|r" end
					local parts = {}
					for i, s in ipairs(slots) do
						parts[i] = SlotText(vt.key, s)
					end
					return table.concat(parts, " "),
						function(tt)
							tt:AddLine(vt.label, 1, 1, 1)
							for i, s in ipairs(slots) do
								local done = s.progress >= s.threshold
								local r, g, b =
									done and 0.3 or 0.7, done and 0.9 or 0.7, done and 0.3 or 0.7
								tt:AddDoubleLine(
									("Slot %d: %d/%d"):format(
										i,
										math.min(s.progress, s.threshold),
										s.threshold
									),
									done and SlotReward(vt.key, s) or "",
									r,
									g,
									b,
									r,
									g,
									b
								)
							end
						end
				end,
			}
		end
	end

	-- instance rows: any visible char saved to it
	local instances, order = {}, {}
	for _, entry in ipairs(chars) do
		for key, inst in pairs(ActiveSaves(entry.c)) do
			if (inst.isRaid and cfg.showRaids) or (not inst.isRaid and cfg.showDungeons) then
				if not instances[key] then
					instances[key] = inst
					order[#order + 1] = key
				end
			end
		end
	end
	table.sort(order, function(a, b)
		local ia, ib = instances[a], instances[b]
		if ia.isRaid ~= ib.isRaid then return ia.isRaid end
		return ia.name < ib.name
	end)
	for _, key in ipairs(order) do
		local inst = instances[key]
		rows[#rows + 1] = {
			label = (inst.isRaid and "|cffff9933" or "|cff66ccff") .. inst.name .. "|r",
			cell = function(c)
				local mine = ActiveSaves(c)[key]
				if not mine then return "" end
				local parts = {}
				local sorted = DiffSorted(mine.diffs)
				for _, e in ipairs(sorted) do
					local d = e.d
					local letter = inst.isRaid and (DIFF_LETTER[e.id] or "") or ""
					parts[#parts + 1] = ("%s%d/%d%s|r"):format(
						ProgressHex(d.killed, d.total),
						d.killed,
						d.total,
						letter
					)
				end
				return table.concat(parts, " "),
					function(tt)
						tt:AddLine(ClassHex(c.class) .. (c.name or "?") .. "|r - " .. inst.name)
						for _, e in ipairs(sorted) do
							local d = e.d
							tt:AddLine(" ")
							tt:AddDoubleLine(
								d.name or "",
								("%d/%d"):format(d.killed, d.total),
								1,
								0.82,
								0,
								1,
								1,
								1
							)
							for _, boss in ipairs(d.bosses or {}) do
								if boss.killed then
									tt:AddLine(boss.name, 0.3, 0.9, 0.3)
								else
									tt:AddLine(boss.name, 0.95, 0.3, 0.3)
								end
							end
							local left = d.expires - time()
							if left > 0 then
								tt:AddLine("Resets in " .. SecondsToTime(left, true), 0.5, 0.5, 0.5)
							end
						end
					end
			end,
		}
	end

	-- place labels + cells
	local top = -26
	local nCols = #chars
	local visibleCols = math.max(1, math.min(nCols, cfg.maxColumns))
	local scroll = window.scroll
	scroll:ClearAllPoints()
	scroll:SetPoint("TOPLEFT", window, "TOPLEFT", 8 + labelW, top)
	scroll:SetSize(visibleCols * colW, #rows * rowH)
	scroll.child:SetSize(math.max(1, nCols * colW), #rows * rowH)
	scroll:SetHorizontalScroll(
		math.min(scroll:GetHorizontalScroll(), math.max(0, (nCols - visibleCols) * colW))
	)

	local li, ci = 0, 0
	for r, row in ipairs(rows) do
		li = li + 1
		local fs = GetLabel(li)
		Font(fs)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", window, "TOPLEFT", 8, top - (r - 1) * rowH)
		fs:SetSize(labelW - 6, rowH)
		fs:SetText(row.label)
		fs:Show()
		for col, entry in ipairs(chars) do
			ci = ci + 1
			local cell = GetCell(ci)
			Font(cell.text)
			cell:ClearAllPoints()
			cell:SetPoint("TOPLEFT", scroll.child, "TOPLEFT", (col - 1) * colW, -(r - 1) * rowH)
			cell:SetSize(colW, rowH)
			local text, tip = row.cell(entry.c)
			cell.text:SetText(text or "")
			cell.tip = tip
			cell:Show()
		end
	end
	for i = li + 1, #labels do
		labels[i]:Hide()
	end
	for i = ci + 1, #cells do
		cells[i]:Hide()
		cells[i].tip = nil
	end

	window.hint:SetText(
		nCols > visibleCols and "Mouse wheel: scroll characters"
			or (nCols == 0 and "No character to show yet (see options)" or "")
	)
	window:SetSize(16 + labelW + visibleCols * colW, 26 + math.max(1, #rows) * rowH + 22)
end

local function Toggle()
	if not DB().enable then
		E:Print("Lockouts is turned off (ValuTools > Lockouts).")
		return
	end
	if not window then CreateWindow() end
	if window:IsShown() then
		window:Hide()
	else
		local ok, err = pcall(Scan)
		if not ok then VT:DebugPrint("lockouts", "Lockouts scan: " .. tostring(err)) end
		window:Show()
		Layout()
	end
end
VT:RegisterCommand({
	name = "saved",
	aliases = { "lockouts" },
	desc = "toggle the Lockouts panel",
	inCombat = true,
	func = Toggle,
})

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local scanQueued = false
local function QueueScan(delay)
	if scanQueued then return end
	scanQueued = true
	C_Timer.After(delay or 1, function()
		scanQueued = false
		local ok, err = pcall(Scan)
		if not ok then
			VT:DebugPrint("lockouts", "Lockouts scan: " .. tostring(err))
			return
		end
		if window and window:IsShown() then Layout() end
	end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
	if
		event == "BOSS_KILL"
		or event == "ENCOUNTER_END"
		or event == "CHALLENGE_MODE_COMPLETED"
		or event == "PLAYER_ENTERING_WORLD"
	then
		RequestRaidInfo()
		QueueScan(event == "PLAYER_ENTERING_WORLD" and 3 or 2)
	else
		QueueScan(1)
	end
end)

local EVENTS = {
	"PLAYER_ENTERING_WORLD",
	"UPDATE_INSTANCE_INFO",
	"WEEKLY_REWARDS_UPDATE",
	"BAG_UPDATE_DELAYED",
	"CHALLENGE_MODE_COMPLETED",
	"CHALLENGE_MODE_MAPS_UPDATE",
	"BOSS_KILL",
	"ENCOUNTER_END",
	"PLAYER_LEVEL_UP",
}

local function FullUpdate()
	local on = DB().enable
	for _, ev in ipairs(EVENTS) do
		if on then
			events:RegisterEvent(ev)
		else
			events:UnregisterEvent(ev)
		end
	end
	if on then
		RequestRaidInfo()
		QueueScan(1)
	elseif window then
		window:Hide()
	end
	if window and window:IsShown() then Layout() end
end

---------------------------------------------------------------------------
-- Datatext: click opens the panel
---------------------------------------------------------------------------
-- registered at file load, before ElvUI builds its datatext panels
do
	local DT = E:GetModule("DataTexts")
	DT:RegisterDatatext(
		"VT_Lockouts",
		"ValuTools",
		nil,
		function(self) self.text:SetText("Lockouts") end,
		nil,
		function() Toggle() end,
		function(self)
			DT.tooltip:ClearLines()
			DT.tooltip:AddLine("Lockouts")
			DT.tooltip:AddLine("Click: open the lockouts panel", 0.7, 0.7, 0.7)
			DT.tooltip:Show()
		end,
		nil,
		"ValuTools Lockouts"
	)
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local function Options(args)
	local function get(key)
		return function() return DB()[key] end
	end
	local function set(key)
		return function(_, value)
			DB()[key] = value
			FullUpdate()
		end
	end
	local function disabled() return not DB().enable end
	local layout = (VT.LootCouncil and VT.LootCouncil.LayoutOptions) or function(a) return a end

	local charArgs = {
		desc = VT:OptDesc(
			"Every character that logged in with this module on. Show: a column when it has a save, vault progress or a "
				.. "key. Always Show: a column even with nothing. Hide: never. The arrows set the column order (1 = leftmost).",
			0
		),
	}
	local Registry = LibStub("AceConfigRegistry-3.0")
	local function position(key)
		for pos, k in ipairs(CharOrder()) do
			if k == key then return pos end
		end
		return 0
	end
	local function move(key, delta)
		local order = CharOrder()
		local cur = position(key)
		local to = cur + delta
		if to < 1 or to > #order then return end
		order[cur], order[to] = order[to], order[cur]
		Store().order = order
		FullUpdate()
		Registry:NotifyChange("ElvUI")
	end
	local arrow = E.Media.Textures.ArrowUp -- ElvUI ships only an up arrow; down is it flipped
	for i, key in ipairs(CharOrder()) do
		local c = Store().chars[key]
		-- one inline group per character: always its own line, whatever the panel width
		charArgs["char" .. i] = {
			order = function() return position(key) end,
			type = "group",
			inline = true,
			name = function()
				return ("%d. %s%s|r - %s"):format(
					position(key),
					ClassHex(c.class),
					c.name or key,
					c.realm or ""
				)
			end,
			hidden = function() return Store().chars[key] == nil end,
			args = {
				up = VT:OptExecute(
					"",
					"Move left (earlier column)",
					3,
					function() move(key, -1) end,
					{
						image = arrow,
						imageWidth = 16,
						imageHeight = 16,
						width = 0.2,
						disabled = function() return disabled() or position(key) <= 1 end,
					}
				),
				down = VT:OptExecute(
					"",
					"Move right (later column)",
					4,
					function() move(key, 1) end,
					{
						image = arrow,
						imageCoords = { 0, 1, 1, 0 },
						imageWidth = 16,
						imageHeight = 16,
						width = 0.2,
						disabled = function() return disabled() or position(key) == #CharOrder() end,
					}
				),
				mode = VT:OptSelect(
					"",
					nil,
					1,
					{ SHOW = "Show", HIDE = "Hide", ALWAYS = "Always Show" },
					function() return Store().display[key] or "SHOW" end,
					function(_, value)
						Store().display[key] = value
						FullUpdate()
					end,
					{ disabled = disabled }
				),
				forget = VT:OptExecute(
					"Forget",
					"Delete this character's data. It comes back the next time it logs in.",
					2,
					function()
						Store().chars[key] = nil
						Store().display[key] = nil
						FullUpdate()
					end,
					{ disabled = function() return disabled() or key == myKey end, confirm = true }
				),
			},
		}
	end

	args.lockouts = {
		order = 108,
		type = "group",
		childGroups = "tab",
		name = VT:TabIcon("Lockouts", ICONS .. "Lockouts.tga"),
		args = {
			general = {
				order = 1,
				type = "group",
				name = "General",
				args = layout({
					header = VT:OptHeader("Lockouts", 0),
					desc = VT:OptDesc(
						"One column per character: keystone, Great Vault and instance lockouts (raids by difficulty, Mythic dungeons). "
							.. "Hover an instance to see which bosses are dead. Open it with /vt saved or the 'ValuTools Lockouts' datatext. A "
							.. "character shows up after it logged in once with this on.",
						1
					),
					enable = VT:OptToggle("Enable", nil, 2, get("enable"), set("enable")),
					open = VT:OptExecute("Open Panel", nil, 3, Toggle, { disabled = disabled }),
					rows = VT:OptHeader("Rows", 10),
					showKey = VT:OptToggle(
						"Keystone",
						nil,
						11,
						get("showKey"),
						set("showKey"),
						{ disabled = disabled }
					),
					showVault = VT:OptToggle(
						"Great Vault",
						nil,
						12,
						get("showVault"),
						set("showVault"),
						{ disabled = disabled }
					),
					showRaids = VT:OptToggle(
						"Raids",
						nil,
						13,
						get("showRaids"),
						set("showRaids"),
						{ disabled = disabled }
					),
					showDungeons = VT:OptToggle(
						"Mythic Dungeons",
						nil,
						14,
						get("showDungeons"),
						set("showDungeons"),
						{ disabled = disabled }
					),
					size = VT:OptHeader("Size", 20),
					fontSize = VT:OptSlider(
						"Font Size",
						nil,
						21,
						8,
						20,
						1,
						get("fontSize"),
						set("fontSize"),
						{ disabled = disabled }
					),
					labelWidth = VT:OptSlider(
						"Label Width",
						nil,
						22,
						80,
						300,
						1,
						get("labelWidth"),
						set("labelWidth"),
						{ disabled = disabled }
					),
					columnWidth = VT:OptSlider(
						"Column Width",
						nil,
						23,
						50,
						200,
						1,
						get("columnWidth"),
						set("columnWidth"),
						{ disabled = disabled }
					),
					rowHeight = VT:OptSlider(
						"Row Height",
						nil,
						24,
						12,
						30,
						1,
						get("rowHeight"),
						set("rowHeight"),
						{ disabled = disabled }
					),
					maxColumns = VT:OptSlider(
						"Visible Columns",
						"More characters than this scroll with the mouse wheel.",
						25,
						1,
						25,
						1,
						get("maxColumns"),
						set("maxColumns"),
						{
							disabled = disabled,
						}
					),
				}),
			},
			characters = {
				order = 2,
				type = "group",
				name = "Characters",
				args = charArgs,
			},
		},
	}
end

VT:RegisterSubModule({
	debugKey = "lockouts",
	debugLabel = "Lockouts",
	init = function()
		myKey = E.myname .. "-" .. E.myrealm
		FullUpdate()
	end,
	update = function() QueueScan(1) end,
	options = Options,
})
