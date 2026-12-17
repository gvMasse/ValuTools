local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local LC = VT.LootCouncil

-- SimpleLootCouncil protocol, written against SimpleLootCouncil 1.4.11 (and its EllesmereUI edition,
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
-- ApplyRunStart, Respond, Vote), Core/Council.lua (Broadcast, OnCouncil), Core/Config.lua
-- (ApplyShared), Core/Version.lua and Core/Loot.lua ("handling") against docs/loot-council-plan.md.

local SLC = {
	source = "slc",
	label = "SimpleLootCouncil",
	targetVersion = "1.4.11",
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
		return C_EncodingUtil.CompressString(cbor, Enum.CompressionMethod.Deflate, Enum.CompressionLevel.OptimizeForSize)
	end)
	return ok and result and Escape(result) or nil
end

local function Decode(escaped)
	local ok, value = pcall(function()
		local inflated = C_EncodingUtil.DecompressString(Unescape(escaped), Enum.CompressionMethod.Deflate)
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

local function IsLead(name) return name ~= nil and (name == SLC:Lead() or (not state.promote and name == state.leader)) end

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
		local db, list = LC:LeadDB(), {}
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
	if type(response) == "number" then return Responses()[response] or { text = "Answer " .. response } end
	return STATUS[response] or { text = tostring(response) }
end

local function ApplyConfig(config)
	if type(config) ~= "table" then return end
	local shared = state.shared or {}
	if type(config.responses) == "table" then
		local list = {}
		for i, entry in ipairs(config.responses) do
			if i > LC.MAX_BUTTONS or type(entry) ~= "table" then break end
			list[i] = { text = type(entry.t) == "string" and entry.t or ("Response " .. i), color = { entry.r or 0.8, entry.g or 0.8, entry.b or 0.8, 1 } }
		end
		if #list > 0 then shared.responses = list end
	end
	if type(config.vote) == "table" then shared.vote = config.vote end
	if type(config.noteMax) == "number" then shared.noteMax = config.noteMax end
	if config.lootMaster ~= nil then state.promote = type(config.lootMaster) == "string" and LC:NameFromGUID(config.lootMaster) or nil end
	state.shared = shared
end

-- Our council and settings, sent when we lead (Council:Broadcast).
local function BroadcastCouncil(target)
	if not SLC:IsPlayerLead() then return end
	local guids = {}
	for _, member in ipairs(LC:CouncilInGroup()) do
		if member.guid then guids[#guids + 1] = member.guid end
	end
	local db, responses = LC:LeadDB(), {}
	for i = 1, db.numButtons do
		local r = db.responses[i]
		responses[i] = { t = r.text, r = r.color[1], g = r.color[2], b = r.color[3], s = i }
	end
	local config = {
		responses = responses,
		vote = { selfVote = db.selfVote, multiVote = db.multiVote, hideVotes = db.hideVotes },
		noteMax = db.noteMaxLength,
		startRequests = false,
		councilMayStartRuns = false,
		councilBags = false,
		lootMaster = false,
	}
	Send("council", { guids = guids, config = config }, target)
	state.council = {}
	for _, member in ipairs(LC:CouncilInGroup()) do
		state.council[member.name] = true
	end
end

local function SendHandling(target) Send("handling", { on = true, funnel = LC:LeadDB().autoGroupLoot and true or false }, target) end

local resendPending = false

function SLC:OnLeadSettingsChanged()
	if resendPending then return end
	resendPending = true
	C_Timer.After(5, function()
		resendPending = false
		if SLC:IsPlayerLead() and LC:IsLead() then
			BroadcastCouncil()
			SendHandling()
		end
	end)
end

---------------------------------------------------------------------------
-- Runs
---------------------------------------------------------------------------
local function SessionItem(ses) return LC.session and LC.session.adapter == SLC and not LC.session.ended and LC.session.items[ses] end

local function GearPayload(item)
	local g1, g2 = LC:GetGear(item.equipLoc)
	local function str(link) return link and link:match("item:[%d:-]+") end
	return { g1 = str(g1), g2 = str(g2), d = LC:IlvlDiff(item.link, item.ilvl, g1, g2), il = select(2, GetAverageItemLevel()) }
end

local function ApplyRow(c, row)
	if row.status == "RESPONDED" and type(row.response) == "number" then
		c.response = row.response
	elseif row.status == "PASS" then
		c.response = (type(row.note) == "string" and row.note:find("^auto: ")) and "AUTOPASS" or "PASS"
	elseif row.status then
		c.response = row.status
	end
	c.note = row.note
	c.gear1, c.gear2, c.diff, c.ilvl = row.gear1 or c.gear1, row.gear2 or c.gear2, row.diff or c.diff, row.ilvl or c.ilvl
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
			items[index] = { session = index, link = entry.link, owner = entry.owner, boss = entry.boss, slcId = entry.id, rows = entry.candidates }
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
						item.candidates[name] = item.candidates[name] or { votes = 0, voters = {}, class = LC:ClassOf(name) }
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
				if not LC:DB().silentAutoPass then LC:Print("Auto passed on " .. (item.link or "?")) end
			end
		end
		done()
		if LC.window and LC:DB().autoOpen and (#LC:PendingItems() > 0 or SLC:IsCouncil()) then LC.window:Show() end
	end)
end

local function OnRunStart(args, sender)
	if not IsLead(sender) or type(args) ~= "table" then return end
	if args.dl ~= nil then
		-- A delta against a saved copy we don't keep: ask for the whole run.
		Send("run_request", {}, sender)
		return
	end
	if type(args.items) ~= "table" or not args.runId then return end
	if state.ended[args.runId] then return end
	if state.runId == args.runId and LC.session and LC.session.adapter == SLC and not LC.session.ended then return end
	state.runId = args.runId
	local expiresAt = tonumber(args.expiresAt)
	local remaining = expiresAt and math.max(0, expiresAt - GetServerTime()) or tonumber(args.timer)
	state.duration = tonumber(args.timer) or remaining
	state.deadline = remaining and remaining > 0 and (GetTime() + remaining) or nil
	if not state.shared then Send("council_sync_request", {}) end
	local items = ToItems(args.items)
	Prepare(items, function() LC:StartSession(SLC, items) end)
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
	Send("response", { s = item.session, r = r, n = note ~= "" and note or nil, g = GearPayload(item) })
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
local function NextId()
	lead.counter = lead.counter + 1
	return ("%d-%d"):format(GetServerTime(), lead.counter)
end

local function ItemPayload(entry) return { id = entry.id, link = entry.link, owner = entry.owner, boss = entry.boss } end

function SLC:StartLeadSession(items)
	local running = lead.runId and LC.session and LC.session.adapter == SLC and not LC.session.ended
	local timeout = LC:LeadDB().timeout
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
	local list = ToItems(payload.items)
	Prepare(list, function() LC:StartSession(SLC, list) end)
	if first > 1 then return end
end

function SLC:Award(item, winner, info, _, reasonText)
	local entry = lead.items[item.session]
	if entry then entry.awarded = winner end
	lead.seq = lead.seq + 1
	Send("award", { s = item.session, w = winner, r = reasonText, q = lead.seq })
	if info and info.noLog then return end
	LC:AddHistory(winner, LC:BuildHistoryEntry(item, winner, info, item.candidates[winner], reasonText ~= nil))
end

function SLC:SendHistory(winner, entry) LC:AddHistory(winner, entry) end

-- An answer the lead recorded for someone (a whisper).
function SLC:SetResponse(item, name, response, note, g1, g2)
	local function str(link) return link and link:match("item:[%d:-]+") end
	Send("whisper", { s = item.session, c = name, r = type(response) == "number" and response or nil, n = note, g = { g1 = str(g1), g2 = str(g2) } })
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
	if SLC:IsPlayerLead() and LC:IsLead() then
		BroadcastCouncil()
		SendHandling()
	end
end

function SLC:EndLeadSession()
	local id = lead.runId
	Send("run_end", {})
	if id then Send("run_state", { x = id }) end
	lead.runId = nil
	EndRun()
end

-- A raider asks for the run (joined late or reloaded): send it to them.
local function OnRunRequest(_, sender)
	if not (SLC:IsPlayerLead() and LC:IsLead()) then return end
	if not (lead.runId and LC.session and LC.session.adapter == SLC and not LC.session.ended) then
		Send("run_state", {}, sender)
		return
	end
	local payload = { runId = lead.runId, timer = state.duration, items = {} }
	for i, entry in ipairs(lead.items) do
		payload.items[i] = ItemPayload(entry)
	end
	Send("run_start", payload, sender)
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local handlers = {
	hello = function(args, sender)
		if type(args.v) == "string" then LC:RecordVersion("slc", sender, args.v) end
	end,
	version = function(args, sender)
		if type(args.v) == "string" then LC:RecordVersion("slc", sender, args.v) end
	end,
	hello_digest = function(args, sender)
		if sender ~= state.leader or type(args.e) ~= "table" then return end
		for _, entry in ipairs(args.e) do
			local name = type(entry) == "table" and type(entry.v) == "string" and LC:NameFromGUID(entry.g)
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
		if SLC:IsPlayerLead() and LC:IsLead() then BroadcastCouncil(sender) end
	end,
	handling = function(args, sender)
		if IsLead(sender) then state.handling = args.on == true and args.funnel == true end
	end,
	handling_request = function(_, sender)
		if SLC:IsPlayerLead() and LC:IsLead() then SendHandling(sender) end
	end,
	run_start = OnRunStart,
	run_request = OnRunRequest,
	items_add = OnItemsAdd,
	run_end = function(_, sender)
		if IsLead(sender) then EndRun() end
	end,
	run_state = function(args, sender)
		if IsLead(sender) and type(args.x) == "string" and args.x == state.runId then EndRun() end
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
		local c = IsLead(sender) and SessionItem(args.s) and type(args.c) == "string" and LC:Candidate(args.s, args.c)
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
		local c = IsLead(sender) and SessionItem(args.s) and type(args.c) == "string" and LC:Candidate(args.s, args.c)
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
		local c = IsLead(sender) and SessionItem(args.s) and type(args.c) == "string" and LC:Candidate(args.s, args.c)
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
			if type(inner) == "table" and (inner.c == "response" or inner.c == "note" or inner.c == "vote") then Dispatch(inner.c, inner.a, sender) end
		end
		return
	end
	-- A message for another run than the one we follow is stale.
	if RUN_SCOPED[command] and args.i ~= nil and state.runId ~= nil and args.i ~= state.runId then return end
	local handler = handlers[command]
	if not handler then return end
	VT:DebugPrint("lootCouncil", ("SLC recv %s from %s"):format(command, tostring(sender)))
	local ok, err = pcall(handler, args, sender)
	if not ok then LC:Print(("error handling SimpleLootCouncil '%s': %s"):format(command, tostring(err))) end
end

local partial = {} -- [sender .. id] = { pieces = {}, got = n, total = n, at = time }
local PREFIX_SET = { SLCc = true, SLCb = true, SLCp = true }

local function OnAddonMessage(prefix, body, _, sender)
	if not PREFIX_SET[prefix] or not Active() or issecretvalue(body) or issecretvalue(sender) then return end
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
	if not (LC:DB().autoGroupLoot and state.handling) or SLC:IsPlayerLead() or not SLC:Lead() then return end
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
	if SLC:IsPlayerLead() and not wasLead and LC:IsLead() then
		C_Timer.After(2, function()
			if not (SLC:IsPlayerLead() and LC:IsLead()) then return end
			LC:Print("You lead the loot council for this group (SimpleLootCouncil protocol). Items you loot go to the window's Lead tab.")
			BroadcastCouncil()
			SendHandling()
			Send("version_request", {})
		end)
	elseif SLC:IsPlayerLead() and LC:IsLead() then
		SLC:OnLeadSettingsChanged()
	end
end

-- Our own /roll after a roll request: report it (roll_own).
local ROLL_PATTERN = _G.RANDOM_ROLL_RESULT
	and ("^" .. _G.RANDOM_ROLL_RESULT:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$")

local function OnSystemMessage(msg)
	local pending = state.pendingRoll
	if not (pending and ROLL_PATTERN) or issecretvalue(msg) then return end
	if GetTime() > pending.expires then
		state.pendingRoll = nil
		return
	end
	local who, roll, low, high = msg:match(ROLL_PATTERN)
	if not (who and LC:NormalizeName(who) == Me() and tonumber(low) == 1 and tonumber(high) == 100) then return end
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
	for _, event in ipairs({ "CHAT_MSG_ADDON", "GROUP_ROSTER_UPDATE", "PARTY_LEADER_CHANGED", "PLAYER_ENTERING_WORLD", "START_LOOT_ROLL", "CHAT_MSG_SYSTEM" }) do
		events:RegisterEvent(event)
	end
end

function SLC:Update() UpdateLeader() end

LC:RegisterAdapter(SLC)
