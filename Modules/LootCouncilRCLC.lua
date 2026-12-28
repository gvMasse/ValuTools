local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local LC = VT.LootCouncil

-- RCLootCouncil protocol, written against RCLootCouncil 3.26.4: raider, council, lead (master
-- looter) and the Synchronizer.
-- Wire format (read from RCLC's Classes/Services/Comms.lua, not copied): AceComm on the prefixes
-- "RCLC" (main), "RCLCv" (version) and "RCLCs" (sync); each message is
-- AceSerializer:Serialize(command, {args}) -> LibDeflate:CompressDeflate (level 3) ->
-- LibDeflate:EncodeForWoWAddonChannel. A message for one player on another realm goes to the group
-- as ("xrealm", targetName, command, args...). Players are sent as GUIDs without "Player-",
-- names as "Name-Realm".
-- When RCLC changes, diff its Comms.lua, Data/MLDB.lua, Data/Council.lua, Core/Defaults.lua,
-- core.lua (SubscribeToPermanentComms), ml_core.lua, Modules/Sync.lua and Modules/VotingFrame
-- against docs/loot-council-plan.md.

local AceComm = LibStub("AceComm-3.0")
local AceSerializer = LibStub("AceSerializer-3.0")
local LibDeflate = LibStub("LibDeflate")

local RC = {
	source = "rclc",
	label = "RCLootCouncil",
	targetVersion = "3.26.4",
}

local PREFIX = "RCLC"
local PREFIX_VERSION = "RCLCv"
local PREFIX_SYNC = "RCLCs"

-- Lead state, reset whenever the lead changes.
local state = {
	lead = nil, -- "Name-Realm" of the master looter / group leader
	mldb = nil, -- lead's settings, keys expanded
	council = {}, -- [transmit GUID] = true
	isCouncil = false,
	handleLoot = false,
}

-- What we run when we are the lead.
local lead = {
	table = {}, -- [session] = { link, string, owner, boss, awarded }
	running = false,
}

local comm = {}
AceComm:Embed(comm)

local function Active() return LC:IsSourceEnabled("rclc") end

local function MyGUID() return LC:ShortGUID("player") end

local function GUIDFromName(name)
	local unit = LC:UnitOf(name)
	return unit and LC:ShortGUID(unit)
end

---------------------------------------------------------------------------
-- RCLC's default buttons and responses. The lead only sends what differs from these.
---------------------------------------------------------------------------
local DEFAULT_BUTTONS = {
	{ text = _G.NEED },
	{ text = _G.GREED },
	{ text = "Minor Upgrade" },
	numButtons = 3,
}

local DEFAULT_RESPONSES = {
	{ color = { 0, 1, 0, 1 }, text = "Mainspec/Need" },
	{ color = { 1, 0.5, 0, 1 }, text = "Offspec/Greed" },
	{ color = { 0, 0.7, 0.7, 1 }, text = "Minor Upgrade" },
	AWARDED = { color = { 1, 1, 1, 1 }, text = "Awarded" },
	PL = { color = { 1, 0.6, 0, 1 }, text = "Personal Loot - Non tradeable" },
	PL_REJECT = { color = { 0.2, 0, 0, 1 }, text = "Personal Loot - Rejected Trade" },
	NOTANNOUNCED = { color = { 1, 0, 1, 1 }, text = "Not announced" },
	ANNOUNCED = { color = { 1, 0, 1, 1 }, text = "Waiting for an answer" },
	WAIT = { color = { 1, 1, 0, 1 }, text = "Choosing" },
	TIMEOUT = { color = { 1, 0, 0, 1 }, text = "Didn't answer in time" },
	REMOVED = { color = { 0.8, 0.5, 0, 1 }, text = "Removed" },
	NOTHING = { color = { 0.5, 0.5, 0.5, 1 }, text = "Offline or no addon" },
	NOTELIGIBLE = { color = { 0.8, 0.5, 0, 1 }, text = "Not eligible" },
	BONUSROLL = { color = { 1, 0.8, 0, 1 }, text = _G.BONUS_ROLL_TOOLTIP_TITLE or "Bonus Roll" },
	PASS = { color = { 0.7, 0.7, 0.7, 1 }, text = _G.PASS },
	AUTOPASS = { color = { 0.7, 0.7, 0.7, 1 }, text = "Auto pass" },
	DISABLED = { color = { 0.3, 0.35, 0.5, 1 }, text = "Addon disabled" },
	NOTINRAID = { color = { 0.7, 0.6, 0, 1 }, text = "Not in the instance" },
	DEFAULT = { color = { 1, 0, 0, 1 }, text = "Unknown answer" },
}

-- Item types that share the "WEAPON" button set.
local BTN_SLOTS = {
	INVTYPE_2HWEAPON = "WEAPON",
	INVTYPE_WEAPONMAINHAND = "WEAPON",
	INVTYPE_WEAPONOFFHAND = "WEAPON",
	INVTYPE_WEAPON = "WEAPON",
	INVTYPE_THROWN = "WEAPON",
	INVTYPE_RANGED = "WEAPON",
	INVTYPE_RANGEDRIGHT = "WEAPON",
	INVTYPE_HOLDABLE = "WEAPON",
}

-- The lead's settings travel with shortened keys ("|1" .. "|18").
local MLDB_KEYS = {
	["|1"] = "selfVote",
	["|2"] = "multiVote",
	["|3"] = "anonymousVoting",
	["|4"] = "sort",
	["|5"] = "numButtons",
	["|6"] = "hideVotes",
	["|7"] = "observe",
	["|8"] = "buttons",
	["|9"] = "rejectTrade",
	["|10"] = "requireNotes",
	["|11"] = "responses",
	["|12"] = "timeout",
	["|13"] = "outOfRaid",
	["|14"] = "default",
	["|15"] = "text",
	["|16"] = "color",
	["|17"] = "autoGroupLoot",
	["|18"] = "requireNotes",
}
-- Reverse map for sending. "requireNotes" has two codes in RCLC; it sends "|10".
local MLDB_CODES = {}
for code, key in pairs(MLDB_KEYS) do
	if code ~= "|18" then MLDB_CODES[key] = code end
end

local function ExpandKeys(t)
	local out = {}
	for k, v in pairs(t) do
		if type(v) == "table" then v = ExpandKeys(v) end
		out[MLDB_KEYS[k] or k] = v
	end
	return out
end

local function ShortenKeys(t)
	local out = {}
	for k, v in pairs(t) do
		if type(v) == "table" then v = ShortenKeys(v) end
		out[MLDB_CODES[k] or k] = v
	end
	return out
end

local function ResolveType(item, set)
	local typeCode = item.typeCode or item.equipLoc or "default"
	if set and not set[typeCode] and BTN_SLOTS[typeCode] and set[BTN_SLOTS[typeCode]] then
		typeCode = BTN_SLOTS[typeCode]
	end
	return typeCode
end

function RC:GetButtons(item)
	local mldb = state.mldb or {}
	local buttons = mldb.buttons or {}
	local typeCode = ResolveType(item, buttons)
	local list = {}
	if typeCode ~= "default" and buttons[typeCode] then
		for i, button in ipairs(buttons[typeCode]) do
			list[i] = button
		end
		return list, typeCode
	end
	local default = buttons.default or {}
	local count = default.numButtons or mldb.numButtons or DEFAULT_BUTTONS.numButtons
	for i = 1, count do
		list[i] = default[i] or DEFAULT_BUTTONS[i] or { text = "Button " .. i }
	end
	return list, "default"
end

function RC:GetResponseInfo(item, response)
	local responses = (state.mldb and state.mldb.responses) or {}
	local typeCode = ResolveType(item, responses)
	if typeCode ~= "default" and responses[typeCode] and responses[typeCode][response] then
		return responses[typeCode][response]
	end
	return (responses.default and responses.default[response])
		or DEFAULT_RESPONSES[response]
		or DEFAULT_RESPONSES.DEFAULT
end

function RC:Timeout() return state.mldb and state.mldb.timeout end

-- Sees the council pane (the lead's "observe" setting opens it to everyone)...
function RC:IsCouncil() return state.isCouncil or (state.mldb and state.mldb.observe) or false end

-- ...but only council members vote.
function RC:CanVote() return state.isCouncil end

-- RCLC sends selfVote/multiVote only when true.
function RC:VoteRules()
	if not state.mldb then return {} end
	return { selfVote = state.mldb.selfVote == true, multiVote = state.mldb.multiVote == true }
end

function RC:Lead() return state.lead end

function RC:IsPlayerLead() return state.lead ~= nil and state.lead == LC:PlayerName() end

function RC:IsNewer(version) return LC.VersionGreater(version, self.targetVersion) end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local queue = {}

local function Encode(command, ...)
	local serialized = AceSerializer:Serialize(command, { ... })
	local compressed = LibDeflate:CompressDeflate(serialized, { level = 3 })
	return LibDeflate:EncodeForWoWAddonChannel(compressed)
end

local function GroupChannel()
	local channel = LC:GroupChannel()
	if channel then return channel end
	return "WHISPER", LC:PlayerName()
end

-- Calls onDone(sent) once every part of a long message has left.
local function DoneCallback(onDone)
	local allSent = true
	return function(_, sent, total, didSend)
		allSent = allSent and didSend ~= false
		if sent >= total then onDone(allSent) end
	end
end

-- delivery: a priority, or { prio, onDone }.
local function SendNow(prefix, encoded, channel, target, delivery)
	local prio, callback = delivery, nil
	if type(delivery) == "table" then
		prio, callback = delivery.prio, DoneCallback(delivery.onDone)
	end
	comm:SendCommMessage(prefix, encoded, channel, target, prio or "NORMAL", callback)
end

local function Transmit(prefix, encoded, channel, target, delivery)
	if LC.restricted then
		queue[#queue + 1] = { prefix, encoded, channel, target, delivery }
		return
	end
	SendNow(prefix, encoded, channel, target, delivery)
end

-- target: "group", "guild" or a "Name-Realm". prio: see SendNow.
local function Send(prefix, target, prio, command, ...)
	if target == "group" then
		local channel, whisper = GroupChannel()
		Transmit(prefix, Encode(command, ...), channel, whisper, prio)
	elseif target == "guild" then
		if IsInGuild() then Transmit(prefix, Encode(command, ...), "GUILD", nil, prio) end
	elseif target then
		local _, realm = strsplit("-", target, 2)
		if realm ~= LC:MyRealm() and IsInGroup() then
			local channel = GroupChannel()
			Transmit(prefix, Encode("xrealm", target, command, ...), channel, nil, prio)
		else
			Transmit(prefix, Encode(command, ...), "WHISPER", target, prio)
		end
	end
	VT:DebugPrint("lootCouncil", ("RCLC send %s -> %s"):format(command, tostring(target)))
end

local function SendMain(target, command, ...) Send(PREFIX, target, nil, command, ...) end

local function FlushQueue()
	local pending = queue
	queue = {}
	for _, msg in ipairs(pending) do
		SendNow(msg[1], msg[2], msg[3], msg[4], msg[5])
	end
end

---------------------------------------------------------------------------
-- What we tell the lead about ourselves
---------------------------------------------------------------------------
local function PlayerSpecID()
	local spec = VT.API.GetSpecialization and VT.API.GetSpecialization()
	return spec and VT.API.GetSpecializationInfo(spec) or nil
end

local function GuildRank()
	local _, rank = GetGuildInfo("player")
	return rank or "Unguilded"
end

local function PlayerInfo()
	local enchanter, level = nil, 0
	local prof1, prof2 = GetProfessions()
	for _, index in ipairs({ prof1, prof2 }) do
		local _, _, rank, _, _, _, skillLine = GetProfessionInfo(index)
		if skillLine == 333 then
			enchanter, level = true, rank
		end
	end
	return UnitGroupRolesAssigned("player"),
		GuildRank(),
		enchanter,
		level,
		select(2, GetAverageItemLevel()),
		PlayerSpecID()
end

local function SendPlayerInfo(target) SendMain(target, "pI", PlayerInfo()) end

-- Status bits RCLC reports in its version reply (Utils/GroupLoot.lua GetStatus).
local function Status()
	local s = 0
	if state.mldb and next(state.mldb) then s = s + 0x1 end
	if state.mldb and state.mldb.autoGroupLoot then s = s + 0x2 end
	if state.handleLoot then s = s + 0x4 end
	if state.lead then s = s + 0x8 end
	if RC:IsPlayerLead() then s = s + 0x10 end
	if GetNumGroupMembers() > 1 then s = s + 0x20 end
	s = s + 0x80 -- not limited to guild groups
	s = s + 0x100 -- enabled
	return s
end

local function SendLootAck(items)
	local data = { gear1 = {}, gear2 = {}, diff = {}, response = {}, roll = {} }
	local hasRoll = false
	for _, item in pairs(items) do
		local ses = item.session
		local g1, g2 = LC:GetGear(item.equipLoc)
		data.gear1[ses] = LC:CleanItemString(g1)
		data.gear2[ses] = LC:CleanItemString(g2)
		data.diff[ses] = LC:IlvlDiff(item.link, item.ilvl, g1, g2)
		data.response[ses] = item.autopass or nil
		if item.isRoll then
			data.roll[ses] = item.autopass and "-" or "?"
			hasRoll = true
		end
	end
	if not hasRoll then data.roll = nil end
	SendMain("group", "lootAck", PlayerSpecID(), select(2, GetAverageItemLevel()), data)
end

---------------------------------------------------------------------------
-- Answers (called through LC:Respond / LC:Vote)
---------------------------------------------------------------------------
local pendingRolls = {}

function RC:Respond(item, response, note)
	if item.isRoll then
		if response == "ROLL" then
			pendingRolls[#pendingRolls + 1] =
				{ sessions = { item.session }, expires = GetTime() + 3 }
			RandomRoll(1, 100)
		else
			SendMain("group", "roll", LC:PlayerName(), "-", { item.session })
		end
		return
	end
	SendMain("group", "response", item.session, { response = response, note = note })
end

function RC:Vote(item, candidate, delta) SendMain("group", "vote", item.session, candidate, delta) end

local ROLL_PATTERN = _G.RANDOM_ROLL_RESULT
	and (
		"^"
		.. _G.RANDOM_ROLL_RESULT
			:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
			:gsub("%%s", "(.+)")
			:gsub("%%d", "(%%d+)")
		.. "$"
	)

local function OnSystemMessage(msg)
	if not (ROLL_PATTERN and pendingRolls[1]) or issecretvalue(msg) then return end
	local who, roll, low, high = msg:match(ROLL_PATTERN)
	if not who or tonumber(low) ~= 1 or tonumber(high) ~= 100 then return end
	if Ambiguate(who, "short") ~= UnitName("player") then return end
	local entry = tremove(pendingRolls, 1)
	if entry.expires < GetTime() then return end
	SendMain("group", "roll", LC:PlayerName(), tonumber(roll), entry.sessions)
end

---------------------------------------------------------------------------
-- Lead side (RCLC's ml_core.lua)
---------------------------------------------------------------------------
local function DiffColor(a, b)
	for i = 1, 3 do
		if math.abs((a and a[i] or 0) - (b and b[i] or 0)) > 0.01 then return true end
	end
	return false
end

-- Our lead settings as an RCLC mldb: only what differs from RCLC's defaults (Data/MLDB.lua).
local function BuildMLDB()
	local db = LC:LeadDB("rclc")
	local buttons, responses = { default = { numButtons = db.numButtons } }, {}
	for i = 1, db.numButtons do
		local b, r = db.buttons[i], db.responses[i]
		local defB, defR = DEFAULT_BUTTONS[i], DEFAULT_RESPONSES[i]
		if not defB or b.text ~= defB.text or b.requireNotes then
			buttons.default[i] = { text = b.text, requireNotes = b.requireNotes or false }
		end
		if not defR or r.text ~= defR.text or DiffColor(r.color, defR.color) then
			responses.default = responses.default or {}
			responses.default[i] = { text = r.text, color = r.color }
		end
	end
	for code in pairs(db.enabledButtons) do
		local set = LC:LeadButtonSet(code, db)
		buttons[code], responses[code] = { numButtons = #set }, {}
		for i, b in ipairs(set) do
			buttons[code][i] = { text = b.text, requireNotes = b.requireNotes or false }
			responses[code][i] = { text = b.answer, color = b.color }
		end
	end
	return {
		selfVote = db.selfVote or nil,
		multiVote = db.multiVote or nil,
		anonymousVoting = db.anonymousVoting or nil,
		numButtons = db.numButtons,
		hideVotes = db.hideVotes or nil,
		observe = db.observe or nil,
		buttons = buttons,
		responses = responses,
		timeout = db.timeout > 0 and db.timeout, -- false = no limit
		rejectTrade = db.rejectTrade or nil,
		outOfRaid = db.outOfRaid or nil,
		autoGroupLoot = db.autoGroupLoot or nil,
	}
end

local function CouncilForTransmit()
	local council = {}
	for _, member in ipairs(LC:CouncilInGroup()) do
		if member.guid then council[member.guid] = true end
	end
	return council
end

local function SendLeadData(target)
	SendMain(target, "mldb", ShortenKeys(BuildMLDB()))
	SendMain(target, "council", CouncilForTransmit())
	SendMain(target, "StartHandleLoot")
end

local resendPending = false

-- Settings or the group changed: send them again, at most every 5 seconds.
local function QueueLeadData()
	if resendPending then return end
	resendPending = true
	C_Timer.After(5, function()
		resendPending = false
		if LC:IsLead(RC) then SendLeadData("group") end
	end)
end

function RC:OnLeadSettingsChanged() QueueLeadData() end

function RC:OnLeadAccepted()
	if LC:IsLead(RC) then
		SendMain("group", "playerInfoRequest")
		SendLeadData("group")
	end
end

local function OnBecameLead()
	if not LC:IsLead(RC) then return end
	LC:Print(
		"You lead the loot council for this group (RCLootCouncil protocol). Items you loot go to the window's Lead tab."
	)
	SendMain("group", "playerInfoRequest")
	SendLeadData("group")
end

local function LeadTableForTransmit(fromSession)
	local t = {}
	for ses, entry in pairs(lead.table) do
		if ses >= (fromSession or 1) then
			t[ses] = {
				string = entry.string,
				session = ses,
				boss = entry.boss,
				owner = entry.owner,
				typeCode = entry.typeCode ~= "default" and entry.typeCode or nil,
			}
		end
	end
	return t
end

function RC:StartLeadSession(items)
	local first = #lead.table + 1
	if not lead.running then
		wipe(lead.table)
		first = 1
	end
	for _, item in ipairs(items) do
		local ses = #lead.table + 1
		lead.table[ses] = {
			link = item.link,
			string = LC:CleanItemString(item.link),
			owner = item.owner,
			boss = item.boss,
			typeCode = item.typeCode,
		}
	end
	if lead.running then
		SendMain("group", "lt_add", LeadTableForTransmit(first))
	else
		SendMain("group", "lootTable", LeadTableForTransmit())
	end
	lead.running = true
	-- Members who never acknowledged are shown as offline / no addon, like RCLC does after 11 s.
	C_Timer.After(11 + 0.5 * #items, function()
		if lead.running then SendMain("group", "offline_timer") end
	end)
end

function RC:Award(item, winner, info, c, reason)
	local entry = lead.table[item.session]
	if entry then entry.awarded = winner end
	SendMain("group", "awarded", item.session, winner, item.owner)
	if info and info.noLog then return end
	RC:SendHistory(winner, LC:BuildHistoryEntry(item, winner, info, c, reason ~= nil))
end

function RC:SendHistory(winner, entry)
	if LC:LeadDB("rclc").sendHistory and IsInGroup() then
		SendMain("group", "history", winner, entry)
	else
		LC:AddHistory(winner, entry)
	end
end

-- An answer the lead recorded for someone (a whisper).
function RC:SetResponse(item, name, response)
	SendMain("group", "change_response", item.session, name, response)
end

-- Random rolls for one item, one number per candidate in alphabetical order (RCLC "rrolls").
function RC:SendRolls(item, rolls, names)
	local list = {}
	for i, name in ipairs(names) do
		list[i] = rolls[name] or 0
	end
	SendMain("group", "rrolls", item.session, table.concat(list, ","))
end

-- Ask everyone to roll for an item: RCLC clears the rolls and sends the item again as a roll.
function RC:RequestRolls(item)
	local entry = lead.table[item.session]
	if not entry then return end
	SendMain("group", "reset_rolls", { item.session })
	SendMain("group", "reroll", {
		{
			session = item.session,
			string = entry.string,
			owner = entry.owner,
			isRoll = true,
			typeCode = entry.typeCode ~= "default" and entry.typeCode or nil,
		},
	})
end

function RC:EndLeadSession()
	lead.running = false
	SendMain("group", "session_end")
end

-- Raider: loot we got that we can (or can not) trade, like RCLootCouncil reports it to its lead.
function RC:ReportTradeable(link, tradeable, guid)
	if not (state.lead and state.mldb) or RC:IsPlayerLead() then return end
	SendMain("group", tradeable and "tradable" or "n_t", link, guid)
end

function RC:OnTradeComplete(link, recipient)
	if IsInGroup() then SendMain("group", "trade_complete", link, recipient, LC:PlayerName()) end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function IsLead(name) return name and state.lead and name == state.lead end

local function ToItems(lootTable)
	local items = {}
	for ses, v in pairs(lootTable or {}) do
		if type(v) == "table" and v.string then
			local s = v.session or ses
			items[s] = {
				session = s,
				string = v.string,
				isRoll = v.isRoll,
				noAutopass = v.noAutopass,
				typeCode = v.typeCode,
				owner = v.owner,
				boss = v.boss,
			}
		end
	end
	return items
end

local function Respond(items, response)
	for _, item in pairs(items) do
		SendMain("group", "response", item.session, { response = response })
	end
end

local function OnLootTable(lootTable, isAddition)
	local items = ToItems(lootTable)
	if not next(items) then return end
	if not state.mldb then SendMain(state.lead, "MLdb_request") end
	if not state.council[MyGUID() or ""] and not next(state.council) then
		SendMain(state.lead, "council_request")
	end

	LC:WhenCached(items, function()
		if
			state.mldb
			and state.mldb.outOfRaid
			and GetNumGroupMembers() >= 8
			and not IsInInstance()
		then
			Respond(items, "NOTINRAID")
			return
		end
		local timeout = RC:Timeout()
		for _, item in pairs(items) do
			if LC:ShouldAutoPass(item) then
				item.autopass = true
				item.rolled = true
				item.response = "AUTOPASS"
				if not LC:DB().silentAutoPass then
					LC:Print("Auto passed on " .. (item.link or "?"))
				end
			end
			item.expires = timeout and timeout > 0 and (GetTime() + timeout) or nil
		end
		SendLootAck(items)
		if isAddition and LC.session and not LC.session.ended and LC.session.adapter == RC then
			LC:AddItems(items)
		else
			LC:StartSession(RC, items)
		end
		if LC.window and LC:DB().autoOpen and (#LC:PendingItems() > 0 or RC:IsCouncil()) then
			LC.window:Show()
		end
	end)
end

local function OnReroll(lootTable)
	local items = ToItems(lootTable)
	if not next(items) then return end
	LC:WhenCached(items, function()
		local timeout = RC:Timeout()
		for _, item in pairs(items) do
			item.autopass = LC:ShouldAutoPass(item) or nil
			item.rolled = item.autopass
			item.expires = timeout and timeout > 0 and (GetTime() + timeout) or nil
		end
		SendLootAck(items)
		-- An item already in the session keeps its candidates (answers, votes): only our own answer resets.
		local running = LC.session and not LC.session.ended and LC.session.adapter == RC
		for ses, item in pairs(items) do
			local old = running and LC.session.items[ses]
			if old then
				old.isRoll, old.autopass, old.rolled, old.expires =
					item.isRoll, item.autopass, item.rolled, item.expires
				old.response, old.note = nil, nil
				items[ses] = nil
			end
		end
		if running and not next(items) then
			LC:Refresh(true)
		elseif not LC.session or LC.session.ended then
			LC:StartSession(RC, items)
		else
			LC:AddItems(items)
		end
		LC:Print(LC:ClassColoredName(state.lead) .. " asks you to answer again.")
		if LC.window then LC.window:Show() end
	end)
end

local function SessionItem(ses)
	return LC.session and LC.session.adapter == RC and LC.session.items[ses]
end

local function OnLootAck(name, specID, ilvl, data)
	if not (LC.session and LC.session.adapter == RC and type(data) == "table") then return end
	for key, values in pairs(data) do
		if type(values) == "table" then
			for ses, value in pairs(values) do
				local c = SessionItem(ses) and LC:Candidate(ses, name)
				if c then
					if key == "gear1" or key == "gear2" then
						c[key] = "item:" .. value
					elseif key ~= "response" then
						c[key] = value
					end
				end
			end
		end
	end
	local responses = data.response or {}
	for ses in pairs(LC.session.items) do
		local c = LC:Candidate(ses, name)
		c.specID, c.ilvl = specID, ilvl
		if responses[ses] == true then
			c.response = "AUTOPASS"
		elseif c.response == "ANNOUNCED" then
			c.response = "WAIT"
		end
	end
	LC:Refresh()
end

local handlers = {}

handlers[PREFIX] = {
	StartHandleLoot = function(_, sender)
		if IsLead(sender) then state.handleLoot = true end
	end,
	StopHandleLoot = function(_, sender)
		if IsLead(sender) then state.handleLoot = false end
	end,
	mldb = function(data, sender)
		if IsLead(sender) and type(data[1]) == "table" then
			state.mldb = ExpandKeys(data[1])
			LC:Refresh()
		end
	end,
	council = function(data, sender)
		if not (IsLead(sender) and type(data[1]) == "table") then return end
		state.council = data[1]
		state.isCouncil = state.council[MyGUID() or ""] and true or false
		LC:Refresh()
	end,
	lootTable = function(data, sender)
		if IsLead(sender) then OnLootTable(data[1], false) end
	end,
	lt_add = function(data, sender)
		if IsLead(sender) then OnLootTable(data[1], true) end
	end,
	reroll = function(data, sender)
		if IsLead(sender) then OnReroll(data[1]) end
	end,
	re_roll = function(data, sender)
		if IsLead(sender) and type(data[1]) == "table" and tContains(data[1], MyGUID()) then
			OnReroll(data[2])
		end
	end,
	session_end = function(_, sender)
		if not IsLead(sender) then return end
		if RC:IsPlayerLead() then lead.running = false end
		if LC.session and LC.session.adapter == RC then LC:EndSession() end
	end,
	playerInfoRequest = function(_, sender) SendPlayerInfo(IsInGroup() and "group" or sender) end,
	Rgear = function(_, sender)
		local gear = {}
		for slot = 1, 19 do
			gear[slot] = LC:CleanItemString(GetInventoryItemLink("player", slot))
		end
		Send(PREFIX, sender, "BULK", "gear", gear)
	end,

	-- Council view: everyone's acks, answers, votes and rolls reach the whole group.
	lootAck = function(data, sender) OnLootAck(sender, data[1], data[2], data[3]) end,
	response = function(data, sender)
		local ses, fields = data[1], data[2]
		local c = SessionItem(ses) and LC:Candidate(ses, sender)
		if not (c and type(fields) == "table") then return end
		for k, v in pairs(fields) do
			c[k] = v
		end
		LC:Refresh()
	end,
	vote = function(data, sender)
		local ses, name, delta = data[1], data[2], data[3]
		local c = SessionItem(ses) and LC:Candidate(ses, name)
		if not c or (delta ~= 1 and delta ~= -1) then return end
		local guid = GUIDFromName(sender)
		if guid and next(state.council) and not state.council[guid] then return end
		c.votes = (c.votes or 0) + delta
		c.voters[sender] = delta == 1 or nil
		LC:Refresh()
	end,
	awarded = function(data, sender)
		local item = IsLead(sender) and SessionItem(data[1])
		if not item then return end
		item.awarded = data[2]
		LC:Refresh()
	end,
	bagged = function(data, sender)
		local item = IsLead(sender) and SessionItem(data[1])
		if item then
			item.awarded = true
			LC:Refresh()
		end
	end,
	change_response = function(data, sender)
		local c = IsLead(sender) and SessionItem(data[1]) and LC:Candidate(data[1], data[2])
		if c then
			c.response = data[3]
			LC:Refresh()
		end
	end,
	ResponseWait = function(data, sender)
		if not (IsLead(sender) and type(data[1]) == "table") then return end
		for guid, sessions in pairs(data[1]) do
			local name = LC:NameFromGUID(guid)
			if name and type(sessions) == "string" then
				for ses in sessions:gmatch("%d+") do
					local c = SessionItem(tonumber(ses)) and LC:Candidate(tonumber(ses), name)
					if c then c.response = "WAIT" end
				end
			end
		end
		LC:Refresh()
	end,
	offline_timer = function(_, sender)
		if not (IsLead(sender) and LC.session and LC.session.adapter == RC) then return end
		for _, item in pairs(LC.session.items) do
			for _, c in pairs(item.candidates) do
				if c.response == "ANNOUNCED" then c.response = "NOTHING" end
			end
		end
		LC:Refresh()
	end,
	roll = function(data)
		local name, roll, sessions = data[1], data[2], data[3]
		if type(sessions) ~= "table" then return end
		for _, ses in ipairs(sessions) do
			local c = SessionItem(ses) and LC:Candidate(ses, name)
			if c then c.roll = roll end
		end
		LC:Refresh()
	end,
	-- Rolls for one session, one number per candidate in alphabetical order.
	rrolls = function(data, sender)
		local ses, rolls = data[1], data[2]
		local item = IsLead(sender) and SessionItem(ses)
		if not (item and type(rolls) == "string") then return end
		local names = {}
		for name in pairs(item.candidates) do
			names[#names + 1] = name
		end
		table.sort(names)
		local i = 0
		for roll in rolls:gmatch("%d+") do
			i = i + 1
			if names[i] then item.candidates[names[i]].roll = tonumber(roll) end
		end
		LC:Refresh()
	end,
	reset_rolls = function(data, sender)
		if not (IsLead(sender) and type(data[1]) == "table") then return end
		for _, ses in ipairs(data[1]) do
			local item = SessionItem(ses)
			if item then
				for _, c in pairs(item.candidates) do
					c.roll = nil
				end
			end
		end
		LC:Refresh()
	end,

	-- Loot history: the lead (or a guild channel) sends every award.
	history = function(data, sender, dist)
		if dist ~= "GUILD" and not IsLead(sender) then return end
		LC:AddHistory(data[1], data[2])
	end,
	delete_history = function(data, sender, dist)
		if dist ~= "GUILD" and not IsLead(sender) then return end
		LC:DeleteHistory(data[1])
	end,

	-- Lead side: requests from raiders.
	MLdb_request = function()
		if LC:IsLead(RC) then SendMain("group", "mldb", ShortenKeys(BuildMLDB())) end
	end,
	council_request = function()
		if LC:IsLead(RC) then SendMain("group", "council", CouncilForTransmit()) end
	end,
	reconnect = function(_, sender)
		if not LC:IsLead(RC) or sender == LC:PlayerName() then return end
		SendLeadData(sender)
		if lead.running then
			C_Timer.After(4, function() SendMain(sender, "lootTable", LeadTableForTransmit()) end)
		end
	end,
	tradable = function(data, sender)
		if not LC:IsLead(RC) or type(data[1]) ~= "string" then return end
		if LC:TakeLeadLoot(data[1], sender) then return end
		LC:AddLeadItem(data[1], sender, true)
		LC:Print(
			("%s can trade %s: added to the loot list."):format(
				LC:ClassColoredName(sender),
				data[1]
			)
		)
	end,
}

handlers[PREFIX_VERSION] = {
	-- Someone logged in: they announce their version to the guild.
	v = function(data, sender, dist)
		local version = data[1]
		LC:RecordVersion("rclc", sender, version)
		if type(version) == "string" and RC:IsNewer(version) then
			Send(
				PREFIX_VERSION,
				dist == "GUILD" and "guild" or sender,
				nil,
				"r",
				RC.targetVersion,
				nil,
				{}
			)
		end
	end,
	r = function(data, sender) LC:RecordVersion("rclc", sender, data[1]) end,
	f = function(data, sender) LC:RecordVersion("rclc", sender, data[3]) end,
	-- A version check (the lead's /rc version window): full reply.
	fr = function(_, sender, dist)
		local target = (dist == "RAID" or dist == "PARTY") and "group"
			or (dist == "GUILD" and "guild")
			or sender
		Send(
			PREFIX_VERSION,
			target,
			nil,
			"f",
			E.myclass,
			GuildRank(),
			RC.targetVersion,
			nil,
			{},
			GUIDFromName(sender),
			Status()
		)
	end,
}

---------------------------------------------------------------------------
-- Synchronizer (RCLC Modules/Sync.lua): syncR -> syncAck / syncNack -> sync(type, data)
---------------------------------------------------------------------------
local SYNC_TYPES = { settings = "loot council rules (RCLootCouncil)", history = "loot history" }
local DECLINE_REASONS = {
	unsupported = "%s can't receive %s.",
	user_declined = "%s declined your %s.",
	not_open = "%s hasn't opened the sync window (RCLootCouncil: /rc sync) or doesn't accept syncs.",
}
local outgoing = {} -- [target] = { type, data, onSent }
local incoming = {} -- [sender] = type we accepted
local lastSync = 0

local function NameArray(text)
	local list = {}
	for name in (text or ""):gmatch("[^\n,]+") do
		name = strtrim(name)
		if name ~= "" then list[#list + 1] = name end
	end
	return list
end

-- Rule options with the same key and meaning in an RCLootCouncil profile. Left out on purpose, both
-- ways: onlyUseInRaids and printCompletedTrades, which are the player's own preferences.
local PLAIN_KEYS = {
	"selfVote",
	"multiVote",
	"anonymousVoting",
	"hideVotes",
	"observe",
	"rejectTrade",
	"outOfRaid",
	"autoGroupLoot",
	"announceAward",
	"sendHistory",
	"autoAward",
	"autoAwardLowerThreshold",
	"autoAwardUpperThreshold",
	"autoAwardReason",
	"autoAwardBoE",
	"autoAwardBoEReason",
	"announceItems",
	"announceText",
	"announceChannel",
	"announceItemString",
	"acceptWhispers",
	"autoStart",
	"sortItems",
	"autoAddRolls",
	"awardLater",
}

local function GroupGUIDs(byName)
	for name, unit in LC:GroupIterator() do
		local guid = UnitGUID(unit)
		if guid and not issecretvalue(guid) then byName[name] = guid end
	end
end

-- GUIDs of the group and guild by name, and those of the guild ranks up to `maxRank`.
local function KnownGUIDs(maxRank)
	local byName, ranked = {}, {}
	GroupGUIDs(byName)
	if not IsInGuild() then return byName, ranked end
	for i = 1, GetNumGuildMembers() do
		local name, _, rank = GetGuildRosterInfo(i)
		local guid = select(17, GetGuildRosterInfo(i))
		if name and guid then
			byName[LC:NormalizeName(name)] = guid
			if rank + 1 <= maxRank then ranked[guid] = true end
		end
	end
	return byName, ranked
end

-- RCLootCouncil's council is a list of GUIDs, so names and guild ranks are looked up.
local function CouncilGUIDs(rules)
	local byName, found = KnownGUIDs(rules.councilRank)
	local list, missing = {}, {}
	for key, value in pairs(rules.council) do
		local guid = LC:CouncilGUID(key, value) or byName[key]
		if guid then
			found[guid] = true
		else
			missing[#missing + 1] = LC:ShortName(key)
		end
	end
	for guid in pairs(found) do
		list[#list + 1] = guid
	end
	if #missing > 0 then
		LC:Print(
			("Council members left out, they aren't in your group or guild: %s."):format(
				table.concat(missing, ", ")
			)
		)
	end
	return list
end

local function ExportButtonSet(set)
	local buttons, responses = { numButtons = #set }, {}
	for i, b in ipairs(set) do
		buttons[i] =
			{ text = b.text, requireNotes = b.requireNotes or false, whisperKey = b.whisperKey }
		responses[i] = { text = b.answer, color = b.color, sort = i }
	end
	return buttons, responses
end

local function ExportReasons(rules)
	local reasons, disenchant = {}, false
	for i = 1, rules.numAwardReasons do
		reasons[i] = CopyTable(rules.awardReasons[i])
		reasons[i].sort = 400 + i
		disenchant = disenchant or reasons[i].disenchant or false
	end
	return reasons, disenchant
end

-- A default item that was removed is sent as false: a missing one would get its default back.
local function ExportIgnored(rules)
	local items = CopyTable(rules.ignoredItems)
	for id in pairs(LC.LeadDefaults.ignoredItems) do
		items[id] = items[id] or false
	end
	return items
end

-- A rule set as an RCLootCouncil profile. Its receiver only overwrites the keys it gets, so every rule
-- is sent, defaults included, or the receiver would keep a mix of both.
local function ExportRules(rules)
	local buttons, responses = {}, {}
	buttons.default, responses.default = ExportButtonSet(LC:LeadButtonSet("default", rules))
	for code in pairs(rules.enabledButtons) do
		buttons[code], responses[code] = ExportButtonSet(LC:LeadButtonSet(code, rules))
	end
	local reasons, disenchant = ExportReasons(rules)
	local data = {
		buttons = buttons,
		responses = responses,
		enabledButtons = CopyTable(rules.enabledButtons),
		council = CouncilGUIDs(rules),
		timeout = rules.timeout > 0 and rules.timeout, -- false = no limit
		awardText = {
			{ channel = rules.awardChannel, text = rules.awardText },
			{ channel = rules.awardChannel2, text = rules.awardText2 },
		},
		numAwardReasons = rules.numAwardReasons,
		awardReasons = reasons,
		disenchant = disenchant,
		autoAwardTo = NameArray(rules.autoAwardTo),
		autoAwardBoETo = NameArray(rules.autoAwardBoETo),
		ignoredItems = ExportIgnored(rules),
	}
	for _, key in ipairs(PLAIN_KEYS) do
		data[key] = rules[key]
	end
	return data
end

---------------------------------------------------------------------------
-- Import. An RCLootCouncil profile only holds what differs from its defaults, down to a single color
-- channel, so everything is laid over rules that hold those defaults.
---------------------------------------------------------------------------
local function Table(value) return type(value) == "table" and value or {} end

local function Count(value, max, fallback)
	if type(value) ~= "number" then return fallback end
	return math.min(max, math.max(1, math.floor(value)))
end

local function OverlayColor(color, data)
	data = Table(data)
	local out = { 1, 1, 1, 1 }
	for i = 1, 3 do
		out[i] = type(data[i]) == "number" and data[i] or color[i]
	end
	return out
end

local function OverlayButtons(buttons, responses, fromButtons, fromResponses)
	for i = 1, LC.MAX_BUTTONS do
		local b, r = Table(fromButtons[i]), Table(fromResponses[i])
		if type(b.text) == "string" then buttons[i].text = b.text end
		if type(b.whisperKey) == "string" then buttons[i].whisperKey = b.whisperKey end
		if b.requireNotes ~= nil then buttons[i].requireNotes = b.requireNotes == true end
		if type(r.text) == "string" then responses[i].text = r.text end
		responses[i].color = OverlayColor(responses[i].color, r.color)
	end
end

-- What RCLootCouncil gives the buttons of an item group before they're changed.
local function BlankTypeSet()
	local buttons, responses = { numButtons = 3 }, {}
	for i = 1, LC.MAX_BUTTONS do
		buttons[i] = { text = "Button", requireNotes = false, whisperKey = tostring(i) }
		responses[i] = { text = "Response", color = { 1, 1, 1, 1 } }
	end
	return buttons, responses
end

local function ImportTypeButtons(rules, code, fromButtons, fromResponses)
	local buttons, responses = BlankTypeSet()
	buttons.numButtons = Count(fromButtons.numButtons, LC.MAX_BUTTONS, 3)
	OverlayButtons(buttons, responses, fromButtons, fromResponses)
	rules.enabledButtons[code] = true
	rules.typeButtons[code], rules.typeResponses[code] = buttons, responses
end

local function ImportButtons(rules, data)
	local buttons, responses = Table(data.buttons), Table(data.responses)
	local default = Table(buttons.default)
	rules.numButtons = Count(default.numButtons, LC.MAX_BUTTONS, 3)
	OverlayButtons(rules.buttons, rules.responses, default, Table(responses.default))
	for code, on in pairs(Table(data.enabledButtons)) do
		if on == true and tContains(LC.TYPE_CODES, code) then
			ImportTypeButtons(rules, code, Table(buttons[code]), Table(responses[code]))
		end
	end
	if Count(default.numButtons, math.huge, 3) > LC.MAX_BUTTONS then
		LC:Print(("Only the first %d answer buttons were kept."):format(LC.MAX_BUTTONS))
	end
end

local function ImportReasons(rules, data)
	rules.numAwardReasons = Count(data.numAwardReasons, LC.MAX_REASONS, 3)
	for i, mine in ipairs(rules.awardReasons) do
		local r = Table(Table(data.awardReasons)[i])
		if type(r.text) == "string" then mine.text = r.text end
		mine.color = OverlayColor(mine.color, r.color)
		if r.log ~= nil then mine.log = r.log == true end
		if r.disenchant ~= nil then mine.disenchant = r.disenchant == true end
	end
	for _, key in ipairs({ "autoAwardReason", "autoAwardBoEReason" }) do
		rules[key] = Count(rules[key], rules.numAwardReasons, 1)
	end
end

local function ImportAnnouncements(rules, data)
	local first, second = unpack(Table(data.awardText), 1, 2)
	first, second = Table(first), Table(second)
	if type(first.text) == "string" then rules.awardText = first.text end
	if type(first.channel) == "string" then rules.awardChannel = first.channel end
	if type(second.text) == "string" then rules.awardText2 = second.text end
	if type(second.channel) == "string" then rules.awardChannel2 = second.channel end
end

local function ImportCouncil(rules, council)
	for _, guid in pairs(council) do
		if type(guid) == "string" then
			local full = guid:find("^Player%-") and guid or ("Player-" .. guid)
			rules.council[LC:NameFromGUID(full) or full] = full
		end
	end
end

local function NameLines(list)
	local names = {}
	for _, name in ipairs(Table(list)) do
		if type(name) == "string" then names[#names + 1] = name end
	end
	return table.concat(names, "\n")
end

local function ImportLists(rules, data)
	rules.autoAwardTo = NameLines(data.autoAwardTo)
	rules.autoAwardBoETo = NameLines(data.autoAwardBoETo)
	for id, on in pairs(Table(data.ignoredItems)) do
		if type(id) == "number" then rules.ignoredItems[id] = on == true or nil end
	end
	ImportCouncil(rules, Table(data.council))
end

-- `rules` holds the defaults (LC:NewRules).
function RC:ImportRules(rules, data)
	for _, key in ipairs(PLAIN_KEYS) do
		if type(data[key]) == type(rules[key]) then rules[key] = data[key] end
	end
	if data.timeout == false then
		rules.timeout = 0
	elseif type(data.timeout) == "number" then
		rules.timeout = data.timeout
	end
	ImportButtons(rules, data)
	ImportReasons(rules, data)
	ImportAnnouncements(rules, data)
	ImportLists(rules, data)
end

-- onSent runs once they accepted and everything was sent (RCLC doesn't confirm it arrived).
function RC:SendSyncRequest(target, syncType, data, onSent)
	if not Active() then return LC:Print("The RCLootCouncil protocol is off.") end
	if time() - lastSync < 5 then
		return LC:Print("Please wait a few seconds before syncing again.")
	end
	lastSync = time()
	outgoing[target] = { type = syncType, data = data, onSent = onSent }
	Send(PREFIX_SYNC, target, nil, "syncR", syncType)
	LC:Print(
		("Asked %s to accept your %s."):format(
			LC:ShortName(target),
			SYNC_TYPES[syncType] or syncType
		)
	)
end

function RC:SendRules(target, rules, onSent)
	self:SendSyncRequest(target, "settings", ExportRules(rules), onSent)
end

local function SyncDone(target, request, sent)
	local what, name = SYNC_TYPES[request.type] or request.type, LC:ShortName(target)
	if not sent then
		return LC:Print(("Sending your %s to %s failed, please try again."):format(what, name))
	end
	LC:Print(("Sync done: %s has your %s."):format(name, what))
	if request.onSent then request.onSent() end
end

E.PopupDialogs.VT_LOOTCOUNCIL_SYNC = {
	text = "%s wants to send you their %s. Accept?",
	button1 = _G.ACCEPT,
	button2 = _G.DECLINE,
	OnAccept = function(_, data)
		incoming[data.sender] = data.type
		Send(PREFIX_SYNC, data.sender, nil, "syncAck", data.type)
	end,
	OnCancel = function(_, data)
		Send(PREFIX_SYNC, data.sender, nil, "syncNack", data.type, "user_declined")
	end,
	timeout = 60,
	whileDead = 1,
	hideOnEscape = 1,
}

handlers[PREFIX_SYNC] = {
	syncR = function(data, sender)
		local syncType = data[1]
		if not LC:DB().allowSync then
			return Send(PREFIX_SYNC, sender, nil, "syncNack", syncType, "not_open")
		end
		if not SYNC_TYPES[syncType] then
			return Send(PREFIX_SYNC, sender, nil, "syncNack", syncType, "unsupported")
		end
		E:StaticPopup_Show(
			"VT_LOOTCOUNCIL_SYNC",
			LC:ShortName(sender),
			SYNC_TYPES[syncType],
			{ sender = sender, type = syncType }
		)
	end,
	syncNack = function(data, sender)
		outgoing[sender] = nil
		local reason = DECLINE_REASONS[data[2]] or "%s declined your %s."
		LC:Print(reason:format(LC:ShortName(sender), SYNC_TYPES[data[1]] or tostring(data[1])))
	end,
	syncAck = function(data, sender)
		local syncType = data[1]
		local request = outgoing[sender]
		if not request or request.type ~= syncType then return end
		outgoing[sender] = nil
		LC:Print(
			("%s accepted. Sending your %s..."):format(
				LC:ShortName(sender),
				SYNC_TYPES[syncType] or syncType
			)
		)
		local delivery = {
			prio = "BULK",
			onDone = function(sent) SyncDone(sender, request, sent) end,
		}
		Send(PREFIX_SYNC, sender, delivery, "sync", syncType, request.data)
	end,
	sync = function(data, sender)
		local syncType, payload = data[1], data[2]
		if incoming[sender] ~= syncType or type(payload) ~= "table" then return end
		incoming[sender] = nil
		if syncType == "settings" then
			LC:ReceiveRules({ protocol = "rclc", sender = sender, payload = payload })
		elseif syncType == "history" then
			local added = LC:MergeHistory(payload)
			LC:Print(
				("Received the loot history of %s: %d new awards."):format(
					LC:ShortName(sender),
					added
				)
			)
		end
		LC:Refresh()
	end,
}

---------------------------------------------------------------------------
-- Dispatch
---------------------------------------------------------------------------
local lastError = 0

local function OnComm(prefix, message, distribution, sender)
	if not Active() or not sender or issecretvalue(sender) then return end
	local name = LC:NormalizeName(sender)
	local ok, command, data = pcall(function()
		local decoded = LibDeflate:DecodeForWoWAddonChannel(message)
		local decompressed = decoded and LibDeflate:DecompressDeflate(decoded)
		local success, cmd, args = AceSerializer:Deserialize(decompressed or "")
		if success then return cmd, args end
	end)
	if not ok or type(command) ~= "string" then return end
	data = type(data) == "table" and data or {}
	if command == "xrealm" then
		if data[1] ~= LC:PlayerName() then return end
		tremove(data, 1)
		command = tremove(data, 1)
	end
	if name == LC:PlayerName() and prefix ~= PREFIX then return end
	local handler = handlers[prefix] and handlers[prefix][command]
	if not handler then return end
	VT:DebugPrint("lootCouncil", ("RCLC recv %s from %s"):format(command, tostring(name)))
	local success, err = pcall(handler, data, name, distribution)
	if not success and GetTime() - lastError > 10 then
		lastError = GetTime()
		LC:Print(("error handling RCLootCouncil '%s': %s"):format(command, tostring(err)))
	end
end

---------------------------------------------------------------------------
-- Lead and group loot
---------------------------------------------------------------------------
local function ComputeLead()
	if
		not IsInGroup()
		or (IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME))
	then
		return nil
	end
	local method, partyIndex, raidIndex = C_PartyInfo.GetLootMethod()
	if method == Enum.LootMethod.Masterlooter then
		if raidIndex then return LC:UnitFullName("raid" .. raidIndex) end
		if partyIndex == 0 then return LC:PlayerName() end
		if partyIndex then return LC:UnitFullName("party" .. partyIndex) end
	end
	for name, unit in LC:GroupIterator() do
		if UnitIsGroupLeader(unit) then return name end
	end
end

local function CheckLeadData()
	if not (Active() and state.lead) or state.lead == LC:PlayerName() then return end
	if not state.mldb then SendMain(state.lead, "MLdb_request") end
	if not next(state.council) then SendMain(state.lead, "council_request") end
end

local function UpdateLead()
	local leadName = ComputeLead()
	if leadName == state.lead then
		if RC:IsPlayerLead() then QueueLeadData() end
		return
	end
	state.lead = leadName
	state.mldb = nil
	state.council = {}
	state.isCouncil = false
	state.handleLoot = false
	lead.running = false
	if leadName == LC:PlayerName() then
		C_Timer.After(2, OnBecameLead)
	elseif leadName then
		C_Timer.After(15, CheckLeadData)
	end
end

-- Items RCLC never auto passes on: they can't be traded to the lead afterwards.
local GROUP_LOOT_IGNORE = {
	[209035] = true,
	[236687] = true,
	[246565] = true,
	[250104] = true,
	[264672] = true,
	[264313] = true,
	[264367] = true,
	[268280] = true,
	[281615] = true,
	[284159] = true,
}

local function OnStartLootRoll(rollID)
	if not (Active() and LC:DB().autoGroupLoot) then return end
	if not (state.mldb and state.mldb.autoGroupLoot and state.handleLoot and state.lead) then
		return
	end
	if state.lead == LC:PlayerName() or GetNumGroupMembers() <= 1 then return end
	local link = GetLootRollItemLink(rollID)
	local quality = select(4, GetLootRollItemInfo(rollID))
	local itemID = link and tonumber(link:match("item:(%d+)"))
	if
		not itemID
		or GROUP_LOOT_IGNORE[itemID]
		or (quality and quality >= Enum.ItemQuality.Legendary)
	then
		return
	end
	C_Timer.After(0.05, function() RollOnLoot(rollID, 0) end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
	if not Active() then return end
	if event == "CHAT_MSG_SYSTEM" then
		OnSystemMessage(...)
	elseif event == "START_LOOT_ROLL" then
		OnStartLootRoll(...)
	elseif event == "GROUP_JOINED" then
		C_Timer.After(2, function()
			UpdateLead()
			if IsInGroup() then SendPlayerInfo("group") end
		end)
	else
		UpdateLead()
	end
end)

function RC:Init()
	comm:RegisterComm(PREFIX, OnComm)
	comm:RegisterComm(PREFIX_VERSION, OnComm)
	comm:RegisterComm(PREFIX_SYNC, OnComm)
	LC:WhenUnrestricted(FlushQueue)
	for _, event in ipairs({
		"GROUP_ROSTER_UPDATE",
		"PARTY_LEADER_CHANGED",
		"PARTY_LOOT_METHOD_CHANGED",
		"GROUP_JOINED",
		"PLAYER_ENTERING_WORLD",
		"START_LOOT_ROLL",
		"CHAT_MSG_SYSTEM",
	}) do
		events:RegisterEvent(event)
	end
end

local announced = false

function RC:Update()
	UpdateLead()
	-- Tell the guild which version we speak, like RCLC does at login. Guildies on a newer version
	-- answer with theirs, which feeds the version warning.
	if announced or not Active() then return end
	announced = true
	C_Timer.After(10, function()
		if Active() then Send(PREFIX_VERSION, "guild", nil, "v", RC.targetVersion, nil) end
	end)
end

LC:RegisterAdapter(RC)
