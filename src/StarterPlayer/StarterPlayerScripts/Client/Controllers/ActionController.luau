--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.ActionController  [T16]
-- 맥락 버튼 ActionButton 의 HitArea 입력을 받는 유일한 컨트롤러(UI 스펙 5.3.2~5.3.5, 5.6, 계획 4.4 소유표, 결정 W3-36·W3-37·W3-39).
--   UIState.actionMode 를 정한다(Names.ActionMode 값만). 우선순위: Hidden(모달·로딩) > Sell(상인 12스터드 안 + BagKg > 0) > Shop(가판 10스터드 안, 이미 캐는 중이면 아님) > Full(BagFull) > Mine.
--   입력의 뜻은 누른 순간의 모드로 고정한다: Mine 이면 MiningInput.setHeld(true, 'Touch')로 놓을 때까지 홀드(모드가 바뀌면 setHeld(false)만), 그 밖의 모드는 setHeld 를 부르지 않고 뗄 때(탭) 그 모드의 동작을 한다.
--   판매는 NetClient.fire('Sell')(인자 없음) 하나뿐이다. 모드 Sell + 살아 있음 + DataLoaded + 로딩 닫힘 + 0.5초 잠금 + 거절 응답 뒤 1초 잠금(W4-33) + BagKg > 0 일 때만 보내고, 탭·키보드 E·패드 X 가 두 잠금을 같이 쓴다.
--   상인 앞에서 가방이 비었으면 E·X 는 Sell 을 보내지 않고 흔들기와 toast.nothing_to_sell 만 낸다(쿨다운 3초. 판매를 보낸 뒤 1초 안이면 그것도 내지 않는다, VT18-03). 가득(Full)에서는 탭·클릭·R2 가 흔들기 + 토스트 mine.bag_full(쿨다운 3초).
--   ActionButton 의 Face 색·Icon·Label·AmountTag·크기·위치·보임과 TouchHint·KeyHint·'광석에 가까이 가세요' 말풍선을 쓴다. Ring 은 T15 것이라 쓰지 않는다. 키보드 B·패드 Y·B 는 잡지 않는다(T17 ModalManager).
-- 이 파일은 목표 카드를 쓰지 않는다. 판매 결과 표시는 SellReceipt 가 한다. 이 파일은 SellResult 에서 거절 시각만 읽는다(W4-33). 서버 값(속성·SellResult)을 서버에 되묻거나 다시 보내지 않는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")

local Controller = { Name = "ActionController", Order = 54 }
-- 시험용 이음매(Edit 자체 점검만 쓴다): names, config, strings, format, theme, uiState, net, sfx, player, playerGui, peers, now, 그리고 파일 끝의 _E·_renderHints(N1: Start 없이 Pin 맥동을 시험한다)·_onSellResult(W4-33: Init 없이 거절 응답 처리를 시험한다)
Controller._deps = nil

-- 화면 연출 상수(UI 스펙 절 번호). Config.Play.Ui 에 없는 값만 여기 둔다.
local DIST_STEP_SECONDS = 0.15 -- 거리 갱신 주기(5~10Hz, 결정 W3-39)
local FEEDBACK_COOLDOWN = 3 -- 5.5.1 가득 토스트, 5.6.1 빈 가방 토스트 쿨다운
local SELL_DENY_LOCK_SECONDS = 1.0 -- W4-33(5.6.1): 판매 거절 응답을 받은 뒤 판매 입력을 잠그는 시간. 보낸 뒤 잠금(Config.Play.Ui.sellLockSeconds)과 따로 둘 다 걸린다
local BUBBLE_DELAY = 0.4 -- 5.3.2 HoldNoTarget 이 0.4초 이어질 때
local BUBBLE_SECONDS = 2.0 -- 말풍선 표시 시간(스펙에 없어 가정)
local HINT_SHOW_SECONDS = 10 -- 5.3.5 입력 힌트를 한 번 보여 주는 시간(스펙에 없어 가정)
local HINT_REPEAT_AFTER = 20 -- 5.3.5 20초 동안 스윙이 없으면 다시 표시
local HINT_MAX_SHOWS = 3 -- 5.3.5 세션당 3번
local KEY_PAD_X, KEY_GAP = 8, 8 -- 4.1 KeyHint 안쪽 여백(캡 왼쪽 8, 캡과 글자 사이 8)
local KEY_MAX_WIDTH = 320 -- 4.1 KeyHint 최대 폭
local KEY_CAP_MIN = 44 -- 6.2 KeyCap 최소 폭
local MODE_COLOR = { Mine = "Orange", Full = "Red", Sell = "Green", Shop = "Gold" } -- 5.3.2 표
local MODE_ICON = { Mine = "Pickaxe", Full = "Pickaxe", Sell = "Coin", Shop = "Shop" }
local MODE_LABEL = { Mine = "hud.mine", Full = "hud.full", Sell = "hud.sell", Shop = "hud.shop" }

local M = {}
local E = {}
local S = { ready = false, lastSellAt = -math.huge, sellDeniedAt = -math.huge, lastFeedbackAt = -math.huge, mode = "Hidden", hintKind = "none" }
local conns = {}
local live = setmetatable({}, { __mode = "k" })
local shakeToken = setmetatable({}, { __mode = "k" })

local function dep(key, loader)
	local d = Controller._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function now()
	local d = Controller._deps
	if d ~= nil and d.now ~= nil then
		return d.now()
	end
	return os.clock()
end

local function loadModules()
	M.Names = dep("names", function()
		return require(ReplicatedStorage.Shared.Names)
	end)
	M.Config = dep("config", function()
		return require(ReplicatedStorage.Shared.Config)
	end)
	M.Strings = dep("strings", function()
		return require(ReplicatedStorage.Shared.Strings)
	end)
	M.Format = dep("format", function()
		return require(ReplicatedStorage.Shared.Format)
	end)
	M.Theme = dep("theme", function()
		return require(ReplicatedStorage.Shared.UI.Theme)
	end)
	M.UIState = dep("uiState", function()
		return require(script.Parent.Parent.Core.UIState)
	end)
	M.Net = dep("net", function()
		return require(script.Parent.Parent.Core.NetClient)
	end)
	M.Sfx = dep("sfx", function()
		return require(script.Parent.Parent.Core.Sfx)
	end)
end
Controller._load = loadModules -- 시험용: Init 없이 모듈만 적재한다
Controller._S = S

local function peer(name)
	local d = Controller._deps
	if d ~= nil and d.peers ~= nil and d.peers[name] ~= nil then
		return d.peers[name]
	end
	local child = script.Parent:FindFirstChild(name)
	if child ~= nil and child:IsA("ModuleScript") then
		local ok, value = pcall(require, child)
		if ok and type(value) == "table" then
			return value
		end
	end
	return nil
end

local function T(key, args)
	return M.Strings.get(key, args, M.UIState.get("locale"))
end

local function lowFx()
	return M.UIState.get("lowFx") == true
end

local function play(inst, info, props, slot)
	local slots = live[inst]
	if slots == nil then
		slots = {}
		live[inst] = slots
	end
	local key = slot or "main"
	if slots[key] ~= nil then
		slots[key]:Cancel()
	end
	local tween = TweenService:Create(inst, info, props)
	slots[key] = tween
	tween:Play()
	return tween
end

local function shake(inst)
	if inst == nil or lowFx() then
		return
	end
	local token = (shakeToken[inst] or 0) + 1
	shakeToken[inst] = token
	local m = M.Theme.Motion.Shake
	task.spawn(function()
		for i = 1, m.Steps do
			if shakeToken[inst] ~= token then
				return
			end
			inst.Rotation = (if i % 2 == 1 then 1 else -1) * m.RotationDeg
			task.wait(m.StepTime)
		end
		if shakeToken[inst] == token then
			inst.Rotation = 0
		end
	end)
end

local function child(parent, ...)
	local node = parent
	for _, name in ipairs({ ... }) do
		if node == nil then
			return nil
		end
		node = node:FindFirstChild(name)
	end
	return node
end

-- ── 순수 판정(Edit 자체 점검이 직접 부른다) ───────────────────
-- i = { modal, loading, merchantDist?, stallDist?, bagKg, bagFull, miningState? }, cfg = { sellRange, stallRange }, modes = Names.ActionMode
function Controller._decideMode(i, cfg, modes)
	modes = modes or { Mine = "Mine", Sell = "Sell", Full = "Full", Shop = "Shop", Hidden = "Hidden" }
	if i.modal or i.loading then
		return modes.Hidden
	end
	if i.merchantDist ~= nil and i.merchantDist <= cfg.sellRange and (i.bagKg or 0) > 0 then
		return modes.Sell
	end
	if i.stallDist ~= nil and i.stallDist <= cfg.stallRange and i.miningState ~= "Pending" and i.miningState ~= "Mining" then
		return modes.Shop
	end
	if i.bagFull then
		return modes.Full
	end
	return modes.Mine
end

-- 판매를 보내도 되는가. ctx = { mode, alive, dataLoaded, loading, now, lastSellAt, lockSeconds, bagKg, deniedAt? }
-- deniedAt = 마지막 거절 응답을 받은 시각(W4-33). 그 뒤 SELL_DENY_LOCK_SECONDS 동안 막는다. nil 이면 이 조건은 없다(예전과 같다).
function Controller._sellAllowed(ctx)
	return ctx.mode == "Sell"
		and ctx.alive == true
		and ctx.dataLoaded == true
		and not ctx.loading
		and (ctx.bagKg or 0) > 0
		and ctx.now - ctx.lastSellAt >= ctx.lockSeconds
		and (ctx.deniedAt == nil or ctx.now - ctx.deniedAt >= SELL_DENY_LOCK_SECONDS)
end

-- 가드를 통과하면 net.fire(remoteName) 한 번(인자 없음)과 잠금 시각 기록. state = { lastSellAt, sellDeniedAt? }
function Controller._trySell(ctx, net, remoteName, state)
	ctx.lastSellAt = state.lastSellAt
	ctx.deniedAt = state.sellDeniedAt
	if not Controller._sellAllowed(ctx) then
		return false
	end
	state.lastSellAt = ctx.now
	net.fire(remoteName)
	return true
end

-- 쿨다운 안이면 false, 아니면 시각을 적고 true(가득·빈 가방 피드백 공용). state = { lastFeedbackAt }
function Controller._feedbackDue(state, t, cooldown)
	if t - state.lastFeedbackAt < cooldown then
		return false
	end
	state.lastFeedbackAt = t
	return true
end

-- 입력의 뜻. fx = { mode(): string, setHeld(on), sell(), openShop(), fullFeedback() }
function Controller._newCore(fx)
	local core = { pressMode = nil, held = false }
	function core.press()
		local mode = fx.mode()
		if mode == "Hidden" then
			core.pressMode = nil
			return nil
		end
		core.pressMode = mode
		if mode == "Mine" then
			core.held = true
			fx.setHeld(true)
		end
		return mode
	end
	function core.release(cancelled)
		local pressed = core.pressMode
		core.pressMode = nil
		if pressed == nil then
			return
		end
		if core.held then
			core.held = false
			fx.setHeld(false)
			return
		end
		if cancelled or fx.mode() ~= pressed then
			return -- 눌렀을 때와 모드가 달라졌으면 손을 뗄 때 새 모드의 동작을 하지 않는다
		end
		if pressed == "Sell" then
			fx.sell()
		elseif pressed == "Shop" then
			fx.openShop()
		elseif pressed == "Full" then
			fx.fullFeedback()
		end
	end
	function core.modeChanged(newMode)
		if core.held and newMode ~= "Mine" then
			core.held = false
			fx.setHeld(false)
		end
	end
	function core.abort()
		core.pressMode = nil
		if core.held then
			core.held = false
			fx.setHeld(false)
		end
	end
	return core
end

-- 입력 힌트와 말풍선 한 걸음. h = 지속 상태, i = { tutorialStep, miningState, mode, touch }. 돌려주는 값: 'bubble' | 'intro' | 'none'
-- W4-48: 첫 안내는 그 입력으로 지금 캘 수 있을 때만 보인다(터치는 Mine, PC·패드는 Mine·Shop. 가득은 UI 스펙 4.4 대로 숨김). 숨은 동안은 10초 창과 세션 3번을 쓰지 않는다.
--   hiddenAt = 힌트가 마지막으로 숨은 시각. 창이 열린 채(visibleSince ~= nil) 숨으면 멈춘 시각이고, 다시 보일 때 멈춘 만큼 visibleSince 를 뒤로 민다.
function Controller._newHintState()
	return { swung = false, shows = 0, visibleSince = nil, hiddenAt = nil, noTargetSince = nil, bubbleShown = false, bubbleStart = nil }
end

function Controller._hintStep(h, i, t)
	if i.miningState == "HoldNoTarget" then
		if h.noTargetSince == nil then
			h.noTargetSince = t
		end
		if not h.bubbleShown and t - h.noTargetSince >= BUBBLE_DELAY then
			h.bubbleShown = true
			h.bubbleStart = t
		end
	else
		h.noTargetSince, h.bubbleShown, h.bubbleStart = nil, false, nil
	end
	if h.bubbleStart ~= nil and t - h.bubbleStart < BUBBLE_SECONDS then
		return "bubble"
	end
	local eligible = (i.tutorialStep or 1) <= 1 and not h.swung
	if not eligible then
		h.visibleSince = nil
		return "none"
	end
	local canShow = i.mode == "Mine" or (i.mode == "Shop" and not i.touch)
	if not canShow then
		if h.visibleSince ~= nil and h.hiddenAt == nil then
			h.hiddenAt = t -- 보이던 창을 멈춘다(횟수는 이미 셌다. 남은 시간은 다시 보일 때 쓴다)
		end
		return "none" -- 숨은 동안에는 새 창을 열지 않는다(20초 간격은 계속 흐른다)
	end
	if h.visibleSince ~= nil then
		if h.hiddenAt ~= nil then
			h.visibleSince += t - h.hiddenAt -- 멈춘 동안은 10초 창에 넣지 않는다
			h.hiddenAt = nil
		end
		if t - h.visibleSince < HINT_SHOW_SECONDS then
			return "intro"
		end
		h.visibleSince, h.hiddenAt = nil, t
		return "none"
	end
	if h.shows < HINT_MAX_SHOWS and (h.hiddenAt == nil or t - h.hiddenAt >= HINT_REPEAT_AFTER) then
		h.shows += 1
		h.visibleSince, h.hiddenAt = t, nil
		return "intro"
	end
	return "none"
end

-- ── 상태 읽기 ───────────────────────────────────────────────
local function attr(name)
	return S.player:GetAttribute(name)
end

local function numberAttr(name, default)
	local v = attr(name)
	return if type(v) == "number" and v == v then v else default
end

local function rootPosition()
	local character = S.player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	return if root ~= nil then root.Position else nil
end

local function isAlive()
	local character = S.player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	return humanoid ~= nil and humanoid.Health > 0
end

local function loadingOpen()
	local gui = S.playerGui:FindFirstChild("Loading")
	return gui ~= nil and gui.Enabled == true
end

local function nearestPivot(list, pos)
	local best = nil
	for _, inst in ipairs(list) do
		if inst.Parent ~= nil then
			local ok, pivot = pcall(function()
				return inst:GetPivot().Position
			end)
			if ok then
				local d = (pos - pivot).Magnitude
				if best == nil or d < best then
					best = d
				end
			end
		end
	end
	return best
end

local function gather()
	local pos = rootPosition()
	local mc = peer("MiningController")
	local miningState = nil
	if mc ~= nil and mc.state ~= nil then
		local ok, value = pcall(mc.state)
		miningState = if ok then value else nil
	end
	return {
		modal = M.UIState.get("modal") ~= nil,
		loading = loadingOpen(),
		merchantDist = if pos ~= nil then nearestPivot(CollectionService:GetTagged(M.Names.Tag.Merchant), pos) else nil,
		stallDist = if pos ~= nil then nearestPivot(CollectionService:GetTagged(M.Names.Tag.ShopStall), pos) else nil,
		bagKg = numberAttr(M.Names.Attr.BagKg, 0),
		bagFull = attr(M.Names.Attr.BagFull) == true,
		miningState = miningState,
	}
end

local function modeConfig()
	return { sellRange = M.Config.Play.Sell.rangeStuds, stallRange = M.Config.Play.Ui.shopStallRange }
end

local function currentMode()
	S.inputs = gather()
	return Controller._decideMode(S.inputs, modeConfig(), M.Names.ActionMode)
end

-- ── 그리기 ─────────────────────────────────────────────────
-- G-01(W4-52): 글자의 자연 폭(줄임표로 잘리기 전)을 dp 로 잰다. 잘리는 라벨(TextTruncate = AtEnd)의 TextBounds 는 지금 라벨 폭에 잘린 뒤의 폭이라 그대로 쓰지 않는다.
--   ① TextService:GetTextSize: 기본 글자 크기에서의 폭(화면 배율과 지금 라벨 폭에 무관)
--   ② 잘림을 잠깐 끄고 읽은 TextBounds 를 화면 배율(KeyHint 의 AbsoluteSize.Y ÷ Size.Y.Offset)로 나눈 값: 지금 배율에서 실제로 그려지는 폭
--   둘 중 큰 값을 쓴다. 둘 다 못 읽으면 글자 수 어림값. 최대 폭(KEY_MAX_WIDTH)은 부르는 쪽(renderHints)이 지킨다.
local function textWidth(label, text)
	local width = 0
	local ok, size = pcall(function()
		local font = label.Font
		if font == Enum.Font.Unknown then
			return nil
		end
		return TextService:GetTextSize(text, label.TextSize, font, Vector2.new(10000, 10000))
	end)
	if ok and typeof(size) == "Vector2" and size.X > 0 then
		width = size.X
	end
	local okScale, scale = pcall(function()
		return E.keyHint.AbsoluteSize.Y / E.keyHint.Size.Y.Offset
	end)
	if okScale and type(scale) == "number" and scale > 0 and scale < math.huge then
		local truncate = nil
		local okBounds, bounds = pcall(function()
			truncate = label.TextTruncate
			label.TextTruncate = Enum.TextTruncate.None
			return label.TextBounds.X
		end)
		if truncate ~= nil then
			pcall(function()
				label.TextTruncate = truncate -- 잴 때만 끈 잘림을 바로 되돌린다
			end)
		end
		if okBounds and type(bounds) == "number" and bounds > 0 and bounds / scale > width then
			width = bounds / scale
		end
	end
	if width <= 0 then
		width = (utf8.len(text) or #text) * label.TextSize * 0.62 -- 잴 수 없을 때의 어림값
	end
	return math.ceil(width)
end

local function renderButton()
	local touch = M.UIState.get("inputMode") == "Touch"
	local mode = S.mode
	local visible = touch and mode ~= "Hidden"
	if E.action ~= nil then
		E.action.Visible = visible
	end
	if not visible or MODE_COLOR[mode] == nil or E.face == nil then
		return
	end
	local C = M.Theme.Colors
	local color = MODE_COLOR[mode]
	E.base.BackgroundColor3 = C[color .. "Deep"]
	E.face.BackgroundColor3 = C[color]
	for name, icon in pairs(E.icons) do
		icon.Visible = name == MODE_ICON[mode]
	end
	if E.label ~= nil then
		E.label.Text = T(MODE_LABEL[mode])
	end
	if E.amountTag ~= nil then
		local text, chipColor = nil, nil
		if mode == "Sell" then
			text = "+" .. M.Format.coins(numberAttr(M.Names.Attr.BagValue, 0))
		elseif mode == "Mine" then
			local hud = peer("HudController")
			if hud ~= nil and hud.getActionChip ~= nil then
				text, chipColor = hud.getActionChip()
			end
		end
		E.amountTag.Visible = text ~= nil
		if text ~= nil and E.amountText ~= nil then
			E.amountText.Text = text
			E.amountText.TextColor3 = if chipColor ~= nil and C[chipColor] ~= nil then C[chipColor] else C.Gold
		end
	end
end

-- N1(UI 스펙 5.3.5): 입력 힌트 TouchHint 의 Pin 맥동. E.pinScale = Pin 아래 UIScale Pulse(Start 에서 한 번 만든다. 이름이 Scale 이 아니라 UIScaler 가 건드리지 않는다).
-- renderHints 는 언어·입력 방식이 바뀔 때와 판매 모드에서 0.15초마다 불리므로, 이미 돌고 있으면(S.pinTween) 다시 시작하지 않는다. 안 그러면 1.06배 3번을 못 채우고 끊긴다.
local function stopPinPulse()
	local tween = S.pinTween
	if tween ~= nil then
		S.pinTween = nil
		pcall(function()
			tween:Cancel()
		end)
	end
	if E.pinScale ~= nil then
		E.pinScale.Scale = 1
	end
end

local function startPinPulse()
	if E.pinScale == nil or S.pinTween ~= nil or lowFx() then
		return -- 이펙트 줄이기(LowFx)이면 맥동 없이 정적으로 둔다. 맥동 중에 켜면 남은 시간(최대 3초) 뒤 멈춘다
	end
	local P = M.Theme.Motion.Pulse
	-- Pulse 는 1.0 → 1.06 → 1.0 이 1.0초이므로 한 방향 0.5초 + 되돌림으로 만들고 3번(3초) 뒤 멈춘다. 힌트가 다시 나오면(intro 최대 3번) 또 시작한다.
	local tween = TweenService:Create(E.pinScale, TweenInfo.new(P.Tween.Time / 2, P.Tween.Style, P.Tween.Direction, P.Repeats - 1, true), { Scale = P.Scale })
	S.pinTween = tween
	tween:Play()
end

local function renderHints()
	local touch = M.UIState.get("inputMode") == "Touch"
	local hint = S.hintKind
	if E.touchHint ~= nil then
		local show = touch and S.mode ~= "Hidden" and (hint == "bubble" or (hint == "intro" and S.mode == "Mine")) -- W4-48: 첫 안내는 버튼이 채굴(Mine)일 때만, 말풍선은 그대로
		E.touchHint.Visible = show
		if show then
			E.touchText.Text = T(if hint == "bubble" then "mine.no_target" else "mine.hint.touch")
			if E.touchPin ~= nil then
				E.touchPin.Visible = hint == "intro"
				if hint == "intro" then
					startPinPulse()
				else
					stopPinPulse()
				end
			end
		else
			stopPinPulse()
		end
	end
	if E.keyHint == nil then
		return
	end
	local capText, labelText = nil, nil
	if not touch and S.mode ~= "Hidden" then
		local gamepad = M.UIState.get("inputMode") == "Gamepad"
		if hint == "bubble" then
			labelText = T("mine.no_target")
		elseif S.mode == "Sell" then
			capText = if gamepad then "X" else (if M.Strings.has("key.interact") then T("key.interact") else "E")
			labelText = T("sell.action_amount", { n = M.Format.coins(numberAttr(M.Names.Attr.BagValue, 0)) })
		elseif hint == "intro" then
			capText = if gamepad then "R2" else T("key.mouse_left")
			labelText = T(if gamepad then "mine.hint.gamepad" else "mine.hint.mouse")
		end
	end
	E.keyHint.Visible = labelText ~= nil
	if labelText == nil then
		return
	end
	E.keyLabel.Text = labelText
	local labelW = textWidth(E.keyLabel, labelText)
	local x = KEY_PAD_X
	if capText ~= nil then
		E.keyKey.Text = capText
		local capW = math.max(KEY_CAP_MIN, textWidth(E.keyKey, capText) + 16)
		E.keyCap.Size = UDim2.fromOffset(capW, E.keyCap.Size.Y.Offset)
		E.keyCap.Visible = true
		x = KEY_PAD_X + capW + KEY_GAP
	else
		E.keyCap.Visible = false
	end
	local width = math.min(KEY_MAX_WIDTH, x + labelW + 12)
	E.keyHint.Size = UDim2.fromOffset(width, E.keyHint.Size.Y.Offset)
	E.keyLabel.Position = UDim2.new(0, x, 0, 0)
	E.keyLabel.Size = UDim2.new(1, -(x + 8), 1, 0)
end

-- ── 동작 ───────────────────────────────────────────────────
-- 가득·빈 가방 피드백: 토스트 + 흔들기 + ui_deny, 쿨다운 3초(둘이 같은 쿨다운을 쓴다)
local function feedback(kind, key)
	if not Controller._feedbackDue(S, now(), FEEDBACK_COOLDOWN) then
		return
	end
	local toast = peer("ToastController")
	if toast ~= nil then
		toast.show(kind, key)
	end
	shake(if E.action ~= nil and E.action.Visible then E.action else E.keyHint)
	M.Sfx.play("ui_deny")
end

-- 판매 실패 때 SellReceipt 가 부른다: 버튼(터치) 또는 키 힌트(PC·패드)를 흔든다(결정: 흔들기는 ActionController 몫)
function Controller.shakeButton()
	shake(if E.action ~= nil and E.action.Visible then E.action else E.keyHint)
end

local function sendSell()
	local ctx = {
		mode = currentMode(),
		alive = isAlive(),
		dataLoaded = attr(M.Names.Attr.DataLoaded) == true,
		loading = loadingOpen(),
		now = now(),
		lockSeconds = M.Config.Play.Ui.sellLockSeconds,
		bagKg = S.inputs.bagKg,
	}
	local sent = Controller._trySell(ctx, M.Net, M.Names.Remote.Sell, S)
	if sent then
		-- 판매 연출 시간표를 위해 요청 시각을 HudController 에 알린다(속성이 SellResult 보다 먼저 와도 0.35초·0.5초 연출이 걸리게). 없으면 건너뛴다.
		local hud = peer("HudController")
		if hud ~= nil and hud.noteSellRequest ~= nil then
			pcall(hud.noteSellRequest)
		end
	end
	return sent
end

-- W4-33: SellResult 가 거절(ok 가 true 가 아닌 응답)이면 받은 시각을 적는다. 그 뒤 SELL_DENY_LOCK_SECONDS 동안 탭·E·X 판매가 막힌다(_sellAllowed).
-- 토스트·ui_deny·흔들기는 SellReceipt 가 같은 SellResult 로 한다. 여기서는 시각만 적고 서버에 아무것도 보내지 않는다.
local function onSellResult(ok, _code)
	if ok ~= true then
		S.sellDeniedAt = now()
	end
end

local function setHeld(on)
	local mi = peer("MiningInput")
	if mi ~= nil and mi.setHeld ~= nil then
		mi.setHeld(on, "Touch")
	end
end

local function effects()
	return {
		mode = function()
			return S.mode
		end,
		setHeld = setHeld,
		sell = sendSell,
		openShop = function()
			local shop = peer("ShopController")
			if shop ~= nil then
				shop.open()
			end
		end,
		fullFeedback = function()
			feedback("info", "mine.bag_full")
		end,
	}
end

-- 한 번 다시 계산한다: 모드, 힌트, 그리기. 주기(FxStepper)와 이벤트에서 부른다.
local function recompute()
	if not S.ready then
		return
	end
	local mode = currentMode()
	local changed = mode ~= S.mode
	S.mode = mode
	if changed then
		M.UIState.set("actionMode", mode)
		S.core.modeChanged(mode)
	end
	local previous = S.hintKind
	S.hintKind = Controller._hintStep(S.hint, {
		tutorialStep = numberAttr(M.Names.Attr.TutorialStep, 1),
		miningState = S.inputs.miningState,
		mode = mode,
		touch = M.UIState.get("inputMode") == "Touch", -- W4-48: 터치 안내는 버튼이 Mine 일 때만 센다
	}, now())
	if changed or previous ~= S.hintKind or mode == "Sell" then
		renderButton()
		renderHints()
	end
end

local function inputFinished(input)
	return input.UserInputState == Enum.UserInputState.End or input.UserInputState == Enum.UserInputState.Cancel
end

local function onPressBegan(input)
	if input.UserInputType ~= Enum.UserInputType.Touch then
		return
	end
	if S.activeInput ~= nil then
		if not inputFinished(S.activeInput) then
			return -- 이미 다른 손가락이 누르고 있다
		end
		S.core.abort() -- 끝났는데 신호를 놓친 입력이 남아 있으면 정리한다
		S.activeInput = nil
	end
	recompute()
	local mode = S.core.press()
	if mode == nil then
		return
	end
	S.activeInput = input
	if E.face ~= nil then
		local tap = M.Theme.Motion.Tap
		local size = E.faceSize
		play(E.face, TweenInfo.new(tap.Press.Time, tap.Press.Style, tap.Press.Direction), {
			Position = UDim2.new(E.facePos.X.Scale, E.facePos.X.Offset, E.facePos.Y.Scale, E.facePos.Y.Offset + tap.FaceDrop),
			Size = UDim2.new(size.X.Scale, size.X.Offset, size.Y.Scale, size.Y.Offset - tap.FaceDrop),
		}, "tap")
	end
end

local function onInputEnded(input)
	if S.activeInput == nil or input ~= S.activeInput then
		return
	end
	S.activeInput = nil
	if E.face ~= nil then
		local tap = M.Theme.Motion.Tap
		play(E.face, TweenInfo.new(tap.Release.Time, tap.Release.Style, tap.Release.Direction), {
			Position = E.facePos,
			Size = E.faceSize,
		}, "tap")
	end
	recompute()
	S.core.release(input.UserInputState == Enum.UserInputState.Cancel)
end

-- 키보드 E·패드 X. gameProcessedEvent 가 true 면 무시한다(채팅에 e 를 칠 때 판매가 나가지 않게).
local function onInteract(gameProcessed)
	if gameProcessed or not S.ready then
		return
	end
	recompute()
	if S.mode == "Hidden" then
		return
	end
	local range = M.Config.Play.Sell.rangeStuds
	local dist = S.inputs.merchantDist
	if dist == nil or dist > range then
		return
	end
	if S.inputs.bagKg > 0 then
		sendSell()
	elseif now() - S.lastSellAt >= SELL_DENY_LOCK_SECONDS then -- VT18-03(W4-82 ①): 판매를 보낸 뒤 1초 안의 빈 가방 E 는 경고하지 않는다(판매로 가방이 막 빈 직후의 남은 연타)
		feedback("warn", "toast.nothing_to_sell")
	end
end

local function onInputBegan(input, gameProcessed)
	if input.KeyCode == Enum.KeyCode.E or input.KeyCode == Enum.KeyCode.ButtonX then
		onInteract(gameProcessed)
	end
end

local function fillLabels(root)
	if root == nil then
		return
	end
	local locale = M.UIState.get("locale")
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("TextLabel") or d:IsA("TextButton") then
			local key = d:GetAttribute("StringKey")
			if type(key) == "string" then
				d.Text = M.Strings.get(key, nil, locale)
			end
		end
	end
end

function Controller.Init()
	loadModules()
	S.hint = Controller._newHintState()
	S.core = Controller._newCore(effects())
	M.Net.on(M.Names.Remote.SellResult, onSellResult) -- W4-33. SellReceipt·HudController 도 같은 이벤트를 따로 받는다
end

function Controller.Start()
	local d = Controller._deps
	S.player = if d ~= nil and d.player ~= nil then d.player else Players.LocalPlayer
	S.playerGui = if d ~= nil and d.playerGui ~= nil then d.playerGui else S.player:WaitForChild("PlayerGui", 5)
	if S.playerGui == nil then
		warn("[SMT][Action] PlayerGui 를 찾지 못했다")
		return
	end
	local hud = S.playerGui:FindFirstChild("Hud") or S.playerGui:WaitForChild("Hud", 5)
	local canvas = child(hud, "Canvas")
	if canvas == nil then
		warn("[SMT][Action] Hud 화면을 찾지 못했다")
		return
	end
	E.action = canvas:FindFirstChild("ActionButton")
	E.base = child(E.action, "Base")
	E.face = child(E.action, "Face")
	if E.face ~= nil then
		E.facePos, E.faceSize = E.face.Position, E.face.Size -- 눌림 연출을 마치고 돌아갈 값
	end
	E.label = child(E.face, "Label")
	E.icons = {}
	for _, name in ipairs({ "Pickaxe", "Coin", "Shop" }) do
		local icon = child(E.face, "Icon", name)
		if icon ~= nil then
			E.icons[name] = icon
		end
	end
	E.amountTag = child(E.action, "AmountTag")
	E.amountText = child(E.amountTag, "Face", "Text")
	E.hit = child(E.action, "HitArea")
	E.touchHint = canvas:FindFirstChild("TouchHint")
	E.touchText = child(E.touchHint, "Face", "Text")
	E.touchPin = child(E.touchHint, "Pin")
	if E.touchPin ~= nil then
		-- N1: Pin 맥동용 UIScale 을 한 번만 만든다(이미 있으면 그것을 쓴다. ShopController 의 startPulse 와 같은 방식). 이름이 Scale 이 아니라 UIScaler 가 값을 쓰지 않는다.
		local pulse = E.touchPin:FindFirstChild("Pulse")
		if pulse == nil then
			pulse = Instance.new("UIScale")
			pulse.Name = "Pulse"
			pulse.Parent = E.touchPin
		end
		E.pinScale = pulse
	end
	E.keyHint = canvas:FindFirstChild("KeyHint")
	E.keyCap = child(E.keyHint, "Face", "KeyCap")
	E.keyKey = child(E.keyCap, "Face", "Key")
	E.keyLabel = child(E.keyHint, "Face", "Label")

	S.ready = true
	fillLabels(E.action)
	fillLabels(E.touchHint)
	fillLabels(E.keyHint)

	-- 입력: HitArea 는 이 컨트롤러만 받는다. 손가락이 밖으로 나가도 같은 InputObject 가 끝날 때까지 유지한다.
	if E.hit ~= nil then
		conns[#conns + 1] = E.hit.InputBegan:Connect(onPressBegan)
	end
	conns[#conns + 1] = UserInputService.InputEnded:Connect(onInputEnded)
	conns[#conns + 1] = UserInputService.InputBegan:Connect(onInputBegan)

	-- 상태 변화에 반응: 속성은 첫 값을 직접 읽은 뒤(recompute) 신호를 잇는다
	local A = M.Names.Attr
	for _, name in ipairs({ A.BagKg, A.BagFull, A.BagValue, A.TutorialStep }) do
		conns[#conns + 1] = S.player:GetAttributeChangedSignal(name):Connect(recompute)
	end
	conns[#conns + 1] = M.UIState.changed("modal"):Connect(recompute)
	conns[#conns + 1] = M.UIState.changed("inputMode"):Connect(function()
		renderButton()
		renderHints()
	end)
	conns[#conns + 1] = M.UIState.changed("locale"):Connect(function()
		fillLabels(E.action)
		fillLabels(E.touchHint)
		fillLabels(E.keyHint)
		renderButton()
		renderHints()
	end)
	local loading = S.playerGui:FindFirstChild("Loading")
	if loading ~= nil then
		conns[#conns + 1] = loading:GetPropertyChangedSignal("Enabled"):Connect(recompute)
	end
	conns[#conns + 1] = S.player.CharacterRemoving:Connect(function()
		S.core.abort()
		S.activeInput = nil
	end)

	-- 남의 컨트롤러 신호는 늦게 찾아 잇는다(없으면 그 기능만 건너뛴다)
	local mc = peer("MiningController")
	if mc ~= nil and mc.stateChanged ~= nil then
		conns[#conns + 1] = mc.stateChanged:Connect(function(state)
			if state == "Mining" and not S.hint.swung then
				S.hint.swung = true -- 첫 스윙 = MiningController.stateChanged 가 처음 Mining 이 되는 때
			end
			recompute()
		end)
	end
	local mi = peer("MiningInput")
	if mi ~= nil and mi.changed ~= nil then
		-- PC 좌클릭·패드 R2 는 MiningInput 이 받는다. 가득(Full)에서 눌렀으면 흔들기 + 토스트(쿨다운 3초)
		conns[#conns + 1] = mi.changed:Connect(function(held)
			if held and S.mode == "Full" and M.UIState.get("inputMode") ~= "Touch" then
				feedback("info", "mine.bag_full")
			end
		end)
	end

	-- 거리 갱신: 공용 루프(FxStepper)에 등록한다. 없으면 느린 자체 반복으로 대신한다.
	local fx = peer("FxStepper")
	if fx ~= nil then
		local acc = 0
		fx.add("ActionDist", function(dt)
			acc += dt
			if acc >= DIST_STEP_SECONDS then
				acc = 0
				recompute()
			end
		end)
	else
		task.spawn(function()
			while S.ready do
				recompute()
				task.wait(DIST_STEP_SECONDS)
			end
		end)
	end
	S.mode = "Hidden"
	recompute()
	renderButton()
	renderHints()
end

-- 시험용 이음매(Edit 자체 점검만 쓴다, N1): 화면 참조 표와 힌트 그리기. Start 를 부르지 않고 Pin 맥동(S.pinTween·E.pinScale)을 시험한다.
Controller._E = E
Controller._renderHints = renderHints
Controller._onSellResult = onSellResult -- W4-33: Init 없이 거절 응답 처리를 시험한다(Edit 자체 점검만 쓴다)

return Controller
