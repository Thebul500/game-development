--[[
	Theme
	Colours, fonts and sizes for the Game001 HUD, kept in one place so the look can
	be tuned without touching layout code. Client only; nothing here is game state.
	Frozen so a typo that writes to it errors loudly instead of silently changing the look.
]]

local Theme = {
	-- Gotham is a long-standing built-in font that reads well at small sizes on phones.
	FONT_BOLD = Enum.Font.GothamBold,
	FONT_MEDIUM = Enum.Font.GothamMedium,

	TEXT = Color3.fromRGB(255, 255, 255),
	TEXT_DARK = Color3.fromRGB(28, 28, 32),
	-- Outline drawn around text (UIStroke) so it stays readable over a bright sky or baseplate.
	TEXT_OUTLINE = Color3.fromRGB(0, 0, 0),
	TEXT_OUTLINE_TRANSPARENCY = 0.35,

	PANEL = Color3.fromRGB(18, 22, 30),
	PANEL_TRANSPARENCY = 0.2,
	PANEL_BORDER = Color3.fromRGB(255, 255, 255),
	PANEL_BORDER_TRANSPARENCY = 0.8,
	PANEL_CORNER_PX = 12,

	-- Countdown turns this colour for the last few seconds of a timed phase.
	COUNTDOWN_URGENT = Color3.fromRGB(255, 120, 100),
	URGENT_SECONDS = 5,

	-- Last seconds of a Round: the countdown turns this stronger red and pulses once a second.
	COUNTDOWN_WARNING = Color3.fromRGB(255, 64, 64),
	WARNING_SECONDS = 10,
	-- Peak UIScale of each pulse (tweens 1 -> this -> 1).
	PULSE_SCALE = 1.15,
	PULSE_SECONDS = 0.22, -- one way; the tween reverses, so a pulse takes twice this

	-- Round modifier: the Intermission announcement card and the in-round tag.
	MODIFIER_ACCENT = Color3.fromRGB(170, 120, 255),
	MODIFIER_TAG_TEXT = Color3.fromRGB(255, 255, 255),

	-- Personal result line in Results.
	RESULT_SURVIVED_TEXT = Color3.fromRGB(255, 214, 80),
	RESULT_ELIMINATED_TEXT = Color3.fromRGB(255, 255, 255),

	-- First-round tip: how long it stays fully visible, and its fade times.
	TIP_HOLD_SECONDS = 4.2,
	TIP_FADE_IN_SECONDS = 0.3,
	TIP_FADE_OUT_SECONDS = 0.5,

	-- Status pill colours (keys match Protocol.Status values, plus SittingOut for AFK).
	StatusColors = {
		Waiting = Color3.fromRGB(125, 128, 138),
		Alive = Color3.fromRGB(46, 184, 100),
		Eliminated = Color3.fromRGB(214, 64, 52),
		Survived = Color3.fromRGB(240, 190, 30),
		SittingOut = Color3.fromRGB(52, 132, 219),
	},
	-- Text colour on each pill: dark text on gold for contrast, white elsewhere.
	StatusTextColors = {
		Waiting = Color3.fromRGB(255, 255, 255),
		Alive = Color3.fromRGB(255, 255, 255),
		Eliminated = Color3.fromRGB(255, 255, 255),
		Survived = Color3.fromRGB(28, 28, 32),
		SittingOut = Color3.fromRGB(255, 255, 255),
	},

	TOGGLE_OFF = Color3.fromRGB(45, 50, 62),
	TOGGLE_ON = Color3.fromRGB(52, 132, 219),
	-- Text fades while a sit-out request is waiting for the server's answer.
	TOGGLE_PENDING_TEXT_TRANSPARENCY = 0.35,
}

table.freeze(Theme.StatusColors)
table.freeze(Theme.StatusTextColors)
return table.freeze(Theme)
