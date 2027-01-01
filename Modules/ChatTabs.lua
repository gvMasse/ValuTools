local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local CH = E:GetModule("Chat")
local S = E:GetModule("Skins")

-- A backdrop behind each chat tab, in a row that goes from one edge of the chat to the other. The
-- game already scrolls the extra tabs and lists them under a button, but sizes them for another
-- width than ElvUI leaves. We size and place everything again after it, never its dock data.

P.ValuTools.chatTabs = { enable = false }

local LIST_ICON = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\TabList.tga"
local BOX_TOP = 2 -- tab top to box top, which centers ElvUI's text in the box
local VOICE_GAP = 2
local LIST_MARGIN, LIST_ICON_ROOM = 8, 20 -- from the left of a list row to its text, without and with an icon
local ROW_HEIGHT, LIST_WIDTH, ICON_SIZE = 22, 24, 14
-- The game's own sizes: a scrolled tab, and a tab's sides around its text.
local MIN_TAB, MAX_TAB, TEXT_SIDES = 60, 90, 20

local boxes = {} -- [tab or list button] = our backdrop
local applied, queued = false, false
-- The scrolled tabs: room they were sized for, distance from one to the next, how many show at once.
local laidOutRoom, pitch, fitting = 0, MAX_TAB, 1

local function IsEnabled() return E.private.chat.enable and E.db.ValuTools.chatTabs.enable end

-- Neighbors share one border line, so each box starts a line inside the one before it.
local function Gap() return -E:Scale(1) end

local function GetTab(chat) return _G[chat:GetName() .. "Tab"] end

---------------------------------------------------------------------------
-- Backdrops
---------------------------------------------------------------------------
-- ElvUI fades a tab by hiding its text, so the box follows the text.
local function ShowBox(owner)
	local box = boxes[owner]
	if box then box:SetShown(applied and (not owner.Text or owner.Text:IsShown())) end
end

local function UpdateBox(owner)
	local box = boxes[owner]
	if not box then
		box = CreateFrame("Frame", nil, owner)
		box:SetTemplate("Transparent")
		box:SetPoint("TOPLEFT", 0, -BOX_TOP)
		box:SetPoint("BOTTOMRIGHT")
		boxes[owner] = box
	end
	box:SetFrameLevel(math.max(owner:GetFrameLevel() - 1, 0))
	ShowBox(owner)
end

local function UpdateBoxes(dock)
	for _, name in ipairs(_G.CHAT_FRAMES) do
		local chat = _G[name]
		if chat then UpdateBox(GetTab(chat)) end
	end
	UpdateBox(dock.overflowButton)
end

---------------------------------------------------------------------------
-- The button that lists every tab
---------------------------------------------------------------------------
local function SetButtonArt(button, texture, rotation)
	button:SetNormalTexture(texture)
	button:SetPushedTexture(texture)
	button:SetHighlightTexture(texture)
	button:GetNormalTexture():SetRotation(rotation)
	button:GetPushedTexture():SetRotation(rotation)
	button:GetHighlightTexture():SetRotation(rotation)
end

local function PlaceIcon(texture, button)
	texture:ClearAllPoints()
	texture:SetPoint("CENTER", button, 0, -BOX_TOP / 2)
	texture:SetSize(ICON_SIZE, ICON_SIZE)
end

local function StyleListButton(dock, voiceRoom)
	local button = dock.overflowButton
	SetButtonArt(button, LIST_ICON, 0)
	PlaceIcon(button:GetNormalTexture(), button)
	PlaceIcon(button:GetPushedTexture(), button)
	PlaceIcon(button:GetHighlightTexture(), button)
	button:SetSize(LIST_WIDTH, ROW_HEIGHT)
	button:ClearAllPoints()
	button:SetPoint("BOTTOMRIGHT", dock, "BOTTOMRIGHT", -voiceRoom, 0)
	button.list:ClearAllPoints()
	button.list:SetPoint("BOTTOMRIGHT", button, "TOPRIGHT", 0, Gap() - BOX_TOP)
end

local function RestoreListButton(dock)
	local button = dock.overflowButton
	SetButtonArt(button, E.Media.Textures.ArrowUp, S.ArrowRotation.down)
	button:SetHighlightTexture(E.Media.Textures.ArrowUpGlow)
	button:GetNormalTexture():SetInside()
	button:GetPushedTexture():SetInside()
	button:GetHighlightTexture():ClearAllPoints()
	button:GetHighlightTexture():SetAllPoints()
	button:SetSize(20, 20)
	button.list:ClearAllPoints()
	button.list:SetPoint("LEFT", button, "RIGHT")
	CH:RepositionOverflowButton()
end

-- A chat type (whispers) keeps its color; the others get the tabs' own, the selected one in white.
local function ColorListRow(button, text)
	local chat = button.chatFrame
	if GetTab(chat).selectedColorTable then return end
	if chat == _G.GeneralDockManager.selected then
		text:SetTextColor(1, 1, 1)
	else
		text:SetTextColor(unpack(E.media.rgbvaluecolor))
	end
end

local function StyleListRow(button)
	local db = CH.db
	local text = button:GetFontString()
	local margin = button.conversationIcon:IsShown() and LIST_ICON_ROOM or LIST_MARGIN
	text:FontTemplate(db.tabFont, db.tabFontSize, db.tabFontOutline)
	text:ClearAllPoints()
	text:SetPoint("LEFT", margin, 0)
	text:SetPoint("RIGHT", -LIST_MARGIN, 0)
	ColorListRow(button, text)
	local r, g, b = unpack(E.media.rgbvaluecolor)
	button.highlight:SetTexture(E.media.blankTex)
	button.highlight:SetVertexColor(r, g, b, 0.25)
end

-- ElvUI gives the list its template but leaves the game's tooltip border on top of it.
local function StyleList(list)
	if not applied or list ~= _G.GeneralDockManager.overflowButton.list then return end
	local db = CH.db
	if list.NineSlice then list.NineSlice:SetAlpha(0) end
	list:SetTemplate("Transparent")
	list.numTabs:FontTemplate(db.tabFont, db.tabFontSize, db.tabFontOutline)
	list.numTabs:ClearAllPoints()
	list.numTabs:SetPoint("TOPLEFT", 5 + LIST_MARGIN, -5) -- the rows start 5 in
	for _, button in ipairs(list.buttons) do
		if button:IsShown() then StyleListRow(button) end
	end
end

---------------------------------------------------------------------------
-- The row
---------------------------------------------------------------------------
-- What the eye sees as the chat's edges: our chat background, ElvUI's panel, or the chat itself.
local function EdgeFrame(chat)
	local background = _G.VT_ChatBodyBG
	if background and background:IsShown() then return background end
	if chat == CH.LeftChatWindow then return _G.LeftChatPanel end
	if chat == CH.RightChatWindow then return _G.RightChatPanel end
	return chat.Background or chat
end

local function PlaceDock(dock, left, right)
	dock:ClearAllPoints()
	dock:SetPoint("BOTTOMLEFT", dock.primary, "TOPLEFT", left, 3)
	dock:SetPoint("BOTTOMRIGHT", dock.primary, "TOPRIGHT", right, 3)
end

local function StretchDock(dock)
	local chat = dock.primary
	local edge = EdgeFrame(chat)
	local left, edgeLeft = chat:GetLeft(), edge:GetLeft()
	local right, edgeRight = chat:GetRight(), edge:GetRight()
	if left and edgeLeft and right and edgeRight then
		PlaceDock(dock, edgeLeft - left, edgeRight - right)
	end
end

-- ElvUI can pin the voice buttons at the end of the row. This is the one furthest left.
local function FirstVoiceButton()
	if CH.db.hideVoiceButtons or not CH.db.pinVoiceButtons then return nil end
	local mute = _G.ChatFrameToggleVoiceMuteButton
	return mute and mute:IsShown() and mute or _G.ChatFrameChannelButton
end

local function VoiceRoom(dock)
	local button = FirstVoiceButton()
	local left, right = button and button:GetLeft(), dock:GetRight()
	if not (left and right) then return 0 end
	return math.max(0, right - left + VOICE_GAP)
end

-- General and Combat Log never scroll. Returns the last one and the width they take.
local function PlaceFixedTabs(dock, gap)
	local previous
	local width = 0
	for _, chat in ipairs(dock.DOCKED_CHAT_FRAMES) do
		if chat.isStaticDocked then
			local tab = GetTab(chat)
			if previous then tab:SetPoint("LEFT", previous, "RIGHT", gap, 0) end
			width = width + tab:GetWidth() + gap
			previous = tab
		end
	end
	return previous, width
end

-- The game sets the scrolled tabs one lower than the fixed ones (`y`).
local function PlaceScrolledTabs(dock, size, gap, y)
	local previous
	for _, chat in ipairs(dock.DOCKED_CHAT_FRAMES) do
		if not chat.isStaticDocked then
			local tab = GetTab(chat)
			if previous then
				tab:SetPoint("LEFT", previous, "RIGHT", gap, 0)
			else
				tab:SetPoint("LEFT", dock.scrollFrame:GetScrollChild(), "LEFT", 0, y)
			end
			tab:SetWidth(size)
			tab.Text:SetWidth(math.max(1, size - TEXT_SIDES - (tab.sizePadding or 0)))
			previous = tab
		end
	end
end

local function WholeTabs(room) return math.max(1, math.floor((room + Gap()) / (MIN_TAB + Gap()))) end

-- Full-size tabs if they all fit, else as many as possible filling the room, with the list button
-- once some are out of sight. Returns the width of a tab and how many show.
local function SizeTabs(count, room)
	local gap = Gap()
	if count * (MAX_TAB + gap) - gap <= room then return MAX_TAB, count end
	local fit = WholeTabs(room)
	if fit < count then
		room = room - LIST_WIDTH - gap
		fit = WholeTabs(room)
	end
	fit = math.min(fit, count)
	return math.max(1, (room + gap) / fit - gap), fit
end

local function FirstTab(scroll) return math.floor(scroll:GetHorizontalScroll() / pitch + 0.5) end

local function ScrollTo(scroll, first)
	local last = math.max(0, scroll.numDynFrames - fitting)
	scroll:SetHorizontalScroll(math.min(math.max(first, 0), last) * pitch)
end

local function PlaceScroll(dock, lastFixed, width)
	local scroll = dock.scrollFrame
	scroll:ClearAllPoints()
	if lastFixed then
		scroll:SetPoint("TOPLEFT", lastFixed, "TOPRIGHT", Gap(), 0)
	else
		scroll:SetPoint("BOTTOMLEFT", dock)
	end
	scroll:SetSize(width, ROW_HEIGHT)
end

local function Room(dock, fixedWidth, voiceRoom)
	local width = dock:GetWidth()
	if issecretvalue(width) or issecretvalue(fixedWidth) then return 0 end
	return width - fixedWidth - voiceRoom
end

local function LayOutRow(dock)
	StretchDock(dock)
	local gap, voiceRoom = Gap(), VoiceRoom(dock)
	StyleListButton(dock, voiceRoom)
	local lastFixed, fixedWidth = PlaceFixedTabs(dock, gap)
	local room = Room(dock, fixedWidth, voiceRoom)
	laidOutRoom = room

	local scroll = dock.scrollFrame
	local count = scroll.numDynFrames or 0
	if count == 0 or room <= 0 then return end
	local first = FirstTab(scroll)
	local size
	size, fitting = SizeTabs(count, room)
	pitch = size + gap
	PlaceScrolledTabs(dock, size, gap, 0)
	PlaceScroll(dock, lastFixed, fitting * pitch - gap)
	dock.overflowButton:SetShown(fitting < count)

	local selected = scroll.selectedDynIndex
	if selected then first = math.min(math.max(first, selected - fitting), selected - 1) end
	scroll:SetScript("OnUpdate", nil) -- the game's slide to the selected tab, made for its own sizes
	ScrollTo(scroll, first)
end

local function OnMouseWheel(dock, delta)
	local scroll = dock.scrollFrame
	if applied and scroll.numDynFrames then ScrollTo(scroll, FirstTab(scroll) - delta) end
end

---------------------------------------------------------------------------
-- On and off
---------------------------------------------------------------------------
local function Apply()
	local dock = _G.GeneralDockManager
	applied = true
	dock:EnableMouseWheel(true)
	LayOutRow(dock)
	UpdateBoxes(dock)
end

local function Restore()
	local dock = _G.GeneralDockManager
	applied = false
	dock:EnableMouseWheel(false)
	for owner in pairs(boxes) do
		ShowBox(owner)
	end
	PlaceDock(dock, 0, 0)
	PlaceFixedTabs(dock, 1)
	PlaceScrolledTabs(dock, dock.scrollFrame.dynTabSize or MAX_TAB, 1, -1)
	RestoreListButton(dock)
	CH:FCFDock_ScrollToSelectedTab(dock)
end

-- Runs inside the game's own tab updates: an error here must not stop them.
local function Try(func)
	local ok, err = pcall(func)
	if not ok then VT:DebugPrint("chatTabs", "Chat tabs: " .. tostring(err)) end
end

-- The chat can still change size after the tabs did (login, a profile change).
local function Settle()
	queued = false
	if not applied then return end
	local dock = _G.GeneralDockManager
	StretchDock(dock)
	local _, fixedWidth = PlaceFixedTabs(dock, Gap())
	if math.abs(Room(dock, fixedWidth, VoiceRoom(dock)) - laidOutRoom) > 0.5 then Apply() end
end

local function QueueSettle()
	if queued or not applied then return end
	queued = true
	C_Timer.After(0, function() Try(Settle) end)
end

local function Update()
	if not (CH.Initialized and _G.GeneralDockManager.primary) then return end
	if IsEnabled() then
		Try(Apply)
		QueueSettle()
	elseif applied then
		Try(Restore)
	end
end

local function OnFade(_, tab) ShowBox(tab) end

VT:RegisterSubModule({
	debugKey = "chatTabs",
	debugLabel = "Chat Tabs",

	init = function()
		if not E.private.chat.enable then return end
		hooksecurefunc("FCFDock_UpdateTabs", Update)
		hooksecurefunc("FCFDockOverflowList_Update", StyleList)
		-- New chat windows get ElvUI's style after they are docked.
		hooksecurefunc(CH, "SetupChat", Update)
		hooksecurefunc(CH, "RepositionOverflowButton", Update)
		hooksecurefunc(CH, "TabOnEnter", OnFade)
		hooksecurefunc(CH, "TabOnLeave", OnFade)
		_G.GeneralDockManager:HookScript("OnMouseWheel", OnMouseWheel)
		_G.GeneralDockManager:HookScript("OnSizeChanged", QueueSettle)
	end,

	update = Update,

	options = function(args)
		if not (args.appearance and args.appearance.args) then return end
		args.appearance.args.chat = {
			order = 5,
			type = "group",
			name = "Chat",
			args = {
				tabsHeader = VT:OptHeader("Chat Tabs", 1),
				tabsDesc = VT:OptDesc(
					"Puts a backdrop behind each chat tab. The tabs stay within the chat: when there are too many, "
						.. "scroll them with the mouse wheel, or click the list button at the end of the row to pick one.\n",
					2
				),
				tabsEnable = VT:OptToggle(
					"Tab Backdrops",
					"Needs ElvUI's chat.",
					3,
					function() return E.db.ValuTools.chatTabs.enable end,
					function(_, v)
						E.db.ValuTools.chatTabs.enable = v
						Update()
					end,
					{ disabled = function() return not E.private.chat.enable end }
				),
			},
		}
	end,
})
