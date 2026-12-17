local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.detachedDebuffs = {
	enable = false,
	anchorPoint = "TOPLEFT", -- which corner/edge of the debuffs frame is pinned to the mover
	durationFontSize = 0, -- 0 = use ElvUI's global cooldown text size
	horizontalSpacing = 0, -- 0 = use ElvUI's own Spacing setting
	verticalSpacing = 0, -- 0 = use ElvUI's own Spacing setting
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local anchorFrame
local detachApplied = false -- recursion guard for SetPoint hook

local function GetDB() return E.db.ValuTools and E.db.ValuTools.detachedDebuffs end

local function GetPlayerDebuffs()
	local player = _G["ElvUF_Player"]
	return player and player.Debuffs
end

----------------------------------------------------------------
-- Detach / reattach
----------------------------------------------------------------
local function ApplyDetach()
	if detachApplied then return end
	local db = GetDB()
	if not db or not db.enable then return end

	local debuffs = GetPlayerDebuffs()
	if not debuffs or not anchorFrame then return end

	detachApplied = true
	local pt = db.anchorPoint or "TOPLEFT"
	debuffs:ClearAllPoints()
	debuffs:SetPoint(pt, anchorFrame, pt)
	detachApplied = false
end

local function RestoreAttach()
	local player = _G["ElvUF_Player"]
	if player and UF.Configure_Auras then UF:Configure_Auras(player, "Debuffs") end
end

-- Debounced version for option sliders. AceConfig's range widget with a fine
-- step (0.1 over a 0-20 range = up to 200 steps) can call set() many times per
-- second while the user is actively dragging - each call was triggering a full
-- Configure_Auras rebuild synchronously. Likely root cause of a session-transient
-- bug where nameplate debuffs stopped rendering entirely after dragging these
-- sliders (fixed by /reload, consistent with the forbidden-object taint already
-- confirmed elsewhere in this module - Blizzard's DisableUntrustedLayoutScripts-
-- Template protection appears to react to rapid addon-side interference broadly,
-- not just on the specific container being rebuilt). Collapse a burst of rapid
-- calls into a single rebuild fired 0.3s after the LAST call (not the first) -
-- reset the timer on every call so it only actually runs once dragging stops,
-- instead of once per tick or once per fixed window.
local restoreAttachTimer
local function RestoreAttachDebounced()
	if restoreAttachTimer then restoreAttachTimer:Cancel() end
	restoreAttachTimer = C_Timer.NewTimer(0.3, function()
		restoreAttachTimer = nil
		RestoreAttach()
	end)
end

local function HookDebuffs()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or debuffs._vtHooked then return end

	hooksecurefunc(debuffs, "SetPoint", function()
		local db = GetDB()
		if not detachApplied and db and db.enable then C_Timer.After(0, ApplyDetach) end
	end)

	debuffs._vtHooked = true
end

local function SyncAnchorSize()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or not anchorFrame then return end

	-- The Retail AuraContainer's GetSize() can return secret numbers (its dimensions
	-- depend on secret aura state in some execution contexts) - never compare directly.
	local w, h = debuffs:GetSize()
	if w and h and not issecretvalue(w) and not issecretvalue(h) and w > 0 and h > 0 then anchorFrame:SetSize(w, h) end
end

----------------------------------------------------------------
-- Duration font override
----------------------------------------------------------------
-- Blizzard's own AuraButton widget re-applies its own font to this FontString every
-- time the duration text refreshes (i.e. every tick while a debuff is counting down),
-- which stomps a one-time SetFont from us moments after it lands - the size visibly
-- "doesn't stick". Hook SetFont on the text itself so any future call (from Blizzard,
-- from us, from anywhere) re-snaps to our chosen size. Guarded by size == fontSize so
-- our own corrective call doesn't recurse into the hook.
local hookedTimeTexts = setmetatable({}, { __mode = "k" })

local function InstallDurationFontHook(text)
	if not text or not text.SetFont or hookedTimeTexts[text] then return end
	-- CONFIRMED in-game: this FontString (part of Blizzard's secure
	-- CustomAuraContainerTemplate) can be a FORBIDDEN object, not just carry secret
	-- VALUES - a stricter protection where even a read-only method call throws
	-- ("Attempt to access forbidden object from code tainted by an AddOn"). Never
	-- touch it - not even to install the hook - without checking IsForbidden() first.
	if text.IsForbidden and text:IsForbidden() then return end
	hookedTimeTexts[text] = true

	pcall(hooksecurefunc, text, "SetFont", function(self, font, size, flags)
		if self.IsForbidden and self:IsForbidden() then return end
		local db = GetDB()
		local fontSize = db and db.durationFontSize
		if not fontSize or fontSize == 0 or not font or size == fontSize then return end
		self:SetFont(font, fontSize, flags)
	end)
end

local function OverrideDurationFont(button)
	-- The BUTTON itself (not just its child textFrame.time FontString, the only
	-- forbidden-object case previously seen here) can become a forbidden object too
	-- - confirmed in-game via /vtdebuffs throwing "Attempt to access forbidden
	-- object" on button:IsShown()/button.texture:GetTexture(), tainted by this
	-- addon. Guard the button before touching anything on it, not just its text.
	if button and button.IsForbidden and button:IsForbidden() then return end
	-- ElvUI 16: the countdown is the Cooldown widget's own text (E:RegisterCooldown ->
	-- E:CooldownText styles cooldown.Text via FontTemplate). textFrame.time is still
	-- created but never filled, so resizing it changed nothing.
	local cooldown = button and button.cooldown
	if not cooldown or (cooldown.IsForbidden and cooldown:IsForbidden()) then return end
	local text = cooldown.Text
	if not text and cooldown.GetRegions then
		local okR, region = pcall(cooldown.GetRegions, cooldown)
		if okR then text = region end
	end
	if not text or not text.GetFont then return end
	if text.IsForbidden and text:IsForbidden() then return end

	InstallDurationFontHook(text)

	local db = GetDB()
	local fontSize = db and db.durationFontSize
	if not fontSize or fontSize == 0 then return end

	local data = E.texts and E.texts[text]
	if data and text.FontTemplate then
		text:FontTemplate(data.fontName, fontSize, data.fontStyle)
		return
	end
	local ok, font, _, flags = pcall(text.GetFont, text)
	if ok and font then text:SetFont(font, fontSize, flags) end
end

-- ElvUI 16 styles the countdown in E:CooldownText -> text:FontTemplate(db.font,
-- db.fontSize, ...), re-run from E:CooldownUpdate on every RegisterCooldown call and on
-- any Cooldown Text option change. Post-hooking it and re-applying through FontTemplate
-- (which also records our size in E.texts, so E:UpdateFontTemplates keeps it) makes
-- ElvUI's own pass end on our size instead of racing it.
local cooldownTextHooked = false
local lastFontErr = 0

local function HookCooldownText()
	if cooldownTextHooked or type(E.CooldownText) ~= "function" then return end
	cooldownTextHooked = true
	hooksecurefunc(E, "CooldownText", function(_, cooldown, secondary)
		if secondary ~= false or not cooldown then return end
		local ok, err = pcall(function()
			local db = GetDB()
			if not db or not db.enable or not db.durationFontSize or db.durationFontSize == 0 then return end
			if cooldown.IsForbidden and cooldown:IsForbidden() then return end
			local button = cooldown:GetParent()
			local debuffs = GetPlayerDebuffs()
			if not button or not debuffs or not debuffs.buttons or not debuffs.buttons[button] then return end
			OverrideDurationFont(button)
		end)
		if not ok and GetTime() - lastFontErr > 10 then
			lastFontErr = GetTime()
			E:Print("|cffff0000VT DetachedDebuffs (duration font):|r " .. tostring(err))
		end
	end)
end

local function ApplyDurationFontToAll()
	local debuffs = GetPlayerDebuffs()
	if not debuffs or not debuffs.buttons then return end

	for button in next, debuffs.buttons do
		OverrideDurationFont(button)
	end
end

-- E:Auras_UpdateButton is the shared per-button update function for every Retail
-- AuraContainer (unit frames, nameplates, top auras) - filter on container identity
-- so we only ever touch the detached player Debuffs container. Hooked once on the
-- shared engine function rather than per-frame, since the container instance can be
-- rebuilt (e.g. on profile change) while E persists for the addon's lifetime.
--
-- PERF (2026-09-10): this used to be TWO separate hooksecurefunc registrations
-- (this one, plus HookClickThrough's own below) on the exact same function -
-- E:Auras_UpdateButton fires for every aura icon on every unit frame,
-- nameplate, and top-aura container in the whole UI, so during a busy pull
-- that's hundreds of calls/sec each redundantly re-doing its own `container ~=
-- GetPlayerDebuffs()` check and function-call overhead. Merged into ONE
-- hooksecurefunc that does the container check once, then runs both pieces of
-- logic - each still in its own pcall so a throw in one can't skip the other,
-- matching the original two-independent-hooks isolation exactly.
local auraUpdateHooked = false

-- pcall-wraps each piece of its body: this function runs inside Blizzard's own
-- update cycle (Configure_Auras -> Auras_UpdateButtons), and an uncaught error
-- here doesn't just fail quietly - it was confirmed in-game to poison the REST
-- of that update cycle with ElvUI_ValuTools taint, breaking unrelated Blizzard
-- code (Blizzard_MawBuffs, ObjectiveTracker) later in the same tick.
local function HookAurasUpdateButton()
	if auraUpdateHooked then return end
	auraUpdateHooked = true

	hooksecurefunc(E, "Auras_UpdateButton", function(_, container, button)
		if container ~= GetPlayerDebuffs() then return end

		local ok, err = pcall(function()
			local db = GetDB()
			if db and db.enable then OverrideDurationFont(button) end
		end)
		if not ok then VT:DebugPrint("detachedDebuffs", "|cffff0000VT DetachedDebuffs (duration font):|r " .. tostring(err)) end

		local ok2, err2 = pcall(function()
			if not button or not button.SetMouseMotionEnabled then return end
			if button.IsForbidden and button:IsForbidden() then return end

			local settings = E.db.unitframe and E.db.unitframe.units and E.db.unitframe.units.player
			local clickThrough = settings and settings.debuffs and settings.debuffs.clickThrough
			button:SetMouseMotionEnabled(not clickThrough)
		end)
		if not ok2 then VT:DebugPrint("detachedDebuffs", "|cffff0000VT DetachedDebuffs (click-through):|r " .. tostring(err2)) end
	end)
end

----------------------------------------------------------------
-- Icon spacing (horizontal/vertical). ElvUI's Retail AuraContainer takes THREE
-- independent spacing axes (elementSpacing = within a row, lineSpacing = between
-- rows, groupSpacing = between aura GROUPS - see ElvUI's Containers.lua
-- E:Auras_GetSpacing / E:Auras_UpdateLayout), but ElvUI's own options UI only
-- ever feeds it ONE combined value: UnitFrames > Player > Debuffs > Spacing sets
-- auras.spacing (Elements/Auras.lua Configure_Auras), and elementSpacing/
-- lineSpacing/groupSpacing all fall back to that single number when unset. Since
-- the 12.1 AuraContainer rewrite, that single value can look visibly uneven
-- between axes. Set our own values directly on the container object - the SAME
-- mechanism ElvUI's own Configure_Auras uses to feed it settings.spacing - to
-- override independently. 0 in our own UI means "defer to ElvUI's Spacing
-- setting", which must map to Lua nil, not literal 0: ElvUI's fallback is
-- `container.elementSpacing or container.spacing`, and 0 is truthy in Lua, so a
-- literal 0 here would zero out spacing instead of falling through.
--
-- groupSpacing is easy to miss: UF:GroupFilters (Elements/Auras.lua) splits a
-- single Debuffs container into MULTIPLE internal aura groups whenever any
-- priority filter is enabled under Unitframes > Player > Debuffs > Filters
-- (Dispellable, Important, Big Defensive, Crowd Control, etc. each get their own
-- group.KEY entry) - e.g. one group for dispellable debuffs, another for the
-- rest. The boundary between two groups uses groupSpacing, not elementSpacing.
-- Confirmed as the cause of a reported "first gap is bigger than the rest, and
-- inconsistently so" bug: leaving groupSpacing unset meant that ONE boundary
-- silently fell back to ElvUI's own combined spacing while every other gap used
-- our override, and WHICH icon the boundary landed after shifted depending on how
-- many debuffs were currently in the priority group - explaining why it wasn't a
-- fixed, always-reproducible offset.
--
-- UNRESOLVED: setting groupSpacing to match elementSpacing did NOT fully fix it
-- (user-confirmed the gap is still inconsistent even with element=group=4.4).
-- container:AddAuraGroup / :SetAuraGroupLayout are opaque Blizzard-native widget
-- methods with no further Lua source to inspect, and per-button geometry
-- (GetLeft/GetTop) is ALSO secret on this container (confirmed via /vtdebuffs -
-- "0 with plain geometry"), so the exact native behavior can't be read or measured
-- directly. Current hypothesis being tested: groupSpacing may be ADDITIVE on top
-- of elementSpacing at a group boundary rather than a replacement for it, meaning
-- element=group=4.4 could yield an 8.8px boundary gap instead of 4.4px. Trying
-- groupSpacing=0 (pure elementSpacing at the boundary, no extra add-on) instead of
-- matching elementSpacing. NOT yet confirmed - revert this comment once verified
-- either way.
----------------------------------------------------------------
local function ApplyIconSpacing()
	local debuffs = GetPlayerDebuffs()
	if not debuffs then return end
	local db = GetDB()
	local h = db and db.horizontalSpacing
	local v = db and db.verticalSpacing
	debuffs.elementSpacing = (h and h > 0) and h or nil
	debuffs.lineSpacing = (v and v > 0) and v or nil
	debuffs.groupSpacing = (h and h > 0) and 0 or nil
end

-- Click-through note (ElvUI's own regression: UF:Configure_Auras only maps
-- settings.clickThrough -> auras.noMouse on the non-Retail branch; the Retail
-- AuraContainer branch never sets it, so ElvUI's "Click Through" toggle under
-- Unitframes > Player > Debuffs silently does nothing on Retail). Enforced as
-- part of the merged HookAurasUpdateButton() above (see its own PERF comment
-- for why this was folded in rather than kept as its own hooksecurefunc).

----------------------------------------------------------------
-- Update (called on PLAYER_ENTERING_WORLD and option changes)
----------------------------------------------------------------
local function Update()
	if not anchorFrame then return end

	-- HookClickThrough/ApplyIconSpacing were briefly gated behind db.enable
	-- (2026-08-15) to isolate this module as a suspect in a taint cascade. That
	-- cascade was root-caused to an unrelated, pre-existing bug in
	-- CooldownManagerCenter's External Defensives Update hook (see that module's
	-- CLAUDE.md section) - this module was never the cause, so both run
	-- unconditionally again, matching their original intent (independent of
	-- whether debuffs are actually detached).
	HookAurasUpdateButton()
	HookCooldownText()
	-- Just sets container.elementSpacing/lineSpacing/groupSpacing - by itself this does
	-- NOT reach the native AuraContainer widget. ElvUI only pushes these fields to it
	-- via container:SetAuraGroupLayout()/AddAuraGroup(), called from E:Auras_SetContainer,
	-- itself only reached through UF:Configure_Auras - i.e. a REAL rebuild is required
	-- for a spacing change to actually render, not just setting the field.
	--
	-- An earlier version called RestoreAttach() (a synchronous, immediate
	-- Configure_Auras) unconditionally right after this, on that same theory - that
	-- broke debuff visibility entirely (confirmed by user report) and was reverted
	-- without full root-cause, rather than guess again.
	--
	-- Investigated further (2026-08-24) after a user report of a real, non-preview
	-- row-gap collapsing to zero on wrapped debuffs, via a dedicated debugger-agent
	-- pass cross-referencing ElvUI's own source: a rebuild IS genuinely required for
	-- these fields to reach the render - EllesmereUI's EUI_UnitFrames_AuraContainers.lua
	-- and ElvUI's own Top Auras feature (Auras.lua's header.lineSpacing) both push
	-- lineSpacing through this exact SetAuraGroupLayout/AddAuraGroup path successfully
	-- for real (non-preview) rendering, so the native widget does honor it once actually
	-- pushed - the reported symptom is consistent with stale layout data never getting
	-- rebuilt, not the widget ignoring the field. NOT YET independently live-confirmed
	-- that adding the rebuild here specifically fixes it - that still needs an in-game
	-- check (does the row gap render correctly from a cold login/reload now, without
	-- needing to manually nudge the Vertical Spacing slider first).
	--
	-- Retrying the rebuild here using the DEBOUNCED path instead of the synchronous one
	-- that broke things before - the sliders' own set handlers already use
	-- RestoreAttachDebounced() safely, so reusing it (rather than a raw RestoreAttach())
	-- is the one meaningful difference from the failed earlier attempt, and the most
	-- likely reason it should behave differently this time. If debuff visibility breaks
	-- again after this change, revert this one line (RestoreAttachDebounced() below)
	-- rather than re-guessing further - that would mean even the debounced path isn't
	-- safe at this call site and the real fix needs a different trigger point.
	ApplyIconSpacing()

	local db = GetDB()
	if db and db.enable then
		HookDebuffs()
		-- HookAurasUpdateButton() already called unconditionally above (was
		-- HookClickThrough() before the PERF merge) - the font-override half of
		-- that merged hook still internally gates on db.enable itself, so
		-- calling it again here would be a no-op guarded by auraUpdateHooked.
		SyncAnchorSize()
		ApplyDetach()
		ApplyDurationFontToAll()
		RestoreAttachDebounced()
		anchorFrame:Show()
	else
		anchorFrame:Hide()
		RestoreAttach()
	end
end

----------------------------------------------------------------
-- Register with ValuTools
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "detachedDebuffs",
	debugLabel = "Detached Debuffs",
	init = function()
		anchorFrame = CreateFrame("Frame", "ElvUI_VT_DetachedDebuffsAnchor", E.UIParent)
		anchorFrame:SetSize(200, 36)
		anchorFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, -200)

		E:CreateMover(anchorFrame, "VTDetachedDebuffsMover", "ValuTools: Detached Debuffs", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
	end,

	update = Update,

	options = function(args)
		args.detachedDebuffs = {
			order = 130,
			type = "group",
			name = VT:TabIcon("Player Debuffs", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Poison.tga"),
			args = {
				header = {
					order = 0,
					type = "header",
					name = "Detached Player Debuffs",
				},
				desc = {
					order = 1,
					type = "description",
					name = "Detach the player frame debuffs so you can position them anywhere with /moveui.\n"
						.. "All debuff filtering is still handled by ElvUI's player frame aura settings.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Detach from Frame",
					desc = "Detach debuffs from the player unit frame so you can reposition them independently.",
					get = function() return E.db.ValuTools.detachedDebuffs.enable end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.enable = v
						Update()
					end,
				},
				anchorPoint = {
					order = 3,
					type = "select",
					name = "Anchor Point",
					desc = "Which point of the debuff block is pinned to the mover frame.\n"
						.. "Match this to your ElvUI growth direction: TOPLEFT for right-then-down, "
						.. "BOTTOMLEFT for right-then-up. CENTER/TOP/LEFT etc. enable natural centering.",
					values = {
						TOPLEFT = "Top Left",
						TOP = "Top",
						TOPRIGHT = "Top Right",
						LEFT = "Left",
						CENTER = "Center",
						RIGHT = "Right",
						BOTTOMLEFT = "Bottom Left",
						BOTTOM = "Bottom",
						BOTTOMRIGHT = "Bottom Right",
					},
					disabled = function() return not E.db.ValuTools.detachedDebuffs.enable end,
					get = function() return E.db.ValuTools.detachedDebuffs.anchorPoint or "TOPLEFT" end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.anchorPoint = v
						Update()
					end,
				},
				durationFontSize = {
					order = 4,
					type = "range",
					name = "Duration Text Size",
					desc = "Override the cooldown/duration text size on detached debuffs only. Set to 0 to use ElvUI's default.",
					min = 0,
					max = 32,
					step = 0.1,
					disabled = function() return not E.db.ValuTools.detachedDebuffs.enable end,
					get = function() return E.db.ValuTools.detachedDebuffs.durationFontSize end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.durationFontSize = v
						ApplyDurationFontToAll()
						if v == 0 and E.CooldownSettings then E:CooldownSettings("unitframe") end
					end,
				},
				spacingHeader = { order = 9, type = "header", name = "Icon Spacing" },
				spacingDesc = {
					order = 9.5,
					type = "description",
					name = "ElvUI's own Spacing setting (Unitframes > Player > Debuffs) feeds a single "
						.. "combined value to both axes, which can look visibly uneven between rows and "
						.. "columns. Override each axis independently here. Set to 0 to defer to ElvUI's "
						.. "own Spacing setting for that axis.\n",
				},
				horizontalSpacing = {
					order = 10,
					type = "range",
					name = "Horizontal Spacing",
					desc = "Gap between icons within the same row. Set to 0 to use ElvUI's own Spacing setting.",
					min = 0,
					max = 20,
					step = 0.1,
					get = function() return E.db.ValuTools.detachedDebuffs.horizontalSpacing end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.horizontalSpacing = v
						ApplyIconSpacing()
						RestoreAttachDebounced()
					end,
				},
				verticalSpacing = {
					order = 11,
					type = "range",
					name = "Vertical Spacing",
					desc = "Gap between icon rows. Set to 0 to use ElvUI's own Spacing setting.",
					min = 0,
					max = 20,
					step = 0.1,
					get = function() return E.db.ValuTools.detachedDebuffs.verticalSpacing end,
					set = function(_, v)
						E.db.ValuTools.detachedDebuffs.verticalSpacing = v
						ApplyIconSpacing()
						RestoreAttachDebounced()
					end,
				},
			},
		}
	end,
})
