local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local LC = VT.LootCouncil

-- Rule sets: named lead settings, kept apart for each protocol, one active per protocol.
-- The library is account-wide (E.global); which set is active is saved in the ElvUI profile.
-- Settings received from someone become a set of their own and never change another one.

local PROTOCOLS = { "rclc", "slc" }

-- Lead options that are about how I play, not about a group's rules: shared by every set, never synced.
local GENERAL = {
	enable = true,
	protocol = true,
	raidOnly = true,
	usage = true,
	autoTrade = true,
	autoAddLoot = true,
	minQuality = true,
	printCompletedTrades = true,
}

local function GeneralDB() return LC:DB().lead end

local function Label(protocol) return LC.adapters[protocol].label end

---------------------------------------------------------------------------
-- Library
---------------------------------------------------------------------------
local function Library(protocol)
	local g = LC:GlobalDB()
	g.ruleSets = g.ruleSets or {}
	g.ruleSets[protocol] = g.ruleSets[protocol] or {}
	return g.ruleSets[protocol]
end

-- The rule part of a lead settings table, with defaults for whatever it lacks.
local function RulesFrom(source, protocol)
	local rules = {}
	for key, default in pairs(LC.LeadDefaults) do
		if not GENERAL[key] then
			local value = source[key]
			if value == nil then value = default end
			rules[key] = type(value) == "table" and CopyTable(value) or value
		end
	end
	-- SimpleLootCouncil has one list of answers for every item.
	if protocol == "slc" then
		rules.enabledButtons, rules.typeButtons, rules.typeResponses = {}, {}, {}
	end
	return rules
end

function LC:NewRules(protocol) return RulesFrom(self.LeadDefaults, protocol) end

local function UniqueName(protocol, name, ownId)
	local taken = {}
	for id, set in pairs(Library(protocol)) do
		if id ~= ownId then taken[set.name] = true end
	end
	local unique, n = name, 1
	while taken[unique] do
		n = n + 1
		unique = ("%s (%d)"):format(name, n)
	end
	return unique
end

local function AddSet(protocol, name, rules, from)
	local id = 0
	for used in pairs(Library(protocol)) do
		id = math.max(id, used)
	end
	id = id + 1
	Library(protocol)[id] =
		{ name = UniqueName(protocol, name), rules = rules, from = from, date = time() }
	return id
end

local function FirstId(protocol)
	local first
	for id in pairs(Library(protocol)) do
		if not first or id < first then first = id end
	end
	return first
end

-- This profile has no active set (or it was deleted from another profile). Lead settings saved before
-- rule sets existed become a set; a profile that never changed them takes the first set there is.
local function PickSet(protocol)
	local first = FirstId(protocol)
	if first and LC:DB().activeRules[protocol] ~= 0 then return first end
	local rules = RulesFrom(GeneralDB(), protocol)
	if first and tCompare(rules, LC:NewRules(protocol), 5) then return first end
	for id, set in pairs(Library(protocol)) do
		if tCompare(rules, set.rules, 5) then return id end
	end
	return AddSet(protocol, "My Rules", rules)
end

local completed = {} -- [set] = true once options added since it was saved are filled in

function LC:ActiveRuleSet(protocol)
	local active, sets = self:DB().activeRules, Library(protocol)
	if not sets[active[protocol]] then active[protocol] = PickSet(protocol) end
	local id = active[protocol]
	local set = sets[id]
	if not completed[set] then
		completed[set] = true
		set.rules = RulesFrom(set.rules, protocol)
	end
	return set, id
end

---------------------------------------------------------------------------
-- Lead settings as the rest of the module sees them
---------------------------------------------------------------------------
local views = {}
for _, protocol in ipairs(PROTOCOLS) do
	views[protocol] = setmetatable({}, {
		__index = function(_, key)
			if GENERAL[key] then return GeneralDB()[key] end
			return LC:ActiveRuleSet(protocol).rules[key]
		end,
		__newindex = function(_, key, value)
			if GENERAL[key] then
				GeneralDB()[key] = value
			else
				LC:ActiveRuleSet(protocol).rules[key] = value
			end
		end,
	})
end

-- Lead settings with the active rules of a protocol (by default the one we lead in).
function LC:LeadDB(protocol)
	return views[protocol or self.leadProtocol or GeneralDB().protocol] or views.rclc
end

-- The same for the options, which can show the other protocol's rules.
LC.editProtocol = nil

function LC:EditProtocol() return self.editProtocol or GeneralDB().protocol end

function LC:EditDB() return self:LeadDB(self:EditProtocol()) end

---------------------------------------------------------------------------
-- Changing sets
---------------------------------------------------------------------------
-- Answers are numbers into the button list: it can't change under a running session.
local function InUse(protocol)
	return LC:LeadsSession() and LC.session.adapter == LC.adapters[protocol]
end

local function RulesChanged(protocol)
	local adapter = LC.adapters[protocol]
	if adapter.OnLeadSettingsChanged then adapter:OnLeadSettingsChanged() end
	LC:Refresh()
	E.Libs.AceConfigRegistry:NotifyChange("ElvUI")
end

function LC:ActivateRules(protocol, id)
	local set = Library(protocol)[id]
	if not set then return end
	if InUse(protocol) then
		return self:Print("End the running session before changing its rule set.")
	end
	self:DB().activeRules[protocol] = id
	self:Print(("%s now uses the rule set |cffffd100%s|r."):format(Label(protocol), set.name))
	RulesChanged(protocol)
end

local function CopyActive(protocol)
	local set = LC:ActiveRuleSet(protocol)
	LC:ActivateRules(protocol, AddSet(protocol, set.name, CopyTable(set.rules)))
end

local function DeleteActive(protocol)
	if InUse(protocol) then
		return LC:Print("End the running session before deleting its rule set.")
	end
	local _, id = LC:ActiveRuleSet(protocol)
	Library(protocol)[id] = nil
	LC:ActivateRules(protocol, FirstId(protocol))
end

function LC:RuleSetNames(protocol)
	self:ActiveRuleSet(protocol) -- makes the first one
	local names = {}
	for id, set in pairs(Library(protocol)) do
		names[id] = set.name
	end
	return names
end

---------------------------------------------------------------------------
-- Who has a set: set.synced = { rules = the version last shared, names = who has it, older = who only
-- has an earlier one }. It only knows our own syncs: neither addon can be asked which rules it holds.
---------------------------------------------------------------------------
local function MarkSynced(set, name, rules)
	local log = set.synced
	if not log or not tCompare(log.rules, rules, 5) then
		local older = {}
		for _, list in ipairs(log and { log.older, log.names } or {}) do
			for player in pairs(list) do
				older[player] = true
			end
		end
		log = { rules = CopyTable(rules), names = {}, older = older }
		set.synced = log
	end
	log.names[name], log.older[name] = true, nil
	E.Libs.AceConfigRegistry:NotifyChange("ElvUI")
end

local function SyncState(set, name)
	local log = set.synced
	if not log then return "missing" end
	if log.names[name] then return tCompare(log.rules, set.rules, 5) and "synced" or "older" end
	return log.older[name] and "older" or "missing"
end

local STATES = {
	{ key = "missing", text = "|cffff5050Not synced|r" },
	{ key = "older", text = "|cffffd100Has an older version|r" },
	{ key = "synced", text = "|cff50ff50Synced|r" },
}

-- The group members with and without a rule set, for the Sync tab.
function LC:SyncStatusText(protocol, id)
	if not IsInGroup() then return "Join a group to see who has this rule set.\n" end
	local set = Library(protocol)[id] or self:ActiveRuleSet(protocol)
	local names = { missing = {}, older = {}, synced = {} }
	for name in self:GroupIterator() do
		if name ~= self:PlayerName() then
			local list = names[SyncState(set, name)]
			list[#list + 1] = self:ShortName(name)
		end
	end
	local lines = {}
	for _, state in ipairs(STATES) do
		local list = names[state.key]
		table.sort(list)
		if #list > 0 then
			lines[#lines + 1] = ("%s (%d): %s"):format(state.text, #list, table.concat(list, ", "))
		end
	end
	return table.concat(lines, "\n") .. "\n"
end

---------------------------------------------------------------------------
-- Receiving: adapter:ImportRules(rules, data) writes what came into a new rules table
---------------------------------------------------------------------------
local function ReceivedName(sender, guild)
	if type(guild) ~= "string" then
		local unit = LC:UnitOf(sender)
		guild = unit and GetGuildInfo(unit)
		if issecretvalue(guild) then guild = nil end
	end
	local short = LC:ShortName(sender)
	return guild and ("%s (%s)"):format(guild, short) or ("Rules of %s"):format(short)
end

-- RCLootCouncil sends everything that isn't its default. SimpleLootCouncil only sends the council and
-- the answers, so the rest comes from the set being updated, or from the active one.
local function BuildReceived(data, base)
	local rules = data.protocol == "slc" and CopyTable(base.rules) or LC:NewRules(data.protocol)
	LC.adapters[data.protocol]:ImportRules(rules, data.payload)
	return rules
end

local function OfferToUse(protocol, id)
	local set = Library(protocol)[id]
	E:StaticPopup_Show(
		"VT_LOOTCOUNCIL_RULES_USE",
		set.name,
		Label(protocol),
		{ protocol = protocol, id = id }
	)
end

local function SaveAsNew(data)
	local protocol = data.protocol
	local rules = BuildReceived(data, LC:ActiveRuleSet(protocol))
	local id = AddSet(protocol, ReceivedName(data.sender, data.guild), rules, data.sender)
	MarkSynced(Library(protocol)[id], data.sender, rules)
	LC:Print(
		("Saved the %s rules of %s as |cffffd100%s|r."):format(
			Label(protocol),
			LC:ShortName(data.sender),
			Library(protocol)[id].name
		)
	)
	E.Libs.AceConfigRegistry:NotifyChange("ElvUI")
	OfferToUse(protocol, id)
end

local function UpdateSet(data)
	local protocol = data.protocol
	local set = Library(protocol)[data.id]
	local _, activeId = LC:ActiveRuleSet(protocol)
	if not set or (data.id == activeId and InUse(protocol)) then return SaveAsNew(data) end
	set.rules, set.date = BuildReceived(data, set), time()
	MarkSynced(set, data.sender, set.rules)
	LC:Print(("Updated the rule set |cffffd100%s|r."):format(set.name))
	if data.id ~= activeId then OfferToUse(protocol, data.id) end
	RulesChanged(protocol)
end

-- data = { protocol, sender, payload, guild }
function LC:ReceiveRules(data)
	local known
	for id, set in pairs(Library(data.protocol)) do
		if set.from == data.sender and (not known or id > known) then known = id end
	end
	if known then
		data.id = known
		local name = Library(data.protocol)[known].name
		if
			E:StaticPopup_Show(
				"VT_LOOTCOUNCIL_RULES_UPDATE",
				self:ShortName(data.sender),
				name,
				data
			)
		then
			return
		end
	end
	SaveAsNew(data)
end

E.PopupDialogs.VT_LOOTCOUNCIL_RULES_USE = {
	text = 'Rule set "%s" is saved. Use it now when you lead with %s?',
	button1 = _G.YES,
	button2 = "Not now",
	OnAccept = function(_, data) LC:ActivateRules(data.protocol, data.id) end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

-- ElvUI calls OnCancel without data when the popup can't be shown; ReceiveRules handles that case.
E.PopupDialogs.VT_LOOTCOUNCIL_RULES_UPDATE = {
	text = '%s already sent you the rule set "%s". Update it, or keep both?',
	button1 = _G.UPDATE or "Update",
	button2 = "Keep both",
	OnAccept = function(_, data) UpdateSet(data) end,
	OnCancel = function(_, data)
		if data then SaveAsNew(data) end
	end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

-- A council entry is [Name-Realm or GUID] = GUID or true.
function LC:CouncilGUID(key, value)
	if type(value) == "string" then return value end
	return key:find("^Player%-") and key or nil
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local OTHER = { rclc = "slc", slc = "rclc" }

-- Sends a rule set in its own addon's format; the other addon can't read it.
function LC:SendRules(protocol, id, target)
	local set = Library(protocol)[id] or self:ActiveRuleSet(protocol)
	local other = OTHER[protocol]
	local seen, seenOther = self.versions[protocol], self.versions[other]
	if seenOther and seenOther[target] and not (seen and seen[target]) then
		self:Print(
			("%s seems to run %s: a %s rule set won't reach them."):format(
				self:ShortName(target),
				Label(other),
				Label(protocol)
			)
		)
	end
	local rules = CopyTable(set.rules) -- they can be edited before the other player accepts
	self.adapters[protocol]:SendRules(target, rules, function() MarkSynced(set, target, rules) end)
end

function LC:RulesMenu(owner)
	local protocol = self:LeadAdapter().source
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(("Rule set for %s"):format(Label(protocol)))
		local names, ids = LC:RuleSetNames(protocol), {}
		for id in pairs(names) do
			ids[#ids + 1] = id
		end
		table.sort(ids)
		for _, id in ipairs(ids) do
			root:CreateRadio(
				names[id],
				function() return select(2, LC:ActiveRuleSet(protocol)) == id end,
				function() LC:ActivateRules(protocol, id) end
			)
		end
		root:CreateDivider()
		root:CreateButton("Send to my target", function()
			local name = UnitIsPlayer("target") and LC:UnitFullName("target")
			if not name or name == LC:PlayerName() then
				return LC:Print("Target the player who should get this rule set first.")
			end
			LC:SendRules(protocol, nil, name)
		end)
	end)
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local SYNCED = {
	rclc = "Synced with RCLootCouncil: council, buttons and answers, voting, award reasons, auto award, "
		.. "announcements and ignored items.",
	slc = "Synced with SimpleLootCouncil: council and answers only, its sync has nothing else. "
		.. "The other options of a received set start as a copy of your active one.",
}

local function Describe(protocol)
	local set = LC:ActiveRuleSet(protocol)
	local rules, answers, members = set.rules, {}, 0
	for i = 1, rules.numButtons do
		answers[i] = rules.responses[i].text
	end
	for _ in pairs(rules.council) do
		members = members + 1
	end
	return ("%sAnswers: %s\nCouncil: %d by name%s\n\n|cff999999%s|r\n"):format(
		set.from
				and ("Received from %s on %s\n"):format(
					LC:ShortName(set.from),
					date("%Y-%m-%d", set.date)
				)
			or "",
		table.concat(answers, ", "),
		members,
		rules.councilRank > 0 and (", guild ranks 1 to %d"):format(rules.councilRank) or "",
		SYNCED[protocol]
	)
end

local function ProtocolArgs(args, protocol, order)
	args[protocol .. "Header"] = VT:OptHeader(Label(protocol), order)
	args[protocol .. "Active"] = VT:OptSelect(
		"Active Rule Set",
		"The rules used when you lead with this addon.",
		order + 1,
		function() return LC:RuleSetNames(protocol) end,
		function() return select(2, LC:ActiveRuleSet(protocol)) end,
		function(_, id) LC:ActivateRules(protocol, id) end
	)
	args[protocol .. "Name"] = VT:OptInput(
		"Name",
		nil,
		order + 2,
		function() return LC:ActiveRuleSet(protocol).name end,
		function(_, v)
			local set, id = LC:ActiveRuleSet(protocol)
			v = strtrim(v)
			if v ~= "" then set.name = UniqueName(protocol, v, id) end
			LC:Refresh()
		end
	)
	args[protocol .. "Info"] = {
		order = order + 3,
		type = "description",
		fontSize = "medium",
		name = function() return Describe(protocol) end,
	}
	args[protocol .. "Copy"] = VT:OptExecute(
		"New Rule Set",
		"Makes a copy of the active set and switches to it.",
		order + 4,
		function() CopyActive(protocol) end
	)
	args[protocol .. "Delete"] = VT:OptExecute(
		_G.DELETE,
		"Deletes the active set.",
		order + 5,
		function() DeleteActive(protocol) end,
		{
			confirm = function()
				return ('Delete the rule set "%s"?'):format(LC:ActiveRuleSet(protocol).name)
			end,
			disabled = function()
				local sets = Library(protocol)
				return next(sets, next(sets)) == nil
			end,
		}
	)
end

function LC:RuleSetOptions()
	local args = {
		header = VT:OptHeader("Rule Sets", 0),
		desc = VT:OptDesc(
			"Keep one set of rules per guild or group you lead for, and pick the one you need. Each addon has its "
				.. "own sets, so a change or a sync for one never touches the other. Settings someone sends you are "
				.. "saved as a new set here.\n\nYou only need this when you lead: as a raider, the lead's rules reach "
				.. "you by themselves. The Lead tab edits the active set.\n",
			1
		),
	}
	for i, protocol in ipairs(PROTOCOLS) do
		ProtocolArgs(args, protocol, i * 10)
	end
	return self.LayoutOptions(args)
end
