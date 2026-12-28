local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local LC = VT.LootCouncil

-- SimpleLootCouncil protocol, written against SimpleLootCouncil 1.5.0 (and its bundled edition,
-- which speaks the same messages): raider, council, and a basic lead side.
-- SimpleLootCouncil is "All Rights Reserved": only its message formats were read, no code is taken.
-- Wire format (Core/Comms.lua): three prefixes, SLCc (control), SLCb (bulk: history, config, run
-- replies, run_start sent to one player) and SLCp (presence: hello, version, spec). A message is
-- { c = command, a = args } -> C_EncodingUtil.SerializeCBOR -> CompressString(Deflate) -> escape
-- (\0 -> \1\1, \1 -> \1\2). If it fits in 254 bytes it goes as "S" .. body, else in pieces of at
-- most 251 bytes as "C" .. char(id + 1) .. char(seq + 1) .. char(total + 1) .. piece.
-- "batch" = { l = { { c, a }, ... } } carries several response/note/vote messages.
-- A session is a "run" with an id ("serverTime-counter"); run messages carry it as args.i, and
-- messages for another run are dropped. The lead is the group leader, or the player the leader
-- promoted (shared config lootMaster). The council message carries the lead's answer buttons.
-- When SimpleLootCouncil changes, diff Core/Comms.lua, Core/Session.lua (Session:Init handlers,
-- ApplyRunStart, Respond, Vote), Core/Gear.lua (WIRE), Core/Council.lua (Broadcast, OnCouncil), Core/Config.lua
-- (ApplyShared), Core/Version.lua and Core/Loot.lua ("handling") against docs/loot-council-plan.md.

local SLC = {
	source = "slc",
	label = "SimpleLootCouncil",
	targetVersion = "1.5.0",
}

local PREFIX = { control = "SLCc", bulk = "SLCb", presence = "SLCp" }
local LANE = {
	history = "bulk",
	pull = "bulk",
	config_offer = "bulk",
	run_reply = "bulk",
	bags = "bulk",
	bags_request = "bulk",
	version = "presence",
	version_request = "presence",
	spec = "presence",
	hello = "presence",
	hello_digest = "presence",
	ping = "presence",
}
-- Commands stamped with the run id.
local RUN_SCOPED = {
	run_end = true,
	items_add = true,
	sweep = true,
	award = true,
	unaward = true,
	response = true,
	response_set = true,
	note = true,
	whisper = true,
	vote = true,
	item_remove = true,
}

local state = {
	leader = nil, -- group leader
	promote = nil, -- player the leader made loot master (shared config)
	shared = nil, -- lead's shared config: responses, vote, noteMax
	council = {}, -- [Name-Realm] = true
	handling = false, -- lead collects group loot
	runId = nil,
	ended = {}, -- [runId] = true
}

local lead = { runId = nil, items = {}, seq = 0, counter = 0 }

local function Active() return LC:IsSourceEnabled("slc") end

local function Me() return LC:PlayerName() end

---------------------------------------------------------------------------
-- Encoding and framing
---------------------------------------------------------------------------
local ESCAPE = { ["\0"] = "\1\1", ["\1"] = "\1\2" }
local UNESCAPE = { ["\1"] = "\0", ["\2"] = "\1" }
local SINGLE_ROOM, CHUNK_ROOM = 254, 251

local function Escape(raw) return (raw:gsub("[%z\1]", ESCAPE)) end

local function Unescape(escaped) return (escaped:gsub("\1([\1\2])", UNESCAPE)) end

local function Encode(command, args)
	local ok, result = pcall(function()
		local cbor = C_EncodingUtil.SerializeCBOR({ c = command, a = args })
		return C_EncodingUtil.CompressString(
			cbor,
			Enum.CompressionMethod.Deflate,
			Enum.CompressionLevel.OptimizeForSize
		)
	end)
	return ok and result and Escape(result) or nil
end

local function Decode(escaped)
	local ok, value = pcall(function()
		local inflated =
			C_EncodingUtil.DecompressString(Unescape(escaped), Enum.CompressionMethod.Deflate)
		return type(inflated) == "string" and C_EncodingUtil.DeserializeCBOR(inflated) or nil
	end)
	return ok and type(value) == "table" and value or nil
end

-- Pieces of at most CHUNK_ROOM bytes; an escape pair is never cut in two.
local function Split(escaped)
	local pieces, first, length = {}, 1, #escaped
	while first <= length do
		local last = first + CHUNK_ROOM - 1
		if last >= length then
			last = length
		else
			local run = 0
			while last - run >= first and escaped:byte(last - run) == 1 do
				run = run + 1
			end
			if run % 2 == 1 then last = last - 1 end
		end
		pieces[#pieces + 1] = escaped:sub(first, last)
		first = last + 1
	end
	return pieces
end

local function GroupChannel()
	if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
	if IsInRaid() then return "RAID" end
	if IsInGroup() then return "PARTY" end
end

local messageId = math.random(1, 254)
local queue = {}

local function SendFrame(prefix, body, channel, target)
	if _G.ChatThrottleLib then
		_G.ChatThrottleLib:SendAddonMessage("NORMAL", prefix, body, channel, target)
	else
		C_ChatInfo.SendAddonMessage(prefix, body, channel, target)
	end
end

-- target: a "Name-Realm" to whisper, or nil for the group.
local function Send(command, args, target)
	args = args or {}
	if RUN_SCOPED[command] and args.i == nil then args.i = state.runId end
	local channel = target and "WHISPER" or GroupChannel()
	if not channel then return false end
	if LC.restricted then
		queue[#queue + 1] = { command, args, target }
		return true
	end
	local escaped = Encode(command, args)
	if not escaped then return false end
	local lane = LANE[command] or ((command == "run_start" and target) and "bulk") or "control"
	local prefix = PREFIX[lane]
	if #escaped <= SINGLE_ROOM then
		SendFrame(prefix, "S" .. escaped, channel, target)
	else
		local pieces = Split(escaped)
		if #pieces > 254 then return false end
		messageId = messageId % 254 + 1
		local head, total = "C" .. string.char(messageId + 1), string.char(#pieces + 1)
		for seq, piece in ipairs(pieces) do
			SendFrame(prefix, head .. string.char(seq + 1) .. total .. piece, channel, target)
		end
	end
	VT:DebugPrint("lootCouncil", ("SLC send %s -> %s"):format(command, tostring(target or channel)))
	return true
end

local function FlushQueue()
	local pending = queue
	queue = {}
	for _, msg in ipairs(pending) do
		Send(msg[1], msg[2], msg[3])
	end
end

---------------------------------------------------------------------------
-- Lead, council and shared config
---------------------------------------------------------------------------
local function LeaderName()
	for name, unit in LC:GroupIterator() do
		if UnitIsGroupLeader(unit) then return name end
	end
end

function SLC:Lead()
	if not IsInGroup() then return nil end
	return state.promote or state.leader
end

function SLC:IsPlayerLead() return IsInGroup() and self:Lead() == Me() end

local function IsLead(name)
	return name ~= nil and (name == SLC:Lead() or (not state.promote and name == state.leader))
end

function SLC:IsCouncil() return state.council[Me()] or self:IsPlayerLead() or false end

function SLC:CanVote() return self:IsCouncil() end

function SLC:VoteRules()
	local vote = state.shared and state.shared.vote or {}
	return { selfVote = vote.selfVote ~= false, multiVote = vote.multiVote ~= false }
end

function SLC:IsNewer(version) return LC.VersionGreater(version, self.targetVersion) end

function SLC:Timeout() return state.duration end

-- SimpleLootCouncil's own defaults, used until the lead's config arrives.
local DEFAULT_RESPONSES = {
	{ text = "Mainspec", color = { 0.2, 0.8, 0.2, 1 } },
	{ text = "Offspec", color = { 1, 0.6, 0.1, 1 } },
	{ text = "Transmog", color = { 0.3, 0.75, 0.85, 1 } },
}

local STATUS = {
	PASS = { text = _G.PASS, color = { 0.7, 0.7, 0.7, 1 } },
	AUTOPASS = { text = "Auto pass", color = { 0.7, 0.7, 0.7, 1 } },
	ANNOUNCED = { text = "Waiting for an answer", color = { 1, 0, 1, 1 } },
	NOTHING = { text = "Offline or no addon", color = { 0.5, 0.5, 0.5, 1 } },
	NO_ADDON = { text = "No addon", color = { 0.5, 0.5, 0.5, 1 } },
	TIMEOUT = { text = "Didn't answer in time", color = { 1, 0, 0, 1 } },
	AWARDED = { text = "Awarded", color = { 1, 1, 1, 1 } },
}

local function Responses()
	if SLC:IsPlayerLead() then
		local db, list = LC:LeadDB("slc"), {}
		for i = 1, db.numButtons do
			list[i] = { text = db.responses[i].text, color = db.responses[i].color }
		end
		return list
	end
	return state.shared and state.shared.responses or DEFAULT_RESPONSES
end

function SLC:GetButtons()
	local list = {}
	for i, r in ipairs(Responses()) do
		list[i] = { text = r.text }
	end
	return list, "default"
end

function SLC:GetResponseInfo(_, response)
	if type(response) == "number" then
		return Responses()[response] or { text = "Answer " .. response }
	end
	return STATUS[response] or { text = tostring(response) }
end

local function ApplyConfig(config)
	if type(config) ~= "table" then return end
	local shared = state.shared or {}
	if type(config.responses) == "table" then
		local list = {}
		for i, entry in ipairs(config.responses) do
			if i > LC.MAX_BUTTONS or type(entry) ~= "table" then break end
			list[i] = {
				text = type(entry.t) == "string" and entry.t or ("Response " .. i),
				color = { entry.r or 0.8, entry.g or 0.8, entry.b or 0.8, 1 },
			}
		end
		if #list > 0 then shared.responses = list end
	end
	if type(config.vote) == "table" then shared.vote = config.vote end
	if type(config.noteMax) == "number" then shared.noteMax = config.noteMax end
	shared.startRequests = config.startRequests == true
	shared.councilMayStartRuns = config.councilMayStartRuns == true
	shared.councilBags = config.councilBags == true
	if config.lootMaster ~= nil then
		state.promote = type(config.lootMaster) == "string" and LC:NameFromGUID(config.lootMaster)
			or nil
	end
	state.shared = shared
end

-- Our council and settings, sent when we lead (Council:Broadcast).
local function BroadcastCouncil(target)
	if not SLC:IsPlayerLead() then return end
	local guids = {}
	for _, member in ipairs(LC:CouncilInGroup()) do
		if member.guid then guids[#guids + 1] = member.guid end
	end
	local db, responses = LC:LeadDB("slc"), {}
	for i = 1, db.numButtons do
		local r = db.responses[i]
		responses[i] = {
			t = r.text,
			r = r.color[1],
			g = r.color[2],
			b = r.color[3],
			s = i,
			a = r.autoroll,
		}
	end
	local config = {
		responses = responses,
		vote = { selfVote = db.selfVote, multiVote = db.multiVote, hideVotes = db.hideVotes },
		noteMax = db.noteMaxLength,
		startRequests = db.councilQueue ~= "off",
		councilMayStartRuns = db.councilQueue == "start",
		councilBags = db.shareCouncilBags and true or false,
		lootMaster = false,
	}
	Send("council", { guids = guids, config = config }, target)
	state.council = {}
	for _, member in ipairs(LC:CouncilInGroup()) do
		state.council[member.name] = true
	end
end

local function SendHandling(target)
	Send(
		"handling",
		{ on = true, funnel = LC:LeadDB("slc").autoGroupLoot and true or false },
		target
	)
end

local resendPending = false

function SLC:OnLeadSettingsChanged()
	if resendPending then return end
	resendPending = true
	C_Timer.After(5, function()
		resendPending = false
		if LC:IsLead(SLC) then
			BroadcastCouncil()
			SendHandling()
		end
	end)
end

---------------------------------------------------------------------------
-- Runs
---------------------------------------------------------------------------
local function SessionItem(ses)
	return LC.session
		and LC.session.adapter == SLC
		and not LC.session.ended
		and LC.session.items[ses]
end

-- Tier pieces we own, for the lead's Tier column: two bit masks (worn, in bags), one bit per slot.
local TIER_SLOTS = {
	{ bit = 1, slot = INVSLOT_HEAD, locs = { INVTYPE_HEAD = true } },
	{ bit = 2, slot = INVSLOT_SHOULDER, locs = { INVTYPE_SHOULDER = true } },
	{ bit = 4, slot = INVSLOT_CHEST, locs = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
	{ bit = 8, slot = INVSLOT_HAND, locs = { INVTYPE_HAND = true } },
	{ bit = 16, slot = INVSLOT_LEGS, locs = { INVTYPE_LEGS = true } },
}
-- Per season: item ids of its tokens and curio, and the set id of the first class below. A new
-- season needs a new line; until then its items just go out without the tier fields.
local TIER_SEASONS = {
	{ firstItem = 249347, lastItem = 249367, firstSet = 1978 },
	{ firstItem = 270909, lastItem = 270929, firstSet = 2055 },
}
-- Set ids follow the classes' alphabetical order.
local TIER_CLASS_OFFSET = {
	DEATHKNIGHT = 0,
	DEMONHUNTER = 1,
	DRUID = 2,
	EVOKER = 3,
	HUNTER = 4,
	MAGE = 5,
	MONK = 6,
	PALADIN = 7,
	PRIEST = 8,
	ROGUE = 9,
	SHAMAN = 10,
	WARLOCK = 11,
	WARRIOR = 12,
}

-- Our class's set that an item (token, curio or set piece) counts for, or nil.
local function TierSetFor(item)
	local offset = TIER_CLASS_OFFSET[E.myclass]
	local itemID = LC.ItemID(item.link)
	if not (offset and itemID) then return nil end
	local itemSet = select(16, C_Item.GetItemInfo(item.link))
	for _, season in ipairs(TIER_SEASONS) do
		local setID = season.firstSet + offset
		local isToken = itemID >= season.firstItem and itemID <= season.lastItem
		if isToken or itemSet == setID then return setID end
	end
end

local function TierBit(link, setID)
	if not link or issecretvalue(link) then return 0 end
	local equipLoc = select(4, C_Item.GetItemInfoInstant(link))
	for _, tier in ipairs(TIER_SLOTS) do
		if tier.locs[equipLoc] then
			return select(16, C_Item.GetItemInfo(link)) == setID and tier.bit or 0
		end
	end
	return 0
end

local function TierMasks(item)
	local setID = TierSetFor(item)
	if not setID then return nil, nil end
	local worn, bags = 0, 0
	for _, tier in ipairs(TIER_SLOTS) do
		worn = bit.bor(worn, TierBit(GetInventoryItemLink("player", tier.slot), setID))
	end
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			bags = bit.bor(bags, TierBit(C_Container.GetContainerItemLink(bag, slot), setID))
		end
	end
	return worn, bags > 0 and bags or nil
end

-- SimpleLootCouncil drops numbers that aren't whole.
local function EquippedItemLevel()
	local _, equipped = GetAverageItemLevel()
	if not equipped or issecretvalue(equipped) then return nil end
	return math.floor(equipped + 0.5)
end

local function GearPayload(item)
	local g1, g2 = LC:GetGear(item.equipLoc)
	local tierWorn, tierBags = TierMasks(item)
	local function str(link) return link and link:match("item:[%d:-]+") end
	return {
		g1 = str(g1),
		g2 = str(g2),
		d = LC:IlvlDiff(item.link, item.ilvl, g1, g2),
		il = EquippedItemLevel(),
		tm = tierWorn,
		tb = tierBags,
	}
end

local function ApplyRow(c, row)
	if row.status == "RESPONDED" and type(row.response) == "number" then
		c.response = row.response
	elseif row.status == "PASS" then
		c.response = (type(row.note) == "string" and row.note:find("^auto: ")) and "AUTOPASS"
			or "PASS"
	elseif row.status then
		c.response = row.status
	end
	c.note = row.note
	c.gear1, c.gear2, c.diff, c.ilvl =
		row.gear1 or c.gear1, row.gear2 or c.gear2, row.diff or c.diff, row.ilvl or c.ilvl
	c.tierWorn, c.tierBags = row.tierWorn or c.tierWorn, row.tierBags or c.tierBags
	if type(row.voters) == "table" then
		c.voters = {}
		c.votes = 0
		for voter, on in pairs(row.voters) do
			if on == true then
				c.voters[voter] = true
				c.votes = c.votes + 1
			end
		end
	end
end

local function ToItems(list, offset)
	local items = {}
	for key, entry in pairs(list) do
		local index = tonumber(key)
		if index and type(entry) == "table" and type(entry.link) == "string" then
			index = index + (offset or 0)
			items[index] = {
				session = index,
				link = entry.link,
				owner = entry.owner,
				boss = entry.boss,
				slcId = entry.id,
				rows = entry.candidates,
				awarded = type(entry.awarded) == "string" and entry.awarded or nil,
				delivered = entry.delivered == true or nil,
			}
		end
	end
	return items
end

-- Answers the items we pass on automatically and opens the window.
local function Prepare(items, done)
	LC:WhenCached(items, function()
		for _, item in pairs(items) do
			if type(item.rows) == "table" then
				for name, row in pairs(item.rows) do
					if type(name) == "string" and type(row) == "table" then
						item.candidates = item.candidates or {}
						item.candidates[name] = item.candidates[name]
							or { votes = 0, voters = {}, class = LC:ClassOf(name) }
						ApplyRow(item.candidates[name], row)
					end
				end
				local mine = item.candidates and item.candidates[Me()]
				if mine and mine.response ~= "ANNOUNCED" then
					item.rolled = true
					item.response = mine.response
				end
			end
			item.rows = nil
			item.expires = state.deadline
			if not item.rolled and LC:ShouldAutoPass(item) then
				item.autopass = true
				item.rolled = true
				item.response = "AUTOPASS"
				Send("response", { s = item.session, n = "auto: class" })
				if not LC:DB().silentAutoPass then
					LC:Print("Auto passed on " .. (item.link or "?"))
				end
			end
		end
		done()
		if LC.window and LC:DB().autoOpen and (#LC:PendingItems() > 0 or SLC:IsCouncil()) then
			LC.window:Show()
		end
	end)
end

local OnRunStartFrom -- below

local function OnRunStart(args, sender, viaPeer)
	if not (IsLead(sender) or viaPeer) or type(args) ~= "table" then return end
	if args.dl ~= nil then
		-- A delta against a saved copy we don't keep: ask for the whole run.
		Send("run_request", {}, sender)
		return
	end
	if type(args.items) ~= "table" or not args.runId then return end
	if state.ended[args.runId] then return end
	if
		state.runId == args.runId
		and LC.session
		and LC.session.adapter == SLC
		and not LC.session.ended
	then
		return
	end
	state.runId = args.runId
	local expiresAt = tonumber(args.expiresAt)
	local remaining = expiresAt and math.max(0, expiresAt - GetServerTime()) or tonumber(args.timer)
	state.duration = tonumber(args.timer) or remaining
	state.deadline = remaining and remaining > 0 and (GetTime() + remaining) or nil
	if not state.shared then Send("council_sync_request", {}) end
	local items = ToItems(args.items)
	Prepare(items, function() LC:StartSession(SLC, items) end)
end

OnRunStartFrom = function(args, leadName, peer)
	VT:DebugPrint(
		"lootCouncil",
		("SLC run copy from %s (lead %s)"):format(tostring(peer), tostring(leadName))
	)
	OnRunStart(args, leadName, true)
end

local function OnItemsAdd(args, sender)
	if not IsLead(sender) or type(args) ~= "table" or type(args.items) ~= "table" then return end
	if not (LC.session and LC.session.adapter == SLC and not LC.session.ended) then return end
	local items = {}
	for index, item in pairs(ToItems(args.items)) do
		if not LC.session.items[index] then items[index] = item end
	end
	Prepare(items, function() LC:AddItems(items) end)
end

local function EndRun()
	if state.runId then state.ended[state.runId] = true end
	state.runId = nil
	state.deadline = nil
	if LC.session and LC.session.adapter == SLC then LC:EndSession() end
end

local function CountVotes(c)
	local n = 0
	for _ in pairs(c.voters) do
		n = n + 1
	end
	c.votes = n
end

---------------------------------------------------------------------------
-- Our answers (through LC:Respond / LC:Vote)
---------------------------------------------------------------------------
local function NoteMax() return state.shared and tonumber(state.shared.noteMax) or 64 end

function SLC:Respond(item, response, note)
	if item.isRoll then
		if response == "ROLL" then
			state.pendingRoll = { ses = item.session, expires = GetTime() + 3 }
			RandomRoll(1, 100)
		end
		item.isRoll = nil
		return
	end
	if note and #note > NoteMax() then note = note:sub(1, NoteMax()) end
	local r = type(response) == "number" and response or nil
	if response == "TIMEOUT" then note = note or "timeout" end
	Send(
		"response",
		{ s = item.session, r = r, n = note ~= "" and note or nil, g = GearPayload(item) }
	)
	local c = LC:Candidate(item.session, Me())
	if c then c.response = r or "PASS" end
end

function SLC:Vote(item, candidate, delta)
	Send("vote", { s = item.session, c = candidate, v = delta == 1 })
	local c = LC:Candidate(item.session, candidate)
	if c then
		c.voters[Me()] = delta == 1 or nil
		CountVotes(c)
	end
end

---------------------------------------------------------------------------
-- Lead side (Session:Start / Award / End)
---------------------------------------------------------------------------
local ScheduleSweep, SaveLeadRun -- below

local function NextId()
	lead.counter = lead.counter + 1
	return ("%d-%d"):format(GetServerTime(), lead.counter)
end

local function ItemPayload(entry)
	return { id = entry.id, link = entry.link, owner = entry.owner, boss = entry.boss }
end

-- After the answer window opens, candidates who never answered are marked: "NOTHING" if they run a
-- loot council addon we have heard from, "NO_ADDON" otherwise (SimpleLootCouncil "sweep").
local function KnownAddon(name)
	for _, list in pairs(LC.versions) do
		if list[name] then return true end
	end
	return false
end

local function ApplySweep(indices, noAddon)
	for _, index in ipairs(type(indices) == "table" and indices or {}) do
		local item = SessionItem(index)
		if item and not item.awarded then
			for name, c in pairs(item.candidates) do
				if c.response == "ANNOUNCED" then
					local none
					if noAddon then
						none = noAddon[name]
					else
						none = not KnownAddon(name)
					end
					c.response = none and "NO_ADDON" or "NOTHING"
				end
			end
		end
	end
	LC:Refresh()
end

ScheduleSweep = function(indices)
	if #indices == 0 then return end
	local runId = lead.runId
	C_Timer.After(10 + 0.5 * #indices, function()
		if lead.runId ~= runId or not SessionItem(indices[1]) then return end
		local list, seen = {}, {}
		for _, index in ipairs(indices) do
			local item = SessionItem(index)
			for name, c in pairs(item and item.candidates or {}) do
				if c.response == "ANNOUNCED" and not seen[name] then
					seen[name] = true
					if not KnownAddon(name) then list[#list + 1] = name end
				end
			end
		end
		table.sort(list)
		local none = {}
		for _, name in ipairs(list) do
			none[name] = true
		end
		Send("sweep", { s = indices, j = 1, na = #list > 0 and list or nil })
		ApplySweep(indices, none)
	end)
end

-- The whole run as SimpleLootCouncil's snapshot (run_start with snapshotVersion 1): every row for
-- the council, only their own row for a raider.
local function ItemString(link) return type(link) == "string" and link:match("item:[%d:-]+") or nil end

local function Row(c)
	local row = {
		voters = {},
		note = c.note,
		gear1 = ItemString(c.gear1),
		gear2 = ItemString(c.gear2),
		diff = c.diff,
		ilvl = c.ilvl,
		tierWorn = c.tierWorn,
		tierBags = c.tierBags,
		roll = c.roll,
	}
	if type(c.response) == "number" then
		row.status, row.response = "RESPONDED", c.response
	elseif c.response == "PASS" or c.response == "AUTOPASS" then
		row.status = "PASS"
	elseif c.response == "NOTHING" or c.response == "NO_ADDON" then
		row.status = c.response
	else
		row.status = "ANNOUNCED"
	end
	for voter in pairs(c.voters or {}) do
		row.voters[voter] = true
	end
	return row
end

local function GroupKey()
	local names = {}
	for name in LC:GroupIterator() do
		names[#names + 1] = name
	end
	table.sort(names)
	return table.concat(names, "\0")
end

local function Snapshot(onlyName)
	local items = {}
	for i, entry in ipairs(lead.items) do
		local item = LC.session and LC.session.items[i]
		local rows = {}
		for name, c in pairs(item and item.candidates or {}) do
			if not onlyName or name == onlyName then rows[name] = Row(c) end
		end
		items[i] = {
			id = entry.id,
			link = entry.link,
			owner = entry.owner,
			boss = entry.boss,
			awarded = entry.awarded,
			delivered = entry.delivered or false,
			awardSeq = entry.awardSeq,
			candidates = rows,
		}
	end
	return {
		snapshotVersion = 1,
		candidateOnly = onlyName,
		runId = lead.runId,
		items = items,
		lootMaster = Me(),
		groupKey = GroupKey(),
		timer = state.duration,
		expiresAt = lead.expiresAt,
		savedAt = GetServerTime(),
		coins = {},
	}
end

-- Our own run as lead, kept across a reload (restored if we still lead within the hour).
SaveLeadRun = function()
	if not lead.runId then
		LC:GlobalDB().slcRun = nil
		return
	end
	local snap = Snapshot()
	snap.counter, snap.seq = lead.counter, lead.seq
	LC:GlobalDB().slcRun = snap
end

local function RestoreLeadRun()
	local snap = LC:GlobalDB().slcRun
	if type(snap) ~= "table" or lead.runId or not snap.runId then return end
	if
		GetServerTime() - (snap.savedAt or 0) > 3600
		or snap.lootMaster ~= Me()
		or not LC:IsLead(SLC)
	then
		return
	end
	lead.runId, lead.counter, lead.seq, lead.expiresAt =
		snap.runId, snap.counter or 0, snap.seq or 0, snap.expiresAt
	lead.items = {}
	for i, entry in ipairs(snap.items or {}) do
		lead.items[i] = {
			id = entry.id,
			link = entry.link,
			owner = entry.owner,
			boss = entry.boss,
			awarded = entry.awarded,
			delivered = entry.delivered,
			awardSeq = entry.awardSeq,
		}
	end
	state.runId, state.duration = snap.runId, snap.timer
	local list = ToItems(snap.items)
	Prepare(list, function()
		LC:StartSession(SLC, list)
		LC:Print("Your SimpleLootCouncil session was restored after the reload.")
		Send("run_state", { i = lead.runId })
	end)
end

function SLC:RunId() return lead.runId or state.runId end

function SLC:StartLeadSession(items)
	local running = lead.runId and LC.session and LC.session.adapter == SLC and not LC.session.ended
	local timeout = LC:LeadDB("slc").timeout
	if not running then
		lead.items = {}
		lead.runId = NextId()
	end
	local added, first = {}, #lead.items + 1
	for _, item in ipairs(items) do
		local entry = { id = NextId(), link = item.link, owner = item.owner, boss = item.boss }
		lead.items[#lead.items + 1] = entry
		added[#lead.items] = ItemPayload(entry)
	end
	if running then
		Send("items_add", { items = added })
		local list = ToItems(added)
		Prepare(list, function() LC:AddItems(list) end)
		local indices = {}
		for index in pairs(added) do
			indices[#indices + 1] = index
		end
		ScheduleSweep(indices)
		return
	end
	-- SimpleLootCouncil takes 30 to 180 seconds, or no timer.
	local timer = timeout > 0 and math.min(180, math.max(30, timeout)) or nil
	local payload = { runId = lead.runId, timer = timer, items = {} }
	for i, entry in ipairs(lead.items) do
		payload.items[i] = ItemPayload(entry)
	end
	BroadcastCouncil()
	SendHandling()
	Send("run_start", payload)
	-- Our own messages don't come back to us: apply the run here, like SimpleLootCouncil does.
	state.runId = lead.runId
	state.duration = timer
	state.deadline = timer and (GetTime() + timer) or nil
	lead.expiresAt = timer and (GetServerTime() + timer) or nil
	local list = ToItems(payload.items)
	Prepare(list, function() LC:StartSession(SLC, list) end)
	local indices = {}
	for i = first, #lead.items do
		indices[#indices + 1] = i
	end
	ScheduleSweep(indices)
	SaveLeadRun()
end

function SLC:Award(item, winner, info, _, reasonText)
	local entry = lead.items[item.session]
	if entry then entry.awarded = winner end
	lead.seq = lead.seq + 1
	if entry then entry.awardSeq = lead.seq end
	Send("award", { s = item.session, w = winner, r = reasonText, q = lead.seq })
	SaveLeadRun()
	if info and info.noLog then return end
	local history =
		LC:BuildHistoryEntry(item, winner, info, item.candidates[winner], reasonText ~= nil)
	LC:AddHistory(winner, history)
	if LC:LeadDB("slc").sendHistory then
		SLC:ShareHistory(winner, history, item.session, reasonText)
	end
end

-- Our history entry (RCLootCouncil shape) as a SimpleLootCouncil history row, and back.
function SLC:ShareHistory(winner, e, session, reasonText)
	local c = type(e.color) == "table" and e.color or {}
	Send("history", {
		e = {
			id = e.id,
			link = e.lootWon,
			winner = winner,
			session = session,
			runId = lead.runId,
			owner = e.owner,
			responseText = e.response,
			responseID = e.responseID,
			r = c[1],
			g = c[2],
			b = c[3],
			date = e.date,
			time = e.time,
			epoch = GetServerTime(),
			difficultyID = e.difficultyID,
			boss = e.boss,
			note = e.note,
			votes = e.votes,
			groupSize = e.groupSize,
			reason = reasonText,
			delivered = false,
		},
	})
end

local function FromSlcHistory(row)
	if
		type(row) ~= "table"
		or type(row.link) ~= "string"
		or type(row.winner) ~= "string"
		or type(row.id) ~= "string"
	then
		return
	end
	return row.winner,
		{
			lootWon = row.link,
			date = row.date,
			time = row.time,
			instance = row.instance,
			boss = row.boss or _G.UNKNOWN,
			votes = row.votes,
			response = row.coin and "Bonus Roll" or row.reason or row.responseText or "",
			responseID = row.responseID or 0,
			color = { row.r or 1, row.g or 1, row.b or 1, 1 },
			class = LC:ClassOf(row.winner),
			isAwardReason = row.reason ~= nil,
			difficultyID = row.difficultyID,
			groupSize = row.groupSize,
			note = row.note,
			id = row.id,
			owner = row.owner or row.winner,
		}
end

function SLC:SendHistory(winner, entry) LC:AddHistory(winner, entry) end

-- An answer the lead recorded for someone (a whisper).
function SLC:SetResponse(item, name, response, note, g1, g2)
	local function str(link) return link and link:match("item:[%d:-]+") end
	Send("whisper", {
		s = item.session,
		c = name,
		r = type(response) == "number" and response or nil,
		n = note,
		g = { g1 = str(g1), g2 = str(g2) },
	})
end

function SLC:SendRolls(item, rolls)
	item.slcRound = (item.slcRound or 0) + 1
	Send("rolls", { s = item.session, k = item.slcRound, r = rolls })
end

function SLC:RequestRolls(item)
	item.slcAsk = (item.slcAsk or 0) + 1
	Send("roll_ask", { ss = { item.session }, k = { [item.session] = item.slcAsk } })
end

function SLC:OnLeadAccepted()
	if LC:IsLead(SLC) then
		BroadcastCouncil()
		SendHandling()
	end
end

function SLC:EndLeadSession()
	local id = lead.runId
	Send("run_end", {})
	if id then Send("run_state", { x = id }) end
	lead.runId = nil
	SaveLeadRun()
	EndRun()
end

-- A raider asks for the run (joined late or reloaded): send it to them.
local function OnRunRequest(_, sender)
	if not LC:IsLead(SLC) then return end
	if not (lead.runId and LC.session and LC.session.adapter == SLC and not LC.session.ended) then
		Send("run_state", {}, sender)
		return
	end
	Send("run_start", Snapshot(not state.council[sender] and sender or nil), sender)
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Raider side: tradeable loot, deliveries, bonus rolls, start requests, shared bags
---------------------------------------------------------------------------
function SLC:ReportTradeable(link, tradeable)
	local leadName = SLC:Lead()
	if not (tradeable and state.handling and leadName) or SLC:IsPlayerLead() then return end
	Send("tradeable", { link = link }, leadName)
end

-- We traded an awarded item to its winner: tell the group it was delivered.
function SLC:OnTradeComplete(link, winner, entry)
	if not (entry and entry.runId and entry.ses) then return end
	Send("delivered", { s = entry.ses, w = winner, l = link, i = entry.runId })
	local item = SessionItem(entry.ses)
	if item then item.delivered = true end
	local saved = lead.items[entry.ses]
	if saved then saved.delivered = true end
end

-- A council member may ask the lead to start a session with their items (lead setting "council queue").
function SLC:CanRequestStart()
	return state.shared
			and state.shared.startRequests
			and state.council[Me()]
			and not SLC:IsPlayerLead()
			and SLC:Lead() ~= nil
		or false
end

function SLC:RequestStart(items)
	local list = {}
	for i, item in ipairs(items) do
		if i > 32 then break end
		list[i] = { l = item.link, o = item.owner or Me(), b = item.boss }
	end
	Send("start_request", { items = list })
	LC:Print(
		("Asked %s to start the session with %d item(s)."):format(LC:ShortName(SLC:Lead()), #list)
	)
end

local function BonusRollResult(typeIdentifier, itemLink, quantity)
	if
		typeIdentifier ~= "item"
		or not itemLink
		or issecretvalue(itemLink)
		or not IsInGroup()
		or not state.handling
	then
		return
	end
	local str = itemLink:match("item:[%d:-]+")
	if str then Send("coin", { l = str, t = GetServerTime(), b = LC.lastBoss, q = quantity }) end
end

-- Shared bags: what the lead and (if allowed) the council hold that can still be traded.
LC.sharedBags = {} -- [owner] = { at = time(), items = { { link, secondsLeft, owed } } }
local lastBagDigest

local function SharingBags()
	if not IsInGroup() then return false end
	if LC:IsLead(SLC) then return true end
	return state.shared and state.shared.councilBags and state.council[Me()] or false
end

local function PushBags(force, target)
	if not SharingBags() then return end
	local items, parts = {}, {}
	for i, entry in ipairs(LC:TradeableItems()) do
		local str = entry.link:match("item:[%d:-]+")
		items[i] = { l = str, s = math.floor(entry.secondsLeft), e = true }
		parts[i] = str
	end
	local digest = table.concat(parts, "\n")
	if not force and not target and digest == lastBagDigest then return end
	lastBagDigest = digest
	Send("bags", { items = items }, target)
	LC.sharedBags[Me()] = { at = time(), items = items }
	LC:Refresh()
end

local bagPushQueued = false
local function QueueBagPush()
	if bagPushQueued then return end
	bagPushQueued = true
	C_Timer.After(2, function()
		bagPushQueued = false
		PushBags()
	end)
end

-- Raider side of attendance: the lead sends who was there for each boss ("pull").
function SLC:SendAttendance(entry, encounterID, success)
	if not LC:IsLead(SLC) then return end
	local guids = {}
	for _, member in ipairs(entry.members or {}) do
		local unit = LC:UnitOf(member)
		local guid = unit and LC:ShortGUID(unit)
		if guid then guids[#guids + 1] = guid end
	end
	table.sort(guids)
	lead.pullCounter = (lead.pullCounter or 0) + 1
	Send("pull", {
		id = ("%d-%d"):format(GetServerTime(), lead.pullCounter),
		e = encounterID,
		n = entry.boss,
		d = entry.difficultyID,
		k = success and 1 or 0,
		p = guids,
	})
end

-- Council list and answers offered to someone (SimpleLootCouncil "config_offer").
local function OfferedMember(key, value)
	local name, guid = key, LC:CouncilGUID(key, value)
	if key:find("^Player%-") then name = LC:NameFromGUID(key) end
	return name and { n = name, g = guid and guid:gsub("^Player%-", "") or nil }
end

local function OfferedCouncil(rules)
	local members, ranks = {}, {}
	for key, value in pairs(rules.council) do
		members[#members + 1] = OfferedMember(key, value)
	end
	for i = 1, rules.councilRank do
		ranks[#ranks + 1] = GuildControlGetRankName(i)
	end
	return { m = members, rk = ranks, gd = GetGuildInfo("player") }
end

-- SimpleLootCouncil never tells whether an offer was accepted: onSent runs when it is sent.
function SLC:SendRules(target, rules, onSent)
	if not Active() then return LC:Print("The SimpleLootCouncil protocol is off.") end
	local responses = {}
	for i = 1, rules.numButtons do
		local r = rules.responses[i]
		responses[i] = {
			id = r.id or ("CUSTOM" .. i),
			t = r.text,
			r = r.color[1],
			g = r.color[2],
			b = r.color[3],
			a = r.autoroll,
		}
	end
	if Send("config_offer", { c = OfferedCouncil(rules), rs = responses }, target) then
		LC:Print(
			("Sent your council and answers to %s (SimpleLootCouncil)."):format(
				LC:ShortName(target)
			)
		)
		if onSent then onSent() end
	end
end

-- Rank names only mean something in the same guild.
local function OfferedRank(part)
	if type(part.rk) ~= "table" or not part.gd or part.gd ~= GetGuildInfo("player") then
		return 0
	end
	local highest = 0
	for i = 1, GuildControlGetNumRanks() do
		if tContains(part.rk, GuildControlGetRankName(i)) then highest = i end
	end
	return highest
end

local function ImportCouncil(rules, part)
	rules.council, rules.councilRank = {}, OfferedRank(part)
	for _, m in ipairs(part.m) do
		local name = type(m) == "table" and type(m.n) == "string" and LC:NormalizeName(m.n)
		if name then rules.council[name] = type(m.g) == "string" and ("Player-" .. m.g) or true end
	end
end

local function OfferedColor(r)
	return { tonumber(r.r) or 1, tonumber(r.g) or 1, tonumber(r.b) or 1, 1 }
end

local function ImportAnswer(rules, i, r)
	local button = rules.buttons[i]
	if button.text ~= r.t then button.whisperKey = ("%s, %d"):format(r.t:lower(), i) end
	button.text = r.t
	rules.responses[i] = {
		text = r.t,
		color = OfferedColor(r),
		id = type(r.id) == "string" and r.id or nil,
		autoroll = r.a == true or nil,
	}
end

local function ImportAnswers(rules, answers)
	local count = 0
	for _, r in ipairs(answers) do
		if count == LC.MAX_BUTTONS then break end
		if type(r) == "table" and type(r.t) == "string" then
			count = count + 1
			ImportAnswer(rules, count, r)
		end
	end
	if count > 0 then rules.numButtons = count end
end

-- An offer holds the council, the answers or both; what it lacks stays as it is in `rules`.
function SLC:ImportRules(rules, offer)
	if type(offer.c) == "table" and type(offer.c.m) == "table" then
		ImportCouncil(rules, offer.c)
	end
	if type(offer.rs) == "table" then ImportAnswers(rules, offer.rs) end
end

E.PopupDialogs.VT_LOOTCOUNCIL_SLC_CONFIG = {
	text = "%s sends you their loot council rules (SimpleLootCouncil: council and answers). Save them as a rule set?",
	button1 = _G.ACCEPT,
	button2 = _G.DECLINE,
	OnAccept = function(_, data) LC:ReceiveRules(data) end,
	timeout = 60,
	whileDead = 1,
	hideOnEscape = 1,
}

local function OnConfigOffer(args, sender)
	if type(args.to) == "table" and not tContains(args.to, LC:ShortGUID("player")) then return end
	if not LC:DB().allowSync then return end
	local hasCouncil = type(args.c) == "table"
	if not hasCouncil and type(args.rs) ~= "table" then return end
	E:StaticPopup_Show("VT_LOOTCOUNCIL_SLC_CONFIG", LC:ShortName(sender), nil, {
		protocol = "slc",
		sender = sender,
		payload = args,
		guild = hasCouncil and args.c.gd or nil,
	})
end

-- Start requests from the council, when the lead asks to approve them.
local pendingStart

E.PopupDialogs.VT_LOOTCOUNCIL_START_REQUEST = {
	text = "%s asks you to start the loot session with %s item(s). Start it?",
	button1 = _G.ACCEPT,
	button2 = _G.DECLINE,
	OnAccept = function(_, data)
		if pendingStart ~= data then return end
		pendingStart = nil
		for _, item in ipairs(data.items) do
			LC:AddLeadItem(item.link, item.owner, true)
		end
		LC:StartLeadSession()
		Send(
			"start_ack",
			{ ok = LC.session ~= nil and not LC.session.ended or nil, why = nil },
			data.who
		)
	end,
	OnCancel = function(_, data)
		if pendingStart ~= data then return end
		pendingStart = nil
		Send("start_ack", { ok = false, why = "declined" }, data.who)
	end,
	timeout = 120,
	whileDead = 1,
	hideOnEscape = 1,
}

local function OnStartRequest(args, sender)
	if not LC:IsLead(SLC) then return end
	local mode = LC:LeadDB("slc").councilQueue
	local function Reply(ok, why) Send("start_ack", { ok = ok, why = why }, sender) end
	if mode == "off" then return Reply(false, "disabled") end
	if not state.council[sender] then return Reply(false, "not_council") end
	if LC:LeadsSession() then return Reply(false, "running") end
	if pendingStart then return Reply(false, "busy") end
	local items = {}
	for i, entry in ipairs(type(args.items) == "table" and args.items or {}) do
		if i > 32 then break end
		if
			type(entry) == "table"
			and type(entry.l) == "string"
			and entry.l:find("|Hitem:", 1, true)
		then
			local owner = type(entry.o) == "string" and entry.o or sender
			if owner == sender or LC:UnitOf(owner) then
				items[#items + 1] = {
					link = entry.l,
					owner = owner,
					boss = type(entry.b) == "string" and entry.b or nil,
				}
			end
		end
	end
	if #items == 0 and #LC.leadItems == 0 then return Reply(false, "empty") end
	if mode == "start" then
		for _, item in ipairs(items) do
			LC:AddLeadItem(item.link, item.owner, true)
		end
		LC:StartLeadSession()
		return Reply(
			LC:LeadsSession() and true or false,
			not LC:LeadsSession() and "not_started" or nil
		)
	end
	pendingStart = { who = sender, items = items }
	E:StaticPopup_Show("VT_LOOTCOUNCIL_START_REQUEST", LC:ShortName(sender), #items, pendingStart)
end

local START_DECLINED = {
	disabled = "the lead hasn't turned on start requests",
	not_council = "you aren't on the council",
	running = "a session is already running",
	busy = "another request is waiting",
	empty = "there is nothing to hand out",
	declined = "the lead declined",
	expired = "the request expired",
	not_started = "the session couldn't start",
}

local handlers = {
	sweep = function(args, sender)
		if not IsLead(sender) then return end
		local none
		if args.j then
			none = {}
			for _, name in ipairs(type(args.na) == "table" and args.na or {}) do
				if type(name) == "string" then none[name] = true end
			end
		end
		ApplySweep(args.s, none)
	end,
	coin = function(args, sender)
		if type(args.l) ~= "string" then return end
		local link = select(2, C_Item.GetItemInfo(args.l)) or args.l
		if LC:IsLead(SLC) then
			local entry = LC:BuildHistoryEntry(
				{ link = link, boss = type(args.b) == "string" and args.b or nil },
				sender,
				{ text = "Bonus Roll", color = { 1, 0.8, 0, 1 } },
				nil,
				true
			)
			LC:AddHistory(sender, entry)
			if LC:LeadDB("slc").sendHistory then
				SLC:ShareHistory(sender, entry, nil, "Bonus Roll")
			end
			LC:Print(("%s won %s with a bonus roll."):format(LC:ClassColoredName(sender), link))
		end
	end,
	delivered = function(args)
		local item = SessionItem(args.s)
		if item then
			item.delivered = true
			LC:Refresh()
		end
		local saved = lead.items[args.s]
		if saved then saved.delivered = true end
	end,
	undelivered = function(args, sender)
		if SLC:IsPlayerLead() and type(args.l) == "string" then
			LC:Print(
				("%s couldn't hand %s to %s."):format(
					LC:ClassColoredName(sender),
					args.l,
					LC:ShortName(args.w or "?")
				)
			)
		end
	end,
	tradeable = function(args, sender)
		if not LC:IsLead(SLC) or type(args.link) ~= "string" then return end
		if LC:TakeLeadLoot(args.link, sender) then return end
		LC:AddLeadItem(args.link, sender, true)
		LC:Print(
			("%s can trade %s: added to the loot list."):format(
				LC:ClassColoredName(sender),
				args.link
			)
		)
	end,
	start_request = OnStartRequest,
	start_ack = function(args, sender)
		if not IsLead(sender) then return end
		if args.ok then
			wipe(LC.leadItems)
			LC:Print("The lead started the session.")
		else
			LC:Print(
				"Start request declined: "
					.. (START_DECLINED[args.why] or tostring(args.why or "no reason given"))
					.. "."
			)
		end
		LC:Refresh()
	end,
	bags = function(args, sender)
		if
			not (
				IsLead(sender)
				or (state.shared and state.shared.councilBags and state.council[sender])
			)
		then
			return
		end
		if type(args.items) ~= "table" then return end
		LC.sharedBags[sender] = { at = time(), items = args.items }
		LC:Refresh()
	end,
	bags_request = function(_, sender)
		if SharingBags() then PushBags(true, sender) end
	end,
	history = function(args, sender)
		if not IsLead(sender) then return end
		local winner, entry = FromSlcHistory(args.e)
		if winner then LC:AddHistory(winner, entry) end
	end,
	pull = function(args, sender)
		if not IsLead(sender) or not LC:DB().recordAttendance or type(args.p) ~= "table" then
			return
		end
		local log = LC:GlobalDB().attendance
		for _, old in ipairs(log) do
			if old.slcId == args.id then return end
		end
		local members = {}
		for _, guid in ipairs(args.p) do
			local name = type(guid) == "string" and LC:NameFromGUID("Player-" .. guid)
			if name then members[#members + 1] = name end
		end
		log[#log + 1] = {
			boss = args.n,
			difficultyID = args.d,
			date = date("%Y/%m/%d %H:%M"),
			members = members,
			slcId = args.id,
		}
	end,
	config_offer = OnConfigOffer,
	-- Another raider's copy of the run, when the lead couldn't answer (only a full copy is used).
	run_reply = function(args, sender)
		if type(args) ~= "table" or args.p or args.snapshotVersion ~= 1 then return end
		if LC.session and LC.session.adapter == SLC and not LC.session.ended then return end
		if args.lootMaster and args.lootMaster ~= SLC:Lead() then return end
		args.dl = nil
		local lead0 = SLC:Lead()
		if lead0 then OnRunStartFrom(args, lead0, sender) end
	end,
	hello = function(args, sender)
		if type(args.v) == "string" then LC:RecordVersion("slc", sender, args.v) end
	end,
	version = function(args, sender)
		if type(args.v) == "string" then LC:RecordVersion("slc", sender, args.v) end
	end,
	hello_digest = function(args, sender)
		if sender ~= state.leader or type(args.e) ~= "table" then return end
		for _, entry in ipairs(args.e) do
			local name = type(entry) == "table"
				and type(entry.v) == "string"
				and LC:NameFromGUID(entry.g)
			if name then LC:RecordVersion("slc", name, entry.v) end
		end
	end,
	version_request = function(_, sender) SLC:Hello(sender) end,
	council = function(args, sender)
		if not (sender == state.leader or IsLead(sender)) or SLC:IsPlayerLead() then return end
		ApplyConfig(args.config)
		if type(args.guids) == "table" then
			state.council = {}
			for _, guid in ipairs(args.guids) do
				local name = LC:NameFromGUID(guid)
				if name then state.council[name] = true end
			end
		end
		LC:Refresh()
	end,
	council_sync_request = function(_, sender)
		if LC:IsLead(SLC) then BroadcastCouncil(sender) end
	end,
	handling = function(args, sender)
		if IsLead(sender) then state.handling = args.on == true and args.funnel == true end
	end,
	handling_request = function(_, sender)
		if LC:IsLead(SLC) then SendHandling(sender) end
	end,
	run_start = OnRunStart,
	run_request = OnRunRequest,
	items_add = OnItemsAdd,
	run_end = function(_, sender)
		if IsLead(sender) then EndRun() end
	end,
	run_state = function(args, sender)
		if not IsLead(sender) then return end
		if type(args.x) == "string" and args.x == state.runId then return EndRun() end
		if type(args.i) == "string" and args.i ~= state.runId and not state.ended[args.i] then
			Send("run_request", {}, sender)
		end
	end,
	response = function(args, sender)
		local c = SessionItem(args.s) and LC:Candidate(args.s, sender)
		if not c then return end
		local note = type(args.n) == "string" and args.n or nil
		if type(args.r) == "number" then
			c.response = args.r
		else
			c.response = (note and note:find("^auto: ")) and "AUTOPASS" or "PASS"
		end
		c.note = note
		local g = type(args.g) == "table" and args.g or {}
		c.gear1, c.gear2, c.diff, c.ilvl = g.g1, g.g2, g.d, g.il
		c.tierWorn, c.tierBags = g.tm, g.tb
		LC:Refresh()
	end,
	note = function(args, sender)
		local c = SessionItem(args.s) and LC:Candidate(args.s, sender)
		if c and type(args.n) == "string" then
			c.note = args.n
			LC:Refresh()
		end
	end,
	response_set = function(args, sender)
		local c = IsLead(sender) and SessionItem(args.s) and LC:Candidate(args.s, args.c)
		if c then
			c.response = type(args.r) == "number" and args.r or "PASS"
			LC:Refresh()
		end
	end,
	vote = function(args, sender)
		if type(args.c) ~= "string" or not (state.council[sender] or IsLead(sender)) then return end
		local c = SessionItem(args.s) and LC:Candidate(args.s, args.c)
		if not c then return end
		c.voters[sender] = args.v == true or nil
		CountVotes(c)
		LC:Refresh()
	end,
	whisper = function(args, sender)
		local c = IsLead(sender)
			and SessionItem(args.s)
			and type(args.c) == "string"
			and LC:Candidate(args.s, args.c)
		if not c then return end
		c.response = type(args.r) == "number" and args.r or "PASS"
		c.note = type(args.n) == "string" and args.n or nil
		local g = type(args.g) == "table" and args.g or {}
		c.gear1, c.gear2 = g.g1, g.g2
		LC:Refresh()
	end,
	rolls = function(args, sender)
		local item = IsLead(sender) and SessionItem(args.s)
		if not (item and type(args.r) == "table") then return end
		item.slcRound = tonumber(args.k) or item.slcRound
		for name, value in pairs(args.r) do
			local c = type(name) == "string" and tonumber(value) and LC:Candidate(args.s, name)
			if c then c.roll = value end
		end
		LC:Refresh()
	end,
	roll = function(args, sender)
		local c = IsLead(sender)
			and SessionItem(args.s)
			and type(args.c) == "string"
			and LC:Candidate(args.s, args.c)
		if c and tonumber(args.v) then
			c.roll = args.v
			LC:Refresh()
		end
	end,
	roll_own = function(args, sender)
		local c = SessionItem(args.s) and LC:Candidate(args.s, sender)
		if c and tonumber(args.v) then
			c.roll = args.v
			LC:Refresh()
		end
	end,
	roll_one = function(args, sender)
		local c = IsLead(sender)
			and SessionItem(args.s)
			and type(args.c) == "string"
			and LC:Candidate(args.s, args.c)
		if c then
			c.roll = tonumber(args.v)
			LC:Refresh()
		end
	end,
	roll_clear = function(args, sender)
		if not (IsLead(sender) and type(args.k) == "table") then return end
		for ses, round in pairs(args.k) do
			local item = SessionItem(tonumber(ses))
			if item then
				item.slcRound = tonumber(round) or item.slcRound
				for _, c in pairs(item.candidates) do
					c.roll = nil
				end
			end
		end
		LC:Refresh()
	end,
	roll_ask = function(args, sender)
		if not (IsLead(sender) and type(args.ss) == "table") then return end
		if type(args.w) == "table" and not tContains(args.w, Me()) then return end
		local asked = false
		for _, ses in ipairs(args.ss) do
			local item = SessionItem(ses)
			if item and not item.awarded then
				item.isRoll = true
				item.rolled, item.response, item.autopass = nil, nil, nil
				asked = true
			end
		end
		if asked then
			LC:Print(LC:ClassColoredName(sender) .. " asks you to roll.")
			LC:Refresh(true)
			if LC.window then LC.window:Show() end
		end
	end,
	award = function(args, sender)
		local item = IsLead(sender) and SessionItem(args.s)
		if item and type(args.w) == "string" then
			item.awarded = args.w
			LC:Refresh()
		end
	end,
	unaward = function(args, sender)
		local item = IsLead(sender) and SessionItem(args.s)
		if item then
			item.awarded = nil
			LC:Refresh()
		end
	end,
	item_remove = function(args, sender)
		local item = IsLead(sender) and SessionItem(args.s)
		if item then
			item.removed = true
			LC:Refresh()
		end
	end,
}

local function Dispatch(command, args, sender)
	if type(command) ~= "string" then return end
	args = type(args) == "table" and args or {}
	if command == "batch" then
		for _, inner in ipairs(type(args.l) == "table" and args.l or {}) do
			if
				type(inner) == "table"
				and (inner.c == "response" or inner.c == "note" or inner.c == "vote")
			then
				Dispatch(inner.c, inner.a, sender)
			end
		end
		return
	end
	-- A message for another run than the one we follow is stale.
	if RUN_SCOPED[command] and args.i ~= nil and state.runId ~= nil and args.i ~= state.runId then
		return
	end
	local handler = handlers[command]
	if not handler then return end
	VT:DebugPrint("lootCouncil", ("SLC recv %s from %s"):format(command, tostring(sender)))
	local ok, err = pcall(handler, args, sender)
	if not ok then
		LC:Print(("error handling SimpleLootCouncil '%s': %s"):format(command, tostring(err)))
	end
end

local partial = {} -- [sender .. id] = { pieces = {}, got = n, total = n, at = time }
local PREFIX_SET = { SLCc = true, SLCb = true, SLCp = true }

local function OnAddonMessage(prefix, body, _, sender)
	if not PREFIX_SET[prefix] or not Active() or issecretvalue(body) or issecretvalue(sender) then
		return
	end
	local name = LC:NormalizeName(sender)
	if not name or name == Me() then return end
	local kind = body:byte(1)
	local escaped
	if kind == 83 then -- "S"
		escaped = body:sub(2)
	elseif kind == 67 and #body > 4 then -- "C"
		local id, seq, total = body:byte(2) - 1, body:byte(3) - 1, body:byte(4) - 1
		local key = name .. ":" .. id
		local buffer = partial[key]
		if not buffer or buffer.total ~= total or GetTime() - buffer.at > 30 then
			buffer = { pieces = {}, got = 0, total = total, at = GetTime() }
			partial[key] = buffer
		end
		if not buffer.pieces[seq] then
			buffer.pieces[seq] = body:sub(5)
			buffer.got = buffer.got + 1
		end
		if buffer.got < total then return end
		partial[key] = nil
		escaped = table.concat(buffer.pieces, "", 1, total)
	else
		return
	end
	local message = Decode(escaped)
	if message then Dispatch(message.c, message.a, name) end
end

---------------------------------------------------------------------------
-- Presence, group loot, events
---------------------------------------------------------------------------
function SLC:Hello(target)
	if not Active() or not IsInGroup() then return end
	local spec = VT.API.GetSpecialization and VT.API.GetSpecialization()
	local specID = spec and VT.API.GetSpecializationInfo(spec) or nil
	Send("hello", { v = self.targetVersion, s = specID }, target)
end

local function OnStartLootRoll(rollID)
	if not (LC:DB().autoGroupLoot and state.handling) or SLC:IsPlayerLead() or not SLC:Lead() then
		return
	end
	local link = GetLootRollItemLink(rollID)
	local quality = select(4, GetLootRollItemInfo(rollID))
	if not link or (quality and quality >= Enum.ItemQuality.Legendary) then return end
	C_Timer.After(0.05, function() RollOnLoot(rollID, 0) end)
end

local function UpdateLeader()
	local was, wasLead = state.leader, SLC:IsPlayerLead()
	state.leader = IsInGroup() and LeaderName() or nil
	if not IsInGroup() then
		state.promote, state.shared, state.council, state.handling = nil, nil, {}, false
	end
	if state.leader ~= was then
		state.promote, state.shared, state.handling = nil, nil, false
		state.council = {}
	end
	if LC:IsLead(SLC) and not wasLead then
		C_Timer.After(2, function()
			if not LC:IsLead(SLC) then return end
			RestoreLeadRun()
			LC:Print(
				"You lead the loot council for this group (SimpleLootCouncil protocol). Items you loot go to the window's Lead tab."
			)
			BroadcastCouncil()
			SendHandling()
			Send("version_request", {})
		end)
	elseif LC:IsLead(SLC) then
		SLC:OnLeadSettingsChanged()
	end
end

-- Our own /roll after a roll request: report it (roll_own).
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
	local pending = state.pendingRoll
	if not (pending and ROLL_PATTERN) or issecretvalue(msg) then return end
	if GetTime() > pending.expires then
		state.pendingRoll = nil
		return
	end
	local who, roll, low, high = msg:match(ROLL_PATTERN)
	if
		not (who and LC:NormalizeName(who) == Me() and tonumber(low) == 1 and tonumber(high) == 100)
	then
		return
	end
	state.pendingRoll = nil
	local item = SessionItem(pending.ses)
	Send("roll_own", { s = pending.ses, v = tonumber(roll), k = item and item.slcRound or 0 })
	local c = LC:Candidate(pending.ses, Me())
	if c then c.roll = tonumber(roll) end
	LC:Refresh()
end

local events = CreateFrame("Frame")
local joined = false
events:SetScript("OnEvent", function(_, event, ...)
	if event == "CHAT_MSG_ADDON" then return OnAddonMessage(...) end
	if not Active() then return end
	if event == "START_LOOT_ROLL" then
		OnStartLootRoll(...)
	elseif event == "CHAT_MSG_SYSTEM" then
		OnSystemMessage(...)
	elseif event == "BONUS_ROLL_RESULT" then
		BonusRollResult(...)
	elseif event == "BAG_UPDATE_DELAYED" then
		if SharingBags() then QueueBagPush() end
	else
		UpdateLeader()
		if IsInGroup() and not joined then
			joined = true
			-- Say hello and ask the lead for a run in progress (and their council/config).
			C_Timer.After(3, function()
				SLC:Hello()
				if not SLC:IsPlayerLead() then
					Send("council_sync_request", {})
					Send("run_request", {})
					Send("bags_request", {})
				end
			end)
		elseif not IsInGroup() then
			joined = false
		end
	end
end)

function SLC:Init()
	for prefix in pairs(PREFIX_SET) do
		C_ChatInfo.RegisterAddonMessagePrefix(prefix)
	end
	LC:WhenUnrestricted(FlushQueue)
	for _, event in ipairs({
		"CHAT_MSG_ADDON",
		"GROUP_ROSTER_UPDATE",
		"PARTY_LEADER_CHANGED",
		"PLAYER_ENTERING_WORLD",
		"START_LOOT_ROLL",
		"CHAT_MSG_SYSTEM",
		"BONUS_ROLL_RESULT",
		"BAG_UPDATE_DELAYED",
	}) do
		events:RegisterEvent(event)
	end
end

function SLC:Update() UpdateLeader() end

LC:RegisterAdapter(SLC)
