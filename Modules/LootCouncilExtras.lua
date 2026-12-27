local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local LC = VT.LootCouncil

-- Loot Council: the options both RCLootCouncil and SimpleLootCouncil have on top of the basics.
--   Lead:    item groups with their own buttons, whisper answers, award reasons, auto award,
--            award later, ignore list, auto start / end, item sorting and announcements, rolls,
--            the "use the loot council in this raid?" prompt.
--   Raider:  hide the window in combat, block trades while a session runs.
--   History: recent awards on hover, pruning, attendance, CSV / TSV export.
-- Written for this module (no code from either addon). Options are added by LC:Extra*Options.

---------------------------------------------------------------------------
-- Item groups (type codes): which button set an item uses
---------------------------------------------------------------------------
local TYPE_LABELS = {
	INVTYPE_HEAD = _G.INVTYPE_HEAD,
	INVTYPE_NECK = _G.INVTYPE_NECK,
	INVTYPE_SHOULDER = _G.INVTYPE_SHOULDER,
	INVTYPE_CLOAK = _G.INVTYPE_CLOAK,
	INVTYPE_CHEST = _G.INVTYPE_CHEST,
	INVTYPE_WRIST = _G.INVTYPE_WRIST,
	INVTYPE_HAND = _G.INVTYPE_HAND,
	INVTYPE_WAIST = _G.INVTYPE_WAIST,
	INVTYPE_LEGS = _G.INVTYPE_LEGS,
	INVTYPE_FEET = _G.INVTYPE_FEET,
	INVTYPE_FINGER = _G.INVTYPE_FINGER,
	INVTYPE_TRINKET = _G.INVTYPE_TRINKET,
	WEAPON = _G.WEAPON,
	TOKEN = "Armor Token",
	PETS = _G.PETS,
	MOUNTS = _G.MOUNTS,
	BAGSLOT = _G.BAGSLOT,
	RECIPE = _G.AUCTION_CATEGORY_RECIPES or "Recipes",
	SPECIAL = "Special Effects",
}
LC.TYPE_LABELS = TYPE_LABELS

local WEAPON_SLOTS = {
	INVTYPE_2HWEAPON = true,
	INVTYPE_WEAPONMAINHAND = true,
	INVTYPE_WEAPONOFFHAND = true,
	INVTYPE_WEAPON = true,
	INVTYPE_THROWN = true,
	INVTYPE_RANGED = true,
	INVTYPE_RANGEDRIGHT = true,
	INVTYPE_HOLDABLE = true,
}
local TRIGGERS =
	{ _G.ITEM_SPELL_TRIGGER_ONUSE, _G.ITEM_SPELL_TRIGGER_ONPROC, _G.ITEM_SPELL_TRIGGER_ONEQUIP }

local function HasSpecialEffect(link)
	local data = C_TooltipInfo and C_TooltipInfo.GetHyperlink(link)
	for _, line in ipairs(data and data.lines or {}) do
		local text = line.leftText
		if text and not issecretvalue(text) then
			for _, trigger in ipairs(TRIGGERS) do
				if trigger and text:find(trigger, 1, true) == 1 then return true end
			end
		end
	end
	return false
end

-- The group code of an item for our lead settings, "default" when its group has no buttons.
function LC:TypeCodeFor(link)
	local enabled = self:LeadDB().enabledButtons
	if not next(enabled) or not link then return "default" end
	local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(link)
	if not classID then return "default" end
	local Misc = Enum.ItemMiscellaneousSubclass
	local code
	if
		enabled.PETS
		and classID == Enum.ItemClass.Miscellaneous
		and subclassID == Misc.CompanionPet
	then
		code = "PETS"
	elseif
		enabled.MOUNTS
		and classID == Enum.ItemClass.Miscellaneous
		and subclassID == Misc.Mount
	then
		code = "MOUNTS"
	elseif
		enabled.TOKEN
		and classID == Enum.ItemClass.Reagent
		and subclassID == Enum.ItemReagentSubclass.ContextToken
	then
		code = "TOKEN"
	elseif enabled.BAGSLOT and classID == Enum.ItemClass.Container then
		code = "BAGSLOT"
	elseif enabled.RECIPE and classID == Enum.ItemClass.Recipe then
		code = "RECIPE"
	elseif enabled.WEAPON and WEAPON_SLOTS[equipLoc] then
		code = "WEAPON"
	elseif enabled.INVTYPE_CHEST and equipLoc == "INVTYPE_ROBE" then
		code = "INVTYPE_CHEST"
	elseif equipLoc and enabled[equipLoc] then
		code = equipLoc
	elseif enabled.SPECIAL and C_Item.IsEquippableItem(link) and HasSpecialEffect(link) then
		code = "SPECIAL"
	end
	return code or "default"
end

-- Our lead buttons and answers for a group (the default set when it has none).
function LC:LeadButtonSet(code, db)
	db = db or self:LeadDB()
	if code and code ~= "default" and db.enabledButtons[code] and db.typeButtons[code] then
		local buttons, responses = db.typeButtons[code], db.typeResponses[code] or {}
		local list = {}
		for i = 1, buttons.numButtons or 1 do
			local b, r = buttons[i] or {}, responses[i] or {}
			list[i] = {
				text = b.text or ("Button " .. i),
				requireNotes = b.requireNotes,
				whisperKey = b.whisperKey,
				answer = r.text or b.text,
				color = r.color or { 1, 1, 1, 1 },
			}
		end
		return list
	end
	local list = {}
	for i = 1, db.numButtons do
		local b, r = db.buttons[i], db.responses[i]
		list[i] = {
			text = b.text,
			requireNotes = b.requireNotes,
			whisperKey = b.whisperKey,
			answer = r.text,
			color = r.color,
		}
	end
	return list
end

-- `db`: the rules to look in, those we lead with by default (options pass the ones being edited).
function LC:EnsureTypeSet(code, db)
	if not db.typeButtons[code] then
		local defaults, answers = LC.DefaultButtons(), LC.DefaultResponses()
		local buttons, responses = { numButtons = db.numButtons }, {}
		for i = 1, LC.MAX_BUTTONS do
			buttons[i] = CopyTable(db.buttons[i] or defaults[i])
			responses[i] = CopyTable(db.responses[i] or answers[i])
		end
		db.typeButtons[code], db.typeResponses[code] = buttons, responses
	end
	return db.typeButtons[code], db.typeResponses[code]
end

---------------------------------------------------------------------------
-- Lead loot intake: ignore list, auto award, award later, auto start
---------------------------------------------------------------------------
local function NameList(text)
	local list = {}
	for name in (text or ""):gmatch("[^\n,]+") do
		name = LC:NormalizeName(strtrim(name))
		if name then list[#list + 1] = name end
	end
	return list
end

local function FirstPresent(text)
	for _, name in ipairs(NameList(text)) do
		if LC:UnitOf(name) then return name end
	end
end

function LC:IsIgnored(link)
	local id = self.ItemID(link)
	return id and self:LeadDB().ignoredItems[id] or false
end

-- Hands out an item without a session (auto award): announce, history, trade queue.
function LC:AwardOutright(link, winner, reasonIndex)
	local reason = self:LeadDB().awardReasons[reasonIndex] or self:LeadDB().awardReasons[1]
	local item = { link = link, boss = self.lastBoss, session = 0, candidates = {} }
	self:PrepareItem(item)
	local info = { text = reason.text, color = reason.color }
	self:AnnounceAward(winner, link, info.text)
	if reason.log ~= false then
		local entry = self:BuildHistoryEntry(item, winner, info, nil, true)
		local adapter = self:LeadAdapter()
		if adapter.SendHistory then
			adapter:SendHistory(winner, entry)
		else
			self:AddHistory(winner, entry)
		end
	end
	if winner ~= self:PlayerName() then
		local trade = self:GlobalDB().trade
		trade[#trade + 1] = { link = link, winner = winner, time = time() }
	end
	self:Print(
		("Auto awarded %s to %s (%s)."):format(link, self:ClassColoredName(winner), info.text)
	)
	self:Refresh()
end

local autoStartPending = false

local function QueueAutoStart()
	if autoStartPending then return end
	autoStartPending = true
	C_Timer.After(3, function()
		autoStartPending = false
		if LC:LeadDB().autoStart and LC:IsLead() and #LC.leadItems > 0 then
			LC:StartLeadSession()
		end
	end)
end

-- An item the lead looted (or a raider reported as tradable). Returns true if it was taken care of.
function LC:TakeLeadLoot(link, owner)
	local db = self:LeadDB()
	if self:IsIgnored(link) then return true end
	local _, _, quality = C_Item.GetItemInfo(link)
	local bind = select(14, C_Item.GetItemInfo(link))
	if db.autoAwardBoE and bind == Enum.ItemBind.OnEquip and not owner then
		local winner = FirstPresent(db.autoAwardBoETo)
		if winner then
			self:AwardOutright(link, winner, db.autoAwardBoEReason)
			return true
		end
	end
	if
		db.autoAward
		and quality
		and quality >= db.autoAwardLowerThreshold
		and quality <= db.autoAwardUpperThreshold
		and not owner
	then
		local winner = FirstPresent(db.autoAwardTo)
		if winner then
			self:AwardOutright(link, winner, db.autoAwardReason)
			return true
		end
	end
	if db.awardLater and not owner then
		self:AddLater(link)
		return true
	end
	if db.autoStart then QueueAutoStart() end
	return false
end

-- "Award later": items kept in the lead's bags to hand out another time (saved across reloads).
function LC:LaterList() return self:GlobalDB().later end

function LC:AddLater(link)
	local later = self:LaterList()
	later[#later + 1] = { link = link, boss = self.lastBoss, time = time() }
	self:Print(("%s kept to award later (Lead tab)."):format(link))
	self:Refresh()
end

function LC:LaterToList(index)
	local entry = tremove(self:LaterList(), index)
	if entry then
		local item = self:AddLeadItem(entry.link, nil, true)
		if item then item.boss = entry.boss end
	end
	self:Refresh()
end

function LC:RemoveLater(index)
	tremove(self:LaterList(), index)
	self:Refresh()
end

-- Item order for a new session: weapons and armor by slot, then by item level (RCLC "sortItems").
local SLOT_ORDER = {}
for i, code in ipairs({
	"INVTYPE_HEAD",
	"INVTYPE_NECK",
	"INVTYPE_SHOULDER",
	"INVTYPE_CLOAK",
	"INVTYPE_CHEST",
	"INVTYPE_ROBE",
	"INVTYPE_WRIST",
	"INVTYPE_HAND",
	"INVTYPE_WAIST",
	"INVTYPE_LEGS",
	"INVTYPE_FEET",
	"INVTYPE_FINGER",
	"INVTYPE_TRINKET",
	"INVTYPE_2HWEAPON",
	"INVTYPE_WEAPON",
	"INVTYPE_WEAPONMAINHAND",
	"INVTYPE_WEAPONOFFHAND",
	"INVTYPE_SHIELD",
	"INVTYPE_HOLDABLE",
	"INVTYPE_RANGED",
	"INVTYPE_RANGEDRIGHT",
}) do
	SLOT_ORDER[code] = i
end

function LC:SortLeadItems(items)
	if not self:LeadDB().sortItems then return items end
	local function key(item)
		local _, _, _, equipLoc = C_Item.GetItemInfoInstant(item.link)
		return SLOT_ORDER[equipLoc] or 99, C_Item.GetDetailedItemLevelInfo(item.link) or 0
	end
	table.sort(items, function(a, b)
		local sa, la = key(a)
		local sb, lb = key(b)
		if sa ~= sb then return sa < sb end
		return la > lb
	end)
	return items
end

---------------------------------------------------------------------------
-- Announcements
---------------------------------------------------------------------------
local CHANNELS = {
	group = "Group (raid or party)",
	RAID = _G.RAID,
	RAID_WARNING = _G.RAID_WARNING,
	PARTY = _G.PARTY,
	GUILD = _G.GUILD,
	OFFICER = _G.OFFICER,
	SAY = _G.SAY,
	WHISPER = "Whisper the winner",
	NONE = _G.NONE,
}
LC.ANNOUNCE_CHANNELS = CHANNELS

function LC:SendAnnouncement(text, channel, target)
	if not text or text == "" or channel == "NONE" or self.restricted then return end
	if channel == "group" then channel = self:GroupChannel() end
	if
		channel == "RAID_WARNING"
		and not (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player"))
	then
		channel = self:GroupChannel()
	end
	if not channel then return end
	pcall(SendChatMessage, text, channel, nil, channel == "WHISPER" and target or nil)
end

local function Fill(text, values)
	return (
		text:gsub(
			"&(%a)",
			function(k) return values[k] ~= nil and tostring(values[k]) or ("&" .. k) end
		)
	)
end

function LC:AnnounceAward(winner, link, answer, ses, note, roll, owner)
	local db = self:LeadDB()
	if not db.announceAward then return end
	local ilvl = link and C_Item.GetDetailedItemLevelInfo(link)
	local values = {
		p = self:ShortName(winner),
		i = link or "",
		r = answer or "",
		s = ses or "",
		n = roll or "",
		l = ilvl or "",
		o = owner and self:ShortName(owner) or self:ShortName(self:PlayerName()),
		m = note or "",
	}
	self:SendAnnouncement(Fill(db.awardText, values), db.awardChannel, winner)
	if db.awardText2 ~= "" then
		self:SendAnnouncement(Fill(db.awardText2, values), db.awardChannel2, winner)
	end
end

function LC:AnnounceItems(items, firstSession)
	local db = self:LeadDB()
	if not db.announceItems then return end
	self:SendAnnouncement(db.announceText, db.announceChannel)
	for i, item in ipairs(items) do
		local ilvl = C_Item.GetDetailedItemLevelInfo(item.link)
		self:SendAnnouncement(
			Fill(
				db.announceItemString,
				{ s = (firstSession or 1) + i - 1, i = item.link, l = ilvl or "" }
			),
			db.announceChannel
		)
	end
end

---------------------------------------------------------------------------
-- Whisper answers (lead): "<item number or link> <keyword> [your item links]"
---------------------------------------------------------------------------
local function MatchButton(buttons, word)
	word = word:lower()
	for i, b in ipairs(buttons) do
		for key in (b.whisperKey or ""):gmatch("[^,%s]+") do
			if key:lower() == word then return i end
		end
	end
end

local function Whisper(target, text) LC:SendAnnouncement(text, "WHISPER", target) end

local function OnWhisper(msg, sender)
	if issecretvalue(msg) or issecretvalue(sender) then return end
	local db = LC:LeadDB()
	if not (db.acceptWhispers and LC:LeadsSession()) then return end
	local name = LC:NormalizeName(sender)
	if not (name and LC:UnitOf(name)) then return end
	local session = LC.session
	local lower = strtrim(msg):lower()
	if lower == "rchelp" or lower == "help" or lower == "!help" then
		Whisper(
			name,
			"[Loot Council] Whisper: <item number> <answer> [your equipped items]. Answers:"
		)
		for _, b in ipairs(LC:LeadButtonSet("default")) do
			Whisper(name, ("%s: %s"):format(b.text, b.whisperKey or ""))
		end
		Whisper(name, 'Whisper "items" for the list of items.')
		return
	end
	if lower == "rcitems" or lower == "items" or lower == "!items" then
		for ses, item in pairs(session.items) do
			if not item.awarded and not item.removed then
				Whisper(name, ("%d: %s"):format(ses, item.link or "?"))
			end
		end
		return
	end
	local first, rest = msg:match("^%s*(%S+)%s*(.*)$")
	local ses = tonumber(first)
	if not ses then
		for s, item in pairs(session.items) do
			if item.link and msg:find(item.link, 1, true) then
				ses, rest = s, msg:gsub(item.link:gsub("%p", "%%%0"), "", 1)
				break
			end
		end
	end
	local item = ses and session.items[ses]
	if not item or item.awarded then return end
	local word = rest and rest:match("^%s*([^|%s]+)")
	local buttons = LC:LeadButtonSet(item.typeCode)
	local response = word and (word:lower() == "pass" and "PASS" or MatchButton(buttons, word)) or 1
	if not response then return end
	local links = {}
	for link in (rest or ""):gmatch("|c.-|h|r") do
		links[#links + 1] = link
	end
	local c = LC:Candidate(ses, name)
	c.response = response
	c.note = "From a whisper"
	c.gear1, c.gear2 = links[1], links[2]
	if session.adapter.SetResponse then
		session.adapter:SetResponse(item, name, response, c.note, links[1], links[2])
	end
	local label = response == "PASS" and _G.PASS or buttons[response].answer
	Whisper(
		name,
		("[Loot Council] Recorded %s for %s."):format(label, item.link or ("item " .. ses))
	)
	LC:Print(
		("%s answered %s for %s by whisper."):format(
			LC:ClassColoredName(name),
			label,
			item.link or ses
		)
	)
	LC:Refresh()
end

---------------------------------------------------------------------------
-- Rolls (lead): random numbers for every candidate, or ask the group to /roll
---------------------------------------------------------------------------
function LC:RandomRolls(ses)
	if not self:LeadsSession() then return end
	local item = self.session.items[ses]
	if not item then return end
	local names = {}
	for name in pairs(item.candidates) do
		names[#names + 1] = name
	end
	table.sort(names)
	local pool = {}
	for i = 1, 100 do
		pool[i] = i
	end
	local rolls = {}
	for _, name in ipairs(names) do
		if #pool == 0 then break end
		rolls[name] = tremove(pool, math.random(#pool))
		item.candidates[name].roll = rolls[name]
	end
	local adapter = self.session.adapter
	if adapter.SendRolls then adapter:SendRolls(item, rolls, names) end
	self:Refresh()
end

function LC:RequestRolls(ses)
	if not self:LeadsSession() then return end
	local item = self.session.items[ses]
	if not item then return end
	for _, c in pairs(item.candidates) do
		c.roll = nil
	end
	local adapter = self.session.adapter
	if adapter.RequestRolls then adapter:RequestRolls(item) end
	self:Print(("Asked everyone to roll for %s."):format(item.link or ses))
	self:Refresh()
end

---------------------------------------------------------------------------
-- "Use the loot council?" prompt when you lead a raid (RCLC usage / SLC raid prompt)
---------------------------------------------------------------------------
LC.leadChoice = nil -- true / false for this group, nil = not asked yet
local promptChoices = {} -- protocol keys behind button1 and button3 of the prompt shown

local function ChooseLead(key)
	LC.leadChoice = true
	LC.leadProtocol = key
	LC:OnLeadAccepted()
end

-- One session runs in one protocol, so when both could be led the prompt asks which one:
-- button1 is the Lead tab's default protocol, button3 the other, button2 is No.
E.PopupDialogs.VT_LOOTCOUNCIL_USAGE = {
	text = "",
	button1 = _G.YES,
	button2 = _G.NO,
	OnAccept = function() ChooseLead(promptChoices[1]) end,
	OnAlt = function() ChooseLead(promptChoices[2]) end,
	OnCancel = function() LC.leadChoice = false end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

function LC:OnLeadAccepted()
	local adapter = self:LeadAdapter()
	if adapter and adapter.OnLeadAccepted then adapter:OnLeadAccepted() end
	self:Refresh()
end

-- Whether leading is allowed by the usage setting (asks once per group when needed).
function LC:LeadAllowed()
	local usage = self:LeadDB().usage
	if usage == "never" then return false end
	if usage == "always" then return true end
	return self.leadChoice == true
end

-- The popup text goes through format(): a % in a set name must be doubled.
local function RulesLine(protocol)
	local name = LC:ActiveRuleSet(protocol).name:gsub("%%", "%%%%")
	return ("%s: %s"):format(LC.adapters[protocol].label, name)
end

local function CheckUsagePrompt()
	if not IsInGroup() then
		LC.leadChoice, LC.leadProtocol = nil, nil
		return
	end
	if LC:LeadDB().usage ~= "ask" or LC.leadChoice ~= nil then return end
	local keys = LC:LeadableAdapters()
	if #keys == 0 then return end
	LC.leadChoice = false -- until answered
	local dialog = E.PopupDialogs.VT_LOOTCOUNCIL_USAGE
	promptChoices[1], promptChoices[2] = keys[1], keys[2]
	if keys[2] then
		dialog.text = ("You lead this group. Run the Loot Council? Pick the addon your raiders use.\n\n%s\n%s"):format(
			RulesLine(keys[1]),
			RulesLine(keys[2])
		)
		dialog.button1 = LC.adapters[keys[1]].label
		dialog.button3 = LC.adapters[keys[2]].label
	else
		dialog.text = ("You lead this group. Use the Loot Council to hand out loot?\n\n%s"):format(
			RulesLine(keys[1])
		)
		dialog.button1 = _G.YES
		dialog.button3 = nil
	end
	E:StaticPopup_Show("VT_LOOTCOUNCIL_USAGE")
end

---------------------------------------------------------------------------
-- Raider: hide in combat, block trades during a session
---------------------------------------------------------------------------
local hiddenByCombat = false

local function OnCombat(entering)
	local window = LC.window
	if not (window and LC:DB().minimizeInCombat) then return end
	if entering and window:IsShown() then
		hiddenByCombat = true
		window:Hide()
	elseif not entering and hiddenByCombat then
		hiddenByCombat = false
		window:Show()
	end
end

-- Returns true if the trade was refused.
function LC:BlockTrade(target)
	if not self:DB().blockTradesInVoting then return false end
	local session = self.session
	if not session or session.ended or self:LeadsSession() then return false end
	local lead = session.adapter.Lead and session.adapter:Lead()
	if target and target == lead then return false end
	CancelTrade()
	self:Print(
		("Refused a trade from %s while the loot council votes (Options > Loot Council)."):format(
			self:ShortName(target)
		)
	)
	return true
end

---------------------------------------------------------------------------
-- History: pruning, attendance, more info, export
---------------------------------------------------------------------------
local function EntryTime(entry)
	local y, m, d = (entry.date or ""):match("(%d+)/(%d+)/(%d+)")
	if not y then return nil end
	return time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
end

function LC:PruneHistory()
	local days = self:DB().historyPruneDays
	if not days or days <= 0 then return 0 end
	local limit, removed = time() - days * 86400, 0
	for name, list in pairs(self:History()) do
		for i = #list, 1, -1 do
			local t = EntryTime(list[i])
			if t and t < limit then
				tremove(list, i)
				removed = removed + 1
			end
		end
		if #list == 0 then self:History()[name] = nil end
	end
	return removed
end

-- Who was in the raid for each boss kill (SimpleLootCouncil's attendance / encounter log).
local function RecordAttendance(boss)
	if not LC:DB().recordAttendance or not IsInRaid() then return end
	local members = {}
	for name in LC:GroupIterator() do
		members[#members + 1] = name
	end
	local instance, _, difficultyID = GetInstanceInfo()
	local log = LC:GlobalDB().attendance
	local entry = {
		boss = boss,
		instance = instance,
		difficultyID = difficultyID,
		date = date("%Y/%m/%d %H:%M"),
		members = members,
	}
	log[#log + 1] = entry
	for _, adapter in pairs(LC.adapters) do
		if adapter.SendAttendance then adapter:SendAttendance(entry, nil, true) end
	end
end

-- Attendance count per player over the log, and the number of kills recorded.
function LC:AttendanceCounts()
	local counts, kills = {}, 0
	for _, entry in ipairs(self:GlobalDB().attendance) do
		kills = kills + 1
		for _, name in ipairs(entry.members or {}) do
			counts[name] = (counts[name] or 0) + 1
		end
	end
	return counts, kills
end

-- The last few awards of a player, for the candidate tooltip.
function LC:RecentAwards(name, count)
	local list = {}
	for _, entry in ipairs(self:History()[name] or {}) do
		list[#list + 1] = entry
	end
	table.sort(
		list,
		function(a, b) return (a.date or "") .. (a.time or "") > (b.date or "") .. (b.time or "") end
	)
	local out = {}
	for i = 1, math.min(count or 5, #list) do
		out[i] = list[i]
	end
	return out, #list
end

local function CsvField(value, sep)
	value = tostring(value or "")
		:gsub("|c%x%x%x%x%x%x%x%x", "")
		:gsub("|r", "")
		:gsub("|H.-|h(.-)|h", "%1")
	if value:find(sep, 1, true) or value:find('"', 1, true) or value:find("\n", 1, true) then
		value = '"' .. value:gsub('"', '""') .. '"'
	end
	return value
end

-- The loot history as CSV (sep ",") or TSV (sep "\t"), optionally only one player's.
function LC:HistoryExport(sep, onlyName)
	sep = sep or ","
	local header = {
		"player",
		"date",
		"time",
		"item",
		"itemID",
		"boss",
		"instance",
		"response",
		"votes",
		"note",
		"class",
		"owner",
	}
	local lines = { table.concat(header, sep) }
	for name, list in pairs(self:History()) do
		if not onlyName or name == onlyName then
			for _, e in ipairs(list) do
				local row = {
					name,
					e.date,
					e.time,
					e.lootWon,
					self.ItemID(e.lootWon),
					e.boss,
					e.instance,
					e.response,
					e.votes,
					e.note,
					e.class,
					e.owner,
				}
				for i, v in ipairs(row) do
					row[i] = CsvField(v, sep)
				end
				lines[#lines + 1] = table.concat(row, sep)
			end
		end
	end
	return table.concat(lines, "\n")
end

E.PopupDialogs.VT_LOOTCOUNCIL_EXPORT = {
	text = "Loot history (Ctrl+C to copy):",
	button1 = _G.CLOSE,
	hasEditBox = 1,
	editBoxWidth = 350,
	maxLetters = 0, -- 0 = no limit (ElvUI keeps the last dialog limit otherwise)
	maxBytes = 0,
	OnShow = function(self, data)
		local box = self.editBox or self.EditBox
		box:SetText(data or "")
		box:HighlightText()
		box:SetFocus()
	end,
	EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

function LC:ShowExport(sep, onlyName)
	E:StaticPopup_Show("VT_LOOTCOUNCIL_EXPORT", nil, nil, self:HistoryExport(sep, onlyName))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
	if not LC:DB().enable or LC.conflict then return end
	if event == "CHAT_MSG_WHISPER" then
		OnWhisper(...)
	elseif event == "PLAYER_REGEN_DISABLED" then
		OnCombat(true)
	elseif event == "PLAYER_REGEN_ENABLED" then
		OnCombat(false)
	elseif event == "ENCOUNTER_END" then
		local _, name, _, _, success = ...
		if success == 1 and name and not issecretvalue(name) then RecordAttendance(name) end
	else
		C_Timer.After(2, CheckUsagePrompt)
	end
end)

function LC:InitExtras()
	for _, event in ipairs({
		"CHAT_MSG_WHISPER",
		"PLAYER_REGEN_DISABLED",
		"PLAYER_REGEN_ENABLED",
		"ENCOUNTER_END",
		"GROUP_ROSTER_UPDATE",
		"PARTY_LEADER_CHANGED",
		"PLAYER_ENTERING_WORLD",
	}) do
		events:RegisterEvent(event)
	end
	local removed = self:PruneHistory()
	if removed > 0 then
		self:Print(
			("Removed %d loot history entries older than %d days."):format(
				removed,
				self:DB().historyPruneDays
			)
		)
	end
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local function Changed()
	for _, adapter in pairs(LC.adapters) do
		if adapter.OnLeadSettingsChanged then adapter:OnLeadSettingsChanged() end
	end
	LC:Refresh()
end

local function lget(key)
	return function() return LC:EditDB()[key] end
end

local function lset(key)
	return function(_, v)
		LC:EditDB()[key] = v
		Changed()
	end
end

local function Input(name, desc, order, getFn, setFn, extra)
	local t = { order = order, type = "input", name = name, desc = desc, get = getFn, set = setFn }
	for k, v in pairs(extra or {}) do
		t[k] = v
	end
	return t
end

local QUALITIES = {
	[2] = _G.ITEM_QUALITY2_DESC,
	[3] = _G.ITEM_QUALITY3_DESC,
	[4] = _G.ITEM_QUALITY4_DESC,
	[5] = _G.ITEM_QUALITY5_DESC,
}

local function ReasonValues()
	local db, list = LC:EditDB(), {}
	for i = 1, db.numAwardReasons do
		list[i] = db.awardReasons[i].text
	end
	return list
end

-- Answer options added to the General tab.
function LC:ExtraGeneralOptions(args, get, set)
	args.autoPassWeapons = VT:OptToggle(
		"Auto Pass Weapons",
		"Pass on weapons your class can't equip or whose primary stat your class doesn't use.",
		16,
		get("autoPassWeapons"),
		set("autoPassWeapons")
	)
	args.autoPassTrinket = VT:OptToggle(
		"Auto Pass Trinkets",
		"Pass on trinkets made for other classes' specs.",
		17,
		get("autoPassTrinket"),
		set("autoPassTrinket")
	)
	args.autoPassTransmog = VT:OptToggle(
		"Auto Pass Unknown Looks",
		"When off, items whose appearance you haven't collected yet are never auto passed.",
		18,
		get("autoPassTransmog"),
		set("autoPassTransmog")
	)
	args.autoPassTransmogSource = VT:OptToggle(
		"Count This Exact Item",
		"With Auto Pass Unknown Looks off: an appearance only counts as known if you have it from this item.",
		19,
		get("autoPassTransmogSource"),
		set("autoPassTransmogSource"),
		{ disabled = function() return LC:DB().autoPassTransmog end }
	)
	args.minimizeInCombat = VT:OptToggle(
		"Hide in Combat",
		"Hide the window while in combat and bring it back after.",
		24,
		get("minimizeInCombat"),
		set("minimizeInCombat")
	)
	args.blockTradesInVoting = VT:OptToggle(
		"Block Trades During Votes",
		"Refuse trades (except from the lead) while a session runs, so items aren't traded away before they're awarded.",
		25,
		get("blockTradesInVoting"),
		set("blockTradesInVoting")
	)
	args.moreInfo = VT:OptToggle(
		"Recent Awards on Hover",
		"Show a candidate's last awards when hovering their name in the council view.",
		26,
		get("moreInfo"),
		set("moreInfo")
	)
end

-- Lead options: added to the Lead tab.
function LC:ExtraLeadOptions(args)
	args.usage = VT:OptSelect(
		"Use When Leading a Raid",
		"Ask: a popup asks once per group whether to run the loot council.",
		5,
		{ always = "Always", ask = "Ask", never = "Never" },
		lget("usage"),
		lset("usage")
	)

	args.autoStart = VT:OptToggle(
		"Auto Start",
		"Start the session by itself a few seconds after loot comes in.",
		15,
		lget("autoStart"),
		lset("autoStart")
	)
	args.autoEnd = VT:OptToggle(
		"Auto End",
		"End the session once every item is awarded.",
		16,
		lget("autoEnd"),
		lset("autoEnd")
	)
	args.sortItems = VT:OptToggle(
		"Sort Items",
		"Sort a new session's items by slot and item level.",
		17,
		lget("sortItems"),
		lset("sortItems")
	)
	args.awardLater = VT:OptToggle(
		"Award Later",
		"Loot goes to the Award Later list on the Lead tab instead of the loot list.",
		18,
		lget("awardLater"),
		lset("awardLater")
	)
	args.printCompletedTrades = VT:OptToggle(
		"Print Trades",
		"Print when an awarded item is traded.",
		5.4,
		lget("printCompletedTrades"),
		lset("printCompletedTrades")
	)
	args.ignoredItems = Input(
		"Ignored Items",
		"Item IDs never added to the loot list, one per line.",
		19.5,
		function()
			local ids = {}
			for id in pairs(LC:EditDB().ignoredItems) do
				ids[#ids + 1] = id
			end
			table.sort(ids)
			return table.concat(ids, "\n")
		end,
		function(_, v)
			local ids = {}
			for id in v:gmatch("%d+") do
				ids[tonumber(id)] = true
			end
			LC:EditDB().ignoredItems = ids
			Changed()
		end,
		{ multiline = 4, width = "full" }
	)

	args.autoAddRolls = VT:OptToggle(
		"Add Rolls",
		"Give every candidate a random roll (1-100) when a session starts.",
		28,
		lget("autoAddRolls"),
		lset("autoAddRolls")
	)
	args.acceptWhispers = VT:OptToggle(
		"Whisper Answers",
		'Raiders without an addon can whisper "<item number> <answer word>". Whisper "help" for the words.',
		29,
		lget("acceptWhispers"),
		lset("acceptWhispers")
	)
	args.noteMaxLength = VT:OptSlider(
		"Note Length",
		"Longest note raiders may send.",
		29.5,
		16,
		255,
		1,
		lget("noteMaxLength"),
		lset("noteMaxLength"),
		{ hidden = function() return LC:EditProtocol() ~= "slc" end }
	)

	-- Award announcement: second channel and the item announcement
	args.awardChannel =
		VT:OptSelect("Channel", nil, 41.5, CHANNELS, lget("awardChannel"), lset("awardChannel"))
	args.awardText.desc =
		"&p player, &i item, &r answer or reason, &l item level, &n roll, &o owner, &m note, &s item number."
	args.awardText2 = Input(
		"Second Message",
		nil,
		42.5,
		lget("awardText2"),
		lset("awardText2"),
		{ width = "double" }
	)
	args.awardChannel2 =
		VT:OptSelect("Channel", nil, 42.6, CHANNELS, lget("awardChannel2"), lset("awardChannel2"))
	args.announceItems = VT:OptToggle(
		"Announce Items",
		"List the session's items in chat when it starts.",
		44,
		lget("announceItems"),
		lset("announceItems")
	)
	args.announceChannel =
		VT:OptSelect("Channel", nil, 45, CHANNELS, lget("announceChannel"), lset("announceChannel"))
	args.announceText = Input("Announcement", nil, 46, lget("announceText"), lset("announceText"))
	args.announceItemString = Input(
		"Item Line",
		"&s item number, &i item, &l item level.",
		47,
		lget("announceItemString"),
		lset("announceItemString")
	)

	-- Award reasons
	args.reasonsHeader = VT:OptHeader("Award Reasons", 90)
	args.numAwardReasons = VT:OptSlider(
		"Reasons",
		nil,
		91,
		1,
		LC.MAX_REASONS,
		1,
		lget("numAwardReasons"),
		lset("numAwardReasons")
	)
	args.resetReasons = VT:OptExecute("Reset Reasons", nil, 92, function()
		LC:EditDB().awardReasons, LC:EditDB().numAwardReasons = LC.DefaultReasons(), 3
		Changed()
	end)
	for i = 1, LC.MAX_REASONS do
		local hidden = function() return i > LC:EditDB().numAwardReasons end
		local order = 92 + i
		local function reason() return LC:EditDB().awardReasons[i] end
		args["reason" .. i] = Input(
			("Reason %d"):format(i),
			nil,
			order,
			function() return reason().text end,
			function(_, v)
				reason().text = v
				Changed()
			end,
			{ hidden = hidden }
		)
		args["reasonColor" .. i] = VT:OptColor("Color", nil, order + 0.1, function()
			local c = reason().color
			return c[1], c[2], c[3]
		end, function(_, r, g, b)
			reason().color = { r, g, b, 1 }
			Changed()
		end, { hidden = hidden, width = "half" })
		args["reasonLog" .. i] = VT:OptToggle(
			"Log",
			"Keep it in the loot history.",
			order + 0.2,
			function() return reason().log ~= false end,
			function(_, v)
				reason().log = v
				Changed()
			end,
			{ hidden = hidden, width = "half" }
		)
	end

	-- Auto award
	args.autoAwardHeader = VT:OptHeader("Auto Award", 110)
	args.autoAward = VT:OptToggle(
		"Auto Award",
		"Award items of these qualities to the first listed player in the group, without a session.",
		111,
		lget("autoAward"),
		lset("autoAward")
	)
	args.autoAwardLowerThreshold = VT:OptSelect(
		"From Quality",
		nil,
		112,
		QUALITIES,
		lget("autoAwardLowerThreshold"),
		lset("autoAwardLowerThreshold")
	)
	args.autoAwardUpperThreshold = VT:OptSelect(
		"To Quality",
		nil,
		113,
		QUALITIES,
		lget("autoAwardUpperThreshold"),
		lset("autoAwardUpperThreshold")
	)
	args.autoAwardReason = VT:OptSelect(
		"Reason",
		nil,
		114,
		ReasonValues,
		lget("autoAwardReason"),
		lset("autoAwardReason")
	)
	args.autoAwardTo = Input(
		"Award To",
		"Names, one per line: the first one in the group gets the item.",
		115,
		lget("autoAwardTo"),
		lset("autoAwardTo"),
		{ multiline = 3 }
	)
	args.autoAwardBoE = VT:OptToggle(
		"Auto Award BoE",
		"Bind on Equip items go to the first listed player in the group.",
		116,
		lget("autoAwardBoE"),
		lset("autoAwardBoE")
	)
	args.autoAwardBoEReason = VT:OptSelect(
		"Reason",
		nil,
		117,
		ReasonValues,
		lget("autoAwardBoEReason"),
		lset("autoAwardBoEReason")
	)
	args.autoAwardBoETo =
		Input("BoE To", nil, 118, lget("autoAwardBoETo"), lset("autoAwardBoETo"), { multiline = 3 })

	-- Button sets per item group
	args.typeHeader = VT:OptHeader("Buttons per Item Group", 130)
	args.typeHeader.hidden = function() return LC:EditProtocol() ~= "rclc" end
	args.typeDesc = VT:OptDesc(
		"Give some item groups their own buttons and answers (for example weapons or tokens). Other items use the buttons above.\n",
		131
	)
	local editing = "WEAPON"
	local codes = {}
	for _, code in ipairs(LC.TYPE_CODES) do
		codes[code] = TYPE_LABELS[code] or code
	end
	args.typeEdit = VT:OptSelect(
		"Group",
		nil,
		132,
		codes,
		function() return editing end,
		function(_, v) editing = v end
	)
	args.typeEnabled = VT:OptToggle(
		"Own Buttons",
		nil,
		133,
		function() return LC:EditDB().enabledButtons[editing] or false end,
		function(_, v)
			LC:EditDB().enabledButtons[editing] = v or nil
			if v then LC:EnsureTypeSet(editing, LC:EditDB()) end
			Changed()
		end
	)
	local function tdisabled() return not LC:EditDB().enabledButtons[editing] end
	args.typeNum = VT:OptSlider(
		"Buttons",
		nil,
		134,
		1,
		LC.MAX_BUTTONS,
		1,
		function() return (LC:EnsureTypeSet(editing, LC:EditDB())).numButtons end,
		function(_, v)
			LC:EnsureTypeSet(editing, LC:EditDB()).numButtons = v
			Changed()
		end,
		{ disabled = tdisabled }
	)
	for i = 1, LC.MAX_BUTTONS do
		local order = 134 + i
		local hidden = function()
			return i > (LC:EnsureTypeSet(editing, LC:EditDB()).numButtons or 1)
		end
		local function b() return (LC:EnsureTypeSet(editing, LC:EditDB()))[i] end
		local function r() return select(2, LC:EnsureTypeSet(editing, LC:EditDB()))[i] end
		args["tButton" .. i] = Input(
			("Button %d"):format(i),
			nil,
			order,
			function() return b().text end,
			function(_, v)
				b().text = v
				Changed()
			end,
			{ hidden = hidden, disabled = tdisabled }
		)
		args["tAnswer" .. i] = Input(
			"Answer Text",
			nil,
			order + 0.1,
			function() return r().text end,
			function(_, v)
				r().text = v
				Changed()
			end,
			{ hidden = hidden, disabled = tdisabled }
		)
		args["tColor" .. i] = VT:OptColor("Color", nil, order + 0.2, function()
			local c = r().color or { 1, 1, 1 }
			return c[1], c[2], c[3]
		end, function(_, red, g, bl)
			r().color = { red, g, bl, 1 }
			Changed()
		end, { hidden = hidden, disabled = tdisabled, width = "half" })
		args["tKey" .. i] = Input(
			"Whisper Words",
			nil,
			order + 0.3,
			function() return b().whisperKey or "" end,
			function(_, v)
				b().whisperKey = v
				Changed()
			end,
			{ hidden = hidden, disabled = tdisabled }
		)
	end
end

-- History options: added to the Sync tab's Loot History section.
function LC:ExtraHistoryOptions(args, get, set)
	args.historyPruneDays = VT:OptSlider(
		"Keep History (days)",
		"Entries older than this are removed at login. 0 = keep everything.",
		13,
		0,
		365,
		1,
		get("historyPruneDays"),
		set("historyPruneDays")
	)
	args.exportCSV = VT:OptExecute(
		"Export CSV",
		"The whole history as comma separated values, to copy.",
		14,
		function() LC:ShowExport(",") end
	)
	args.exportTSV = VT:OptExecute(
		"Export TSV",
		"Tab separated, pastes straight into a spreadsheet.",
		15,
		function() LC:ShowExport("\t") end
	)
	args.attendanceHeader = VT:OptHeader("Attendance", 20)
	args.recordAttendance = VT:OptToggle(
		"Record Attendance",
		"Save who was in the raid for every boss kill.",
		21,
		get("recordAttendance"),
		set("recordAttendance")
	)
	args.attendanceInfo = {
		order = 22,
		type = "description",
		fontSize = "medium",
		name = function()
			local counts, kills = LC:AttendanceCounts()
			if kills == 0 then return "No kills recorded yet.\n" end
			local names = {}
			for name in pairs(counts) do
				names[#names + 1] = name
			end
			table.sort(names, function(a, b) return counts[a] > counts[b] end)
			local lines = { ("%d boss kills recorded."):format(kills) }
			for i = 1, math.min(25, #names) do
				lines[#lines + 1] = ("  %s  %d (%d%%)"):format(
					LC:ShortName(names[i]),
					counts[names[i]],
					counts[names[i]] * 100 / kills
				)
			end
			return table.concat(lines, "\n") .. "\n"
		end,
	}
	args.clearAttendance = VT:OptExecute(
		"Clear Attendance",
		nil,
		23,
		function() wipe(LC:GlobalDB().attendance) end,
		{ confirm = true }
	)
end

---------------------------------------------------------------------------
-- Options layout: every header starts a boxed section, every button / reason gets its own box,
-- and every option takes a full line, so nothing shifts with the width of ElvUI's options panel.
---------------------------------------------------------------------------
local FAMILIES = {
	button = { "btn", "Button %d", "Button Text" },
	response = { "btn", "Button %d" },
	color = { "btn", "Button %d" },
	key = { "btn", "Button %d" },
	notes = { "btn", "Button %d" },
	reason = { "rsn", "Reason %d", "Reason" },
	reasonColor = { "rsn", "Reason %d" },
	reasonLog = { "rsn", "Reason %d" },
	tButton = { "tbtn", "Group Button %d", "Button Text" },
	tAnswer = { "tbtn", "Group Button %d" },
	tColor = { "tbtn", "Group Button %d" },
	tKey = { "tbtn", "Group Button %d" },
}

local function Full(opt)
	if opt.type ~= "group" then opt.width = "full" end
	return opt
end

function LC.LayoutOptions(args)
	local keys = {}
	for key in pairs(args) do
		keys[#keys + 1] = key
	end
	for _, key in ipairs(keys) do
		local opt = args[key]
		local fam, i = key:match("^(%a+)(%d+)$")
		local family = fam and FAMILIES[fam]
		if family then
			local groupKey = family[1] .. i
			local group = args[groupKey]
			if not group then
				group = {
					type = "group",
					inline = true,
					name = family[2]:format(tonumber(i)),
					order = opt.order,
					hidden = opt.hidden,
					args = {},
				}
				args[groupKey] = group
			end
			group.order = math.min(group.order, opt.order)
			if family[3] then opt.name = family[3] end
			group.args[key] = Full(opt)
			args[key] = nil
		end
	end
	local list = {}
	for key, opt in pairs(args) do
		list[#list + 1] = { key = key, opt = opt }
	end
	table.sort(list, function(a, b) return (a.opt.order or 0) < (b.opt.order or 0) end)
	local out, section, n = {}, nil, 0
	for _, entry in ipairs(list) do
		if entry.opt.type == "header" or not section then
			n = n + 1
			section = {
				type = "group",
				inline = true,
				name = entry.opt.type == "header" and entry.opt.name or "",
				order = n,
				hidden = entry.opt.type == "header" and entry.opt.hidden or nil,
				args = {},
			}
			out["section" .. n] = section
		end
		if entry.opt.type ~= "header" then section.args[entry.key] = Full(entry.opt) end
	end
	return out
end
