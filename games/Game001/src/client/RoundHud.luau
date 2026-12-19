--[[
	RoundHud
	Builds and updates the Game001 HUD entirely in code. It only displays what the
	server sends: the snapshot is the single source of truth, and the client never
	assumes a request (like sitting out) worked until a snapshot says so.

	Layout (mobile first, all sizes are scale based with pixel min/max limits):
	  - Top centre stack, just below the Roblox top bar:
	      panel  (phase title + modifier tag, big m:ss countdown, "Alive: X / Y")
	      modifier card ("Next round: <name>" + description; Intermission only)
	      status pill (your status + streak)
	      personal result line ("You survived! Streak 3"; Results only)
	      message banner (snapshot.message, hidden when empty)
	    It is kept narrow and centred so it stays clear of chat/menu (top left)
	    and the player list (top right). Hidden rows take no space (UIListLayout).
	  - "Sit out next round" toggle on the right edge, above where the mobile
	    jump button sits, sized for touch.
	  - First-round tip: bottom centre, between the thumbstick and the jump button,
	    shown once per session for about 5 s.

	API:
	  local hud = RoundHud.new(playerGui, localPlayerKey, callbacks)
	    callbacks.onAfkToggleRequested(desiredAfk: boolean)  -- Main fires SetAfk
	    callbacks.onAfkPendingTimedOut()                     -- optional; Main re-requests a snapshot
	  hud:applySnapshot(snapshot)        -- snapshot already passed Protocol.isSnapshot
	  hud:showConnectionMessage(text)    -- banner text before the first snapshot
	  hud:onDestroyed(callback)          -- runs once when the HUD is destroyed
	  hud:destroy()
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared:WaitForChild("Protocol"))
local RoundStateMachine = require(Shared:WaitForChild("RoundStateMachine"))

local Theme = require(script.Parent:WaitForChild("Theme"))

local Status = Protocol.Status
local Phase = RoundStateMachine.Phase

local SCREEN_GUI_NAME = "Game001Hud"
local COUNTDOWN_INTERVAL_SECONDS = 0.1
-- If no snapshot confirms a sit-out change within this time, show the server's value again.
local AFK_PENDING_TIMEOUT_SECONDS = 3
-- Longest banner message shown; the server owns the text, this just protects the layout.
local MAX_MESSAGE_LENGTH = 140
-- Same idea for the modifier name and description.
local MAX_MODIFIER_NAME_LENGTH = 32
local MAX_MODIFIER_DESCRIPTION_LENGTH = 110
-- Countdown never shows more than 99:59, even if endsAt is far away or not finite.
local MAX_COUNTDOWN_SECONDS = 99 * 60 + 59

local FIRST_ROUND_TIP_TEXT = "Red circles show where meteors land. Keep moving!"

-- Title row widths: full width normally, or title on the left and the modifier tag on
-- the right during Round/Results. The title is right-aligned then, so the pair reads
-- as one centred group.
local TITLE_SIZE_FULL = UDim2.fromScale(1, 0.28)
local TITLE_SIZE_WITH_TAG = UDim2.fromScale(0.56, 0.28)

-- Module state lives for the whole client session (ModuleScripts run once per client),
-- so the tip stays "once per session" even if the HUD is rebuilt.
local firstRoundTipShown = false

local RoundHud = {}
RoundHud.__index = RoundHud

-- Instance helpers ----------------------------------------------------------

-- Creates an instance, sets properties, and parents it last (cheaper and avoids
-- half-built instances being visible).
local function create(className: string, properties: { [string]: any }): any
	local instance = Instance.new(className)
	local parent = nil
	for key, value in properties do
		if key == "Parent" then
			parent = value
		else
			instance[key] = value
		end
	end
	if parent ~= nil then
		instance.Parent = parent
	end
	return instance
end

local function addCorner(parent: Instance, radius: UDim)
	create("UICorner", { CornerRadius = radius, Parent = parent })
end

-- Thin border around a frame (Border mode so it outlines the box, not text).
-- Colour, transparency and thickness default to the standard panel border.
local function addBorder(parent: Instance, colour: Color3?, transparency: number?, thickness: number?)
	create("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = colour or Theme.PANEL_BORDER,
		Transparency = transparency or Theme.PANEL_BORDER_TRANSPARENCY,
		Thickness = thickness or 1.5,
		Parent = parent,
	})
end

local function addPadding(parent: Instance, horizontalScale: number, verticalScale: number)
	create("UIPadding", {
		PaddingLeft = UDim.new(horizontalScale, 0),
		PaddingRight = UDim.new(horizontalScale, 0),
		PaddingTop = UDim.new(verticalScale, 0),
		PaddingBottom = UDim.new(verticalScale, 0),
		Parent = parent,
	})
end

-- A transparent, auto-scaling text label with a size cap and a dark outline.
local function createLabel(properties: { [string]: any }, minTextSize: number, maxTextSize: number): TextLabel
	local label = create("TextLabel", {
		Name = properties.Name,
		AnchorPoint = properties.AnchorPoint or Vector2.new(0, 0),
		Position = properties.Position or UDim2.fromScale(0, 0),
		Size = properties.Size or UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = properties.Font or Theme.FONT_BOLD,
		Text = properties.Text or "",
		TextColor3 = properties.TextColor3 or Theme.TEXT,
		TextScaled = true,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = properties.Parent,
	})
	-- TextScaled alone would grow text huge on tablets/PC; this caps it (and floors it).
	create("UITextSizeConstraint", {
		MinTextSize = minTextSize,
		MaxTextSize = maxTextSize,
		Parent = label,
	})
	-- Default (Contextual) stroke mode on a TextLabel outlines the text itself.
	create("UIStroke", {
		Color = Theme.TEXT_OUTLINE,
		Transparency = Theme.TEXT_OUTLINE_TRANSPARENCY,
		Thickness = 1.5,
		Parent = label,
	})
	return label
end

-- Value helpers -------------------------------------------------------------

-- Turns a server number into a safe whole number for %d (guards NaN and infinity).
local function wholeNumber(value: any): number
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	return math.floor(math.clamp(value, 0, 1e6))
end

-- Like wholeNumber, but keeps "missing" as nil (older servers omit the newer fields).
local function optionalWholeNumber(value: any): number?
	if type(value) ~= "number" or value ~= value then
		return nil
	end
	return wholeNumber(value)
end

local function titleFor(phase: string, roundNumber: number): string
	if phase == Phase.Waiting then
		return "Waiting for players"
	elseif phase == Phase.Intermission then
		return "Next round"
	elseif phase == Phase.Round then
		return string.format("Round %d", roundNumber)
	elseif phase == Phase.Results then
		return string.format("Round %d results", roundNumber)
	end
	return tostring(phase)
end

-- Reads the local player's entry defensively: Protocol.isSnapshot does not check
-- entries, and the entry is missing for a moment right after joining.
local function readEntry(snapshot, localPlayerKey: string)
	local entry = snapshot.players[localPlayerKey]
	if type(entry) ~= "table" then
		return nil
	end
	return {
		status = if type(entry.status) == "string" then entry.status else Status.Waiting,
		afk = entry.afk == true,
		streak = wholeNumber(entry.streak),
		lastSeconds = optionalWholeNumber(entry.lastSeconds), -- nil before their first round
		bestSeconds = optionalWholeNumber(entry.bestSeconds), -- nil on servers without saved stats
	}
end

-- Returns { name, description } for the snapshot's modifier, or nil if there is none.
-- isSnapshot already checked the field types; the length caps protect the layout.
local function readModifier(snapshot)
	local modifier = snapshot.modifier
	if type(modifier) ~= "table" or type(modifier.name) ~= "string" or modifier.name == "" then
		return nil
	end
	local description = if type(modifier.description) == "string" then modifier.description else ""
	return {
		name = string.sub(modifier.name, 1, MAX_MODIFIER_NAME_LENGTH),
		description = string.sub(description, 1, MAX_MODIFIER_DESCRIPTION_LENGTH),
	}
end

-- The personal line for Results and its colour, or nil when there is nothing to say.
local function personalResultText(entry): (string?, Color3?)
	if entry.status == Status.Survived then
		return string.format("You survived! Streak %d", entry.streak), Theme.RESULT_SURVIVED_TEXT
	end
	if entry.status == Status.Eliminated and entry.lastSeconds ~= nil then
		local lasted = entry.lastSeconds
		if entry.bestSeconds ~= nil then
			-- The server keeps best >= last; max() just keeps the line sensible if it ever lags.
			local best = math.max(entry.bestSeconds, lasted)
			return string.format("You lasted %ds (best %ds)", lasted, best), Theme.RESULT_ELIMINATED_TEXT
		end
		return string.format("You lasted %ds", lasted), Theme.RESULT_ELIMINATED_TEXT
	end
	return nil, nil
end

-- Builds the m:ss text, or "--:--" for an untimed phase. Returns text and seconds left.
local function countdownText(endsAt: number?): (string, number?)
	-- endsAt ~= endsAt is true only for NaN, which we treat like "untimed".
	if endsAt == nil or endsAt ~= endsAt then
		return "--:--", nil
	end
	local remaining = math.max(0, endsAt - workspace:GetServerTimeNow())
	-- math.ceil gives a whole number (safe for %d) and makes the clock read 0:00
	-- only when time is actually up, matching the server's timeLeft <= 0 check.
	local totalSeconds = math.min(math.ceil(remaining), MAX_COUNTDOWN_SECONDS)
	local minutes = totalSeconds // 60
	local seconds = totalSeconds % 60
	return string.format("%d:%02d", minutes, seconds), totalSeconds
end

-- Construction --------------------------------------------------------------

function RoundHud.new(playerGui: Instance, localPlayerKey: string, callbacks)
	local self = setmetatable({}, RoundHud)
	self._localPlayerKey = localPlayerKey
	self._callbacks = callbacks or {}
	self._latestSnapshot = nil
	self._destroyed = false
	self._destroyedCallbacks = {}
	self._countdownErrorWarned = false

	-- Sit-out request state: we only show the server's value, plus a pending marker.
	self._afkPending = false
	self._pendingAfkValue = false
	self._pendingToken = 0

	-- Final-seconds pulse: the whole second we last pulsed on (nil when not pulsing)
	-- and the running tween, so it can be cancelled.
	self._lastPulseSecond = nil
	self._pulseTween = nil

	-- First-round tip's running fade tween, so destroy can cancel it.
	self._tipTween = nil

	-- Remove a stale copy (for example after a hot reload in Studio) so we never stack HUDs.
	local existing = playerGui:FindFirstChild(SCREEN_GUI_NAME)
	if existing ~= nil then
		existing:Destroy()
	end

	local screenGui = create("ScreenGui", {
		Name = SCREEN_GUI_NAME,
		ResetOnSpawn = false, -- keep the HUD (and its countdown loop) across respawns
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 5,
		-- CoreUISafeInsets is the current way to keep a ScreenGui out of the Roblox
		-- top bar and device notches: the GUI's area starts below the top bar, so
		-- Y scale 0 is already clear of it. This replaces manual
		-- GuiService:GetGuiInset() offsets and IgnoreGuiInset = false, and follows
		-- the top bar if Roblox resizes it.
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
	})
	self._screenGui = screenGui

	-- Top centre stack: transparent container, children laid out vertically.
	-- Row heights below are fractions of this stack. They were rebalanced for round 2
	-- (stack 0.45 -> 0.6 of the screen) so the panel, pill and banner keep their
	-- round 1 on-screen sizes; hidden rows take no space.
	local topStack = create("Frame", {
		Name = "TopStack",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		-- 34% width keeps it between chat (left) and the player list (right) on landscape phones and PC.
		Size = UDim2.fromScale(0.34, 0.6),
		BackgroundTransparency = 1,
		Parent = screenGui,
	})
	create("UISizeConstraint", {
		MinSize = Vector2.new(220, 200),
		MaxSize = Vector2.new(380, 360),
		Parent = topStack,
	})
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Top,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0.02, 0),
		Parent = topStack,
	})

	-- Panel: phase title (+ modifier tag), countdown, alive count.
	local panel = create("Frame", {
		Name = "PhasePanel",
		LayoutOrder = 1,
		Size = UDim2.fromScale(1, 0.44),
		BackgroundColor3 = Theme.PANEL,
		BackgroundTransparency = Theme.PANEL_TRANSPARENCY,
		Parent = topStack,
	})
	addCorner(panel, UDim.new(0, Theme.PANEL_CORNER_PX))
	addBorder(panel)
	addPadding(panel, 0.04, 0.06)

	self._titleLabel = createLabel({
		Name = "PhaseTitle",
		Position = UDim2.fromScale(0, 0),
		Size = TITLE_SIZE_FULL,
		Font = Theme.FONT_MEDIUM,
		Text = "Connecting...",
		Parent = panel,
	}, 10, 26)

	-- Compact modifier tag to the right of the title (Round and Results only).
	local modifierTag = create("Frame", {
		Name = "ModifierTag",
		Position = UDim2.fromScale(0.59, 0.03),
		Size = UDim2.fromScale(0.41, 0.22),
		BackgroundColor3 = Theme.MODIFIER_ACCENT,
		BackgroundTransparency = 0.1,
		Visible = false,
		Parent = panel,
	})
	addCorner(modifierTag, UDim.new(0.5, 0))
	addPadding(modifierTag, 0.07, 0.1)
	self._modifierTag = modifierTag
	self._modifierTagLabel = createLabel({
		Name = "ModifierTagText",
		TextColor3 = Theme.MODIFIER_TAG_TEXT,
		Parent = modifierTag,
	}, 8, 16)

	-- Anchored at its centre so the pulse's UIScale grows it evenly in every direction
	-- (UIScale scales around the AnchorPoint). Centre Y = 0.28 + 0.47 / 2.
	self._countdownLabel = createLabel({
		Name = "Countdown",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.515),
		Size = UDim2.fromScale(1, 0.47),
		Text = "--:--",
		Parent = panel,
	}, 16, 56)
	self._countdownScale = create("UIScale", { Scale = 1, Parent = self._countdownLabel })

	self._aliveLabel = createLabel({
		Name = "AliveCount",
		Position = UDim2.fromScale(0, 0.75),
		Size = UDim2.fromScale(1, 0.25),
		Font = Theme.FONT_MEDIUM,
		Text = "",
		Parent = panel,
	}, 10, 22)
	self._aliveLabel.Visible = false

	-- Modifier announcement card (Intermission only): name line, then a description
	-- that wraps to about two lines on a phone.
	local modifierCard = create("Frame", {
		Name = "ModifierCard",
		LayoutOrder = 2,
		Size = UDim2.fromScale(1, 0.2),
		BackgroundColor3 = Theme.PANEL,
		BackgroundTransparency = Theme.PANEL_TRANSPARENCY,
		Visible = false,
		Parent = topStack,
	})
	addCorner(modifierCard, UDim.new(0, 10))
	addBorder(modifierCard, Theme.MODIFIER_ACCENT, 0.15, 2)
	addPadding(modifierCard, 0.04, 0.06)
	self._modifierCard = modifierCard
	self._modifierNameLabel = createLabel({
		Name = "ModifierName",
		Position = UDim2.fromScale(0, 0),
		Size = UDim2.fromScale(1, 0.42),
		Parent = modifierCard,
	}, 10, 20)
	self._modifierDescriptionLabel = createLabel({
		Name = "ModifierDescription",
		Position = UDim2.fromScale(0, 0.44),
		Size = UDim2.fromScale(1, 0.56),
		Font = Theme.FONT_MEDIUM,
		Parent = modifierCard,
	}, 9, 16)

	-- Status pill for the local player.
	local statusPill = create("Frame", {
		Name = "StatusPill",
		LayoutOrder = 3,
		Size = UDim2.fromScale(0.72, 0.1),
		BackgroundColor3 = Theme.StatusColors.Waiting,
		Parent = topStack,
	})
	addCorner(statusPill, UDim.new(0.5, 0)) -- 0.5 scale rounds the ends fully: a pill
	addPadding(statusPill, 0.06, 0.12)
	self._statusPill = statusPill
	self._statusLabel = createLabel({
		Name = "StatusText",
		Text = "Waiting",
		Parent = statusPill,
	}, 10, 20)

	-- Personal result line (Results only).
	local resultLine = create("Frame", {
		Name = "PersonalResult",
		LayoutOrder = 4,
		Size = UDim2.fromScale(0.9, 0.09),
		BackgroundColor3 = Theme.PANEL,
		BackgroundTransparency = Theme.PANEL_TRANSPARENCY + 0.15,
		Visible = false,
		Parent = topStack,
	})
	addCorner(resultLine, UDim.new(0, 10))
	addPadding(resultLine, 0.04, 0.12)
	self._resultLine = resultLine
	self._resultLabel = createLabel({
		Name = "PersonalResultText",
		Parent = resultLine,
	}, 10, 20)

	-- Message banner (round events, results). Hidden while the message is empty;
	-- UIListLayout skips invisible children so nothing jumps around.
	local banner = create("Frame", {
		Name = "MessageBanner",
		LayoutOrder = 5,
		Size = UDim2.fromScale(1, 0.15),
		BackgroundColor3 = Theme.PANEL,
		BackgroundTransparency = Theme.PANEL_TRANSPARENCY + 0.15,
		Visible = false,
		Parent = topStack,
	})
	addCorner(banner, UDim.new(0, 10))
	addPadding(banner, 0.03, 0.1)
	self._banner = banner
	self._bannerLabel = createLabel({
		Name = "MessageText",
		Font = Theme.FONT_MEDIUM,
		Parent = banner,
	}, 10, 22)

	-- First-round tip. A CanvasGroup so one GroupTransparency tween fades the box and
	-- text together; the visible box is an inner frame so it is part of the faded group.
	-- Bottom centre at 82% height: on landscape phones this sits between the
	-- thumbstick (bottom left) and the jump button (bottom right).
	-- Active = false so it never takes touches meant for the game.
	local tip = create("CanvasGroup", {
		Name = "FirstRoundTip",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 0.82),
		Size = UDim2.fromScale(0.42, 0.1),
		BackgroundTransparency = 1,
		GroupTransparency = 1,
		Active = false,
		Visible = false,
		Parent = screenGui,
	})
	create("UISizeConstraint", {
		MinSize = Vector2.new(240, 40),
		MaxSize = Vector2.new(460, 64),
		Parent = tip,
	})
	local tipBox = create("Frame", {
		Name = "Box",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.PANEL,
		BackgroundTransparency = Theme.PANEL_TRANSPARENCY,
		Active = false,
		Parent = tip,
	})
	addCorner(tipBox, UDim.new(0, 12))
	addPadding(tipBox, 0.04, 0.12)
	createLabel({
		Name = "TipText",
		Font = Theme.FONT_MEDIUM,
		Text = FIRST_ROUND_TIP_TEXT,
		Parent = tipBox,
	}, 10, 20)
	self._tip = tip

	-- Sit-out toggle. Right edge, anchored by its bottom at 62% height so it sits
	-- above the mobile jump button (bottom right) instead of covering it.
	local afkButton = create("TextButton", {
		Name = "SitOutToggle",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -12, 0.62, 0),
		Size = UDim2.fromScale(0.24, 0.11),
		BackgroundColor3 = Theme.TOGGLE_OFF,
		BackgroundTransparency = 0.1,
		AutoButtonColor = true,
		Selectable = true, -- reachable with a gamepad's UI selection
		Font = Theme.FONT_BOLD,
		Text = "Sit out next round: ...",
		TextColor3 = Theme.TEXT,
		TextScaled = true,
		TextWrapped = true,
		Parent = screenGui,
	})
	-- At least 48 px tall: comfortably above the ~44 px minimum touch target.
	create("UISizeConstraint", {
		MinSize = Vector2.new(160, 48),
		MaxSize = Vector2.new(280, 64),
		Parent = afkButton,
	})
	create("UITextSizeConstraint", { MinTextSize = 11, MaxTextSize = 22, Parent = afkButton })
	addCorner(afkButton, UDim.new(0, 12))
	addBorder(afkButton)
	addPadding(afkButton, 0.06, 0.14)
	self._afkButton = afkButton

	-- Activated fires for touch, mouse click and gamepad select alike.
	afkButton.Activated:Connect(function()
		local ok, err = pcall(self._onAfkButtonActivated, self)
		if not ok then
			warn("[Game001] Sit-out toggle failed: " .. tostring(err))
		end
	end)

	-- Stop the countdown and notify listeners whenever the GUI goes away.
	screenGui.Destroying:Connect(function()
		self:_markDestroyed()
	end)

	self:_renderAfkButton() -- dimmed "..." until the first snapshot arrives
	screenGui.Parent = playerGui
	self:_startCountdownLoop()
	return self
end

-- Countdown -----------------------------------------------------------------

-- One pulse: UIScale 1 -> PULSE_SCALE -> 1 (the tween reverses on its own).
function RoundHud:_pulseCountdown()
	if self._pulseTween ~= nil then
		self._pulseTween:Cancel()
	end
	self._countdownScale.Scale = 1
	local tween = TweenService:Create(
		self._countdownScale,
		-- time, style, direction, repeatCount, reverses
		TweenInfo.new(Theme.PULSE_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, true),
		{ Scale = Theme.PULSE_SCALE }
	)
	-- Only the latest tween is kept; a finished, unreferenced Tween is garbage collected.
	self._pulseTween = tween
	tween:Play()
end

-- Stops any pulse and puts the countdown back to normal size.
function RoundHud:_stopPulse()
	if self._pulseTween ~= nil then
		self._pulseTween:Cancel()
		self._pulseTween = nil
	end
	self._countdownScale.Scale = 1
	self._lastPulseSecond = nil
end

function RoundHud:_updateCountdown()
	local snapshot = self._latestSnapshot
	local endsAt = if snapshot ~= nil then snapshot.endsAt else nil
	local phase = if snapshot ~= nil then snapshot.phase else nil
	local text, secondsLeft = countdownText(endsAt)
	if self._countdownLabel.Text ~= text then
		self._countdownLabel.Text = text
	end

	-- Final seconds of a Round get the warning colour and a pulse; other timed
	-- phases keep the softer "urgent" colour for their last few seconds.
	local finalSeconds = phase == Phase.Round and secondsLeft ~= nil and secondsLeft <= Theme.WARNING_SECONDS
	local urgent = secondsLeft ~= nil and secondsLeft <= Theme.URGENT_SECONDS
	self._countdownLabel.TextColor3 = if finalSeconds
		then Theme.COUNTDOWN_WARNING
		elseif urgent then Theme.COUNTDOWN_URGENT
		else Theme.TEXT

	if finalSeconds then
		-- Pulse once each time the shown whole second changes (this runs 10x a second).
		-- No pulse on 0:00; the phase is about to change.
		if secondsLeft ~= self._lastPulseSecond and secondsLeft > 0 then
			self._lastPulseSecond = secondsLeft
			self:_pulseCountdown()
		end
	elseif self._lastPulseSecond ~= nil or self._pulseTween ~= nil then
		-- Phase changed or time went back above the threshold: stop and reset.
		self:_stopPulse()
	end
end

-- Recomputes the countdown locally every 0.1 s from endsAt and the shared server
-- clock, so it stays smooth without the server sending a snapshot every second.
function RoundHud:_startCountdownLoop()
	task.spawn(function()
		while not self._destroyed and self._screenGui.Parent ~= nil do
			local ok, err = pcall(self._updateCountdown, self)
			if not ok and not self._countdownErrorWarned then
				-- Warn once; this loop runs 10 times a second.
				self._countdownErrorWarned = true
				warn("[Game001] HUD countdown failed: " .. tostring(err))
			end
			task.wait(COUNTDOWN_INTERVAL_SECONDS)
		end
	end)
end

-- Snapshot rendering --------------------------------------------------------

function RoundHud:_serverAfk(): boolean
	local snapshot = self._latestSnapshot
	if snapshot == nil then
		return false
	end
	local entry = readEntry(snapshot, self._localPlayerKey)
	return entry ~= nil and entry.afk
end

-- `entry` is readEntry's result for the local player (nil if not listed yet).
function RoundHud:_renderStatus(snapshot, entry)
	if entry == nil then
		-- Not in the server's list yet (just joined): neutral grey until it is.
		self._statusPill.BackgroundColor3 = Theme.StatusColors.Waiting
		self._statusLabel.TextColor3 = Theme.StatusTextColors.Waiting
		self._statusLabel.Text = "Joining..."
		return
	end

	-- AFK only matters for the next round, so "Sitting out" replaces the status in the
	-- lobby and between rounds. Mid-round and in results we show the real status
	-- (AFK never removes you from the current round), unless you are not in it.
	local phase = snapshot.phase
	local betweenRounds = phase == Phase.Waiting or phase == Phase.Intermission
	local sittingOut = entry.afk and (betweenRounds or entry.status == Status.Waiting)

	local colourKey = if sittingOut then "SittingOut" else entry.status
	local label = if sittingOut then "Sitting out" else entry.status
	local background = Theme.StatusColors[colourKey] or Theme.StatusColors.Waiting
	local textColour = Theme.StatusTextColors[colourKey] or Theme.TEXT

	self._statusPill.BackgroundColor3 = background
	self._statusLabel.TextColor3 = textColour
	self._statusLabel.Text = string.format("%s  ·  Streak %d", label, entry.streak)
end

-- Announcement card in Intermission; compact tag beside the title in Round and Results.
-- Both hidden when the snapshot has no modifier (Waiting, or an older server).
function RoundHud:_renderModifier(snapshot)
	local modifier = readModifier(snapshot)
	local phase = snapshot.phase
	local showCard = modifier ~= nil and phase == Phase.Intermission
	local showTag = modifier ~= nil and (phase == Phase.Round or phase == Phase.Results)

	self._modifierCard.Visible = showCard
	if showCard then
		self._modifierNameLabel.Text = "Next round: " .. modifier.name
		self._modifierDescriptionLabel.Text = modifier.description
		self._modifierDescriptionLabel.Visible = modifier.description ~= ""
	end

	self._modifierTag.Visible = showTag
	if showTag then
		self._modifierTagLabel.Text = modifier.name
	end
	self._titleLabel.Size = if showTag then TITLE_SIZE_WITH_TAG else TITLE_SIZE_FULL
	self._titleLabel.TextXAlignment = if showTag then Enum.TextXAlignment.Right else Enum.TextXAlignment.Center
end

function RoundHud:_renderPersonalResult(snapshot, entry)
	local text, colour = nil, nil
	if snapshot.phase == Phase.Results and entry ~= nil then
		text, colour = personalResultText(entry)
	end
	self._resultLine.Visible = text ~= nil
	if text ~= nil then
		self._resultLabel.Text = text
		self._resultLabel.TextColor3 = colour or Theme.TEXT
	end
end

-- Shows the tip the first time this session the local player is Alive in a Round.
function RoundHud:_maybeShowFirstRoundTip(snapshot, entry)
	if firstRoundTipShown or entry == nil then
		return
	end
	if snapshot.phase ~= Phase.Round or entry.status ~= Status.Alive then
		return
	end
	firstRoundTipShown = true

	local tip = self._tip
	if self._tipTween ~= nil then
		self._tipTween:Cancel()
	end
	tip.GroupTransparency = 1
	tip.Visible = true
	local fadeIn = TweenService:Create(
		tip,
		TweenInfo.new(Theme.TIP_FADE_IN_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ GroupTransparency = 0 }
	)
	self._tipTween = fadeIn
	fadeIn:Play()

	-- Hold, then fade out and hide. About 5 s in total.
	task.delay(Theme.TIP_FADE_IN_SECONDS + Theme.TIP_HOLD_SECONDS, function()
		if self._destroyed then
			return
		end
		local fadeOut = TweenService:Create(
			tip,
			TweenInfo.new(Theme.TIP_FADE_OUT_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ GroupTransparency = 1 }
		)
		self._tipTween = fadeOut
		-- Once: the connection disconnects itself after firing, so nothing lingers.
		fadeOut.Completed:Once(function(playbackState)
			if playbackState == Enum.PlaybackState.Completed and not self._destroyed then
				tip.Visible = false
			end
			if self._tipTween == fadeOut then
				self._tipTween = nil
			end
		end)
		fadeOut:Play()
	end)
end

-- Called by Main with a snapshot that already passed Protocol.isSnapshot.
function RoundHud:applySnapshot(snapshot)
	if self._destroyed then
		return
	end
	self._latestSnapshot = snapshot
	local entry = readEntry(snapshot, self._localPlayerKey)

	local roundNumber = wholeNumber(snapshot.roundNumber)
	self._titleLabel.Text = titleFor(snapshot.phase, roundNumber)

	local showAlive = snapshot.phase == Phase.Round or snapshot.phase == Phase.Results
	self._aliveLabel.Visible = showAlive
	if showAlive then
		self._aliveLabel.Text = string.format(
			"Alive: %d / %d",
			wholeNumber(snapshot.aliveCount),
			wholeNumber(snapshot.participantCount)
		)
	end

	local message = string.sub(snapshot.message, 1, MAX_MESSAGE_LENGTH)
	self._bannerLabel.Text = message
	self._banner.Visible = message ~= ""

	-- A pending sit-out request is settled once the server reports the value we asked for.
	-- (If it never does, the timeout in _onAfkButtonActivated clears the pending state.)
	if self._afkPending and entry ~= nil and entry.afk == self._pendingAfkValue then
		self._afkPending = false
	end

	self:_renderModifier(snapshot)
	self:_renderStatus(snapshot, entry)
	self:_renderPersonalResult(snapshot, entry)
	self:_renderAfkButton()
	self:_updateCountdown()
	self:_maybeShowFirstRoundTip(snapshot, entry)
end

function RoundHud:_renderAfkButton()
	local button = self._afkButton
	if self._latestSnapshot == nil then
		button.Text = "Sit out next round: ..."
		button.BackgroundColor3 = Theme.TOGGLE_OFF
		button.TextTransparency = Theme.TOGGLE_PENDING_TEXT_TRANSPARENCY
		return
	end
	if self._afkPending then
		-- Never show the new value as fact until the server confirms it.
		button.Text = "Sit out next round: saving..."
		button.TextTransparency = Theme.TOGGLE_PENDING_TEXT_TRANSPARENCY
		return
	end
	local afk = self:_serverAfk()
	button.Text = if afk then "Sit out next round: On" else "Sit out next round: Off"
	button.BackgroundColor3 = if afk then Theme.TOGGLE_ON else Theme.TOGGLE_OFF
	button.TextTransparency = 0
end

-- Shows a line in the banner before any snapshot has arrived (connecting, errors).
function RoundHud:showConnectionMessage(text: string)
	if self._destroyed then
		return
	end
	self._bannerLabel.Text = text
	self._banner.Visible = text ~= ""
end

-- Sit-out toggle ------------------------------------------------------------

function RoundHud:_onAfkButtonActivated()
	-- Ignore presses before the first snapshot, while a request is in flight
	-- (also stops spam against the server's rate limit), or after destroy.
	if self._destroyed or self._latestSnapshot == nil or self._afkPending then
		return
	end

	local desiredAfk = not self:_serverAfk()
	self._afkPending = true
	self._pendingAfkValue = desiredAfk
	self._pendingToken += 1
	local token = self._pendingToken
	self:_renderAfkButton()

	local onRequested = self._callbacks.onAfkToggleRequested
	if onRequested ~= nil then
		onRequested(desiredAfk)
	end

	-- Fallback: if no confirming snapshot arrives (dropped by the rate limit, or the
	-- server rejected it), go back to showing the server's last known value.
	task.delay(AFK_PENDING_TIMEOUT_SECONDS, function()
		-- The token check ignores timers from earlier presses that already settled.
		if self._destroyed or not self._afkPending or self._pendingToken ~= token then
			return
		end
		self._afkPending = false
		self:_renderAfkButton()
		local onTimedOut = self._callbacks.onAfkPendingTimedOut
		if onTimedOut ~= nil then
			local ok, err = pcall(onTimedOut)
			if not ok then
				warn("[Game001] Sit-out timeout handler failed: " .. tostring(err))
			end
		end
	end)
end

-- Lifetime ------------------------------------------------------------------

-- Registers a callback that runs once when the HUD is destroyed (e.g. to disconnect remotes).
function RoundHud:onDestroyed(callback: () -> ())
	if self._destroyed then
		task.spawn(callback)
		return
	end
	table.insert(self._destroyedCallbacks, callback)
end

function RoundHud:_markDestroyed()
	if self._destroyed then
		return
	end
	self._destroyed = true -- also stops the countdown loop on its next pass
	-- Stop running tweens so nothing animates a GUI that is going away.
	if self._pulseTween ~= nil then
		self._pulseTween:Cancel()
		self._pulseTween = nil
	end
	if self._tipTween ~= nil then
		self._tipTween:Cancel()
		self._tipTween = nil
	end
	local callbacks = self._destroyedCallbacks
	self._destroyedCallbacks = {}
	for _, callback in callbacks do
		local ok, err = pcall(callback)
		if not ok then
			warn("[Game001] HUD destroy callback failed: " .. tostring(err))
		end
	end
end

function RoundHud:destroy()
	-- Destroying fires the screenGui.Destroying handler, which calls _markDestroyed.
	-- Calling it directly too covers the case where the GUI was already detached.
	self:_markDestroyed()
	self._screenGui:Destroy()
end

return RoundHud
