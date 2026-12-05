--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.HudController  [T16]
-- HUD 위쪽 막대와 사이드 메뉴(UI 스펙 5.1·5.2·5.6.2·5.7.7·5.10.4, 결정 W3-35·W3-43). 값은 서버 속성을 읽어 표시만 한다(서버로 보내는 것은 없다).
--   코인 알약: Coins 카운트업(FxStepper), +N/−N 팝, 코인·광석 비행(HudFx.FlyLayer). 가방 바(60%·90%·가득), 느려짐 칩(5% 이상), 깊이 칩(Merchant 모델 거리 85/173),
--   Mock 배지, 사이드 메뉴(상점 → ShopController.open(), 설정 → ModalManager.open('Settings')) 와 상점 배지, 상인 이름표 World_MerchantTag,
--   가득 배너(BagFull false -> true 에서 ToastController.show('banner', 'toast.bag_full')), CoreGui 백팩·체력바 끄기(pcall + 재시도), 월드 간판 StringKey 채우기(ko 고정).
-- 소유 경계: StatusBlock·MockBadge·SideMenu·DepthChip·HudFx.FlyLayer 와 상인 이름표는 이 컨트롤러가 쓴다. ActionButton·TouchHint·KeyHint 는 ActionController,
--   목표 카드(T17)는 이 파일이 다루지 않는다. 키보드 B·패드 Y 는 잡지 않는다(T17 ModalManager).
-- 공개: setActionChip(source, text?, colorToken?, priority)(구현만, 1주 차 호출 0), setShopBadgeForced(on)(GuideController 가 부른다), getActionChip(), actionChipChanged,
--   noteSellRequest()(ActionController 가 Sell 을 보낸 직후 부른다: 그 뒤 1초 안의 코인 증가·가방 감소에도 판매 연출 시간표를 건다. 속성이 SellResult 보다 먼저 올 수 있어서다).
-- 맨 위에서는 서비스와 상수·표만 둔다. 남의 컨트롤러·UIScaler·TouchLayout 은 쓰는 함수 안에서 늦게 찾는다(결정 W3-31).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")

local Controller = { Name = "HudController", Order = 50 }
-- 시험용 이음매(Edit 자체 점검만 쓴다): names, config, strings, format, theme, iconKit, uiState, net, sfx, player, playerGui, peers, now, merchant, scaler, touchLayout, 그리고 _fallbackOrigin(N2), _barPlan(G-03)
Controller._deps = nil

-- 화면 연출 상수(UI 스펙 절 번호). Config.Play.Ui 와 Theme 에 없는 값만 여기 둔다.
local POP_WINDOW = 0.3 -- 5.1 0.3초 안의 증가는 한 번에 합쳐 표시
local SELL_COUNT_DELAY = 0.35 -- 5.6.3 영수증 타임라인: 0.35초에 코인 카운트업 시작
local SELL_FLY_DELAY = 0.25 -- 5.6.3: 0.25초에 날아가는 코인 시작
local FLY_GAP, FLY_SECONDS, FLY_SPREAD = 0.04, 0.55, 40 -- 5.6.3
local FLY_MIN, FLY_MAX = 3, 14 -- 5.6.3 N = clamp(ceil(sqrt(합계)), 3, 14)
local ORE_FLY_SECONDS = 0.45 -- 5.4 획득 칩 비행(스펙에 시간이 없어 가정)
local DRAIN_SECONDS = 0.5 -- 5.2 판매 뒤 바가 비워지는 시간
local SELL_WINDOW = 1.0 -- Sell 요청 뒤 이 시간 안에 오는 Coins 증가·BagKg 감소는 판매 결과로 본다(스펙에 없어 가정)
local ICON_SPIN_SECONDS = 0.45 -- 5.1 코인 아이콘 회전
local SHAKE_COIN_SECONDS = 0.2 -- 5.1
local FLASH_SECONDS = 0.3 -- 5.2 가득이 되는 순간 흰 번쩍
local CAP_FLASH_SECONDS = 0.4 -- 5.2 용량이 늘 때 라벨이 Gold 로 번쩍
local TICK_MIN_GAP = 0.125 -- 3.7 ui_tick 은 초당 8번까지
local DEPTH_STEP_SECONDS = 0.25 -- 깊이 칩 갱신 간격(4Hz)
local COREGUI_TRIES = 10
local COREGUI_GAP = 0.5
local TAG_WIDTH, TAG_HEIGHT, TAG_RISE = 112, 24, 1.2 -- 5.6.2 상인 이름표 칩(크기는 스펙에 없어 가정), 머리 위 여유 스터드
local TAG_MAX_DISTANCE = 120 -- 5.6.2
local SIDE_PC_RIGHT = 12 -- 4.2

local M = {} -- 지연 적재(Init). 맨 위에서 require 하지 않는다
local E = {} -- 화면 요소 참조(Start)
local S = { ready = false } -- 상태
local conns = {}
local live = setmetatable({}, { __mode = "k" }) -- 인스턴스 -> { 슬롯 -> Tween }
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

local function newSignal()
	local handlers = {}
	local signal = {}
	function signal:Connect(fn)
		local entry = { fn = fn }
		local connection = { Connected = true }
		handlers[#handlers + 1] = entry
		function connection:Disconnect()
			if not connection.Connected then
				return
			end
			connection.Connected = false
			local index = table.find(handlers, entry)
			if index ~= nil then
				table.remove(handlers, index)
			end
		end
		return connection
	end
	local function fire(...)
		for _, entry in ipairs(table.clone(handlers)) do
			task.spawn(entry.fn, ...)
		end
	end
	return signal, fire
end

local chipChanged, fireChipChanged = newSignal()
Controller.actionChipChanged = chipChanged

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
	M.IconKit = dep("iconKit", function()
		return require(ReplicatedStorage.Shared.UI.IconKit)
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

-- 남의 컨트롤러는 쓰는 함수 안에서 늦게 찾는다(없으면 nil 이고 그 기능만 건너뛴다)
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

local function ti(spec)
	local scale = if lowFx() then M.Theme.Motion.LowFxTimeScale else 1
	return TweenInfo.new(spec.Time * scale, spec.Style, spec.Direction)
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

-- 회전으로 흔든다(Shake 토큰: 4번, 0.04초씩, ±6°). 위치를 바꾸지 않아 배치 코드와 부딪치지 않는다. LowFx 에서는 끈다.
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

-- Bump: 아이콘·알약에 달아 둔 UIScale 'Bump' 를 1 -> 1.14 -> 1 로 키운다
local function bump(scaleObj)
	if scaleObj == nil then
		return
	end
	local m = M.Theme.Motion.Bump
	local up = TweenInfo.new(m.Tween.Time / 2, m.Tween.Style, m.Tween.Direction)
	local first = play(scaleObj, up, { Scale = m.Scale }, "bump")
	first.Completed:Connect(function(state)
		if state == Enum.PlaybackState.Completed then
			play(scaleObj, up, { Scale = 1 }, "bump")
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

local function addBumpScale(inst, anchor)
	if inst == nil then
		return nil
	end
	if anchor ~= nil then
		inst.AnchorPoint = anchor.anchor
		inst.Position = anchor.position
	end
	local scaleObj = Instance.new("UIScale")
	scaleObj.Name = "Bump"
	scaleObj.Parent = inst
	return scaleObj
end

-- ── 순수 계산(Edit 자체 점검이 직접 부른다) ───────────────────
-- 가방 상태. ui = Config.Play.Ui. 돌려주는 값: { f, full, state = ok|heavy|near|full, color }
function Controller._bagView(kg, cap, full, ui, epsilon)
	kg = if type(kg) == "number" and kg == kg and kg > 0 then kg else 0
	cap = if type(cap) == "number" and cap == cap and cap > 0 then cap else 0
	local f = if cap > 0 then math.clamp(kg / cap, 0, 1) else 0
	local isFull = full == true or (cap > 0 and kg >= cap - (epsilon or 1e-6))
	local state, color
	if isFull then
		state, color = "full", "Red"
	elseif f >= ui.bagHeavyAt then
		state, color = "near", "Orange"
	elseif f >= ui.bagWarnAt then
		state, color = "heavy", "Gold"
	else
		state, color = "ok", "Green"
	end
	return { f = f, full = isFull, state = state, color = color }
end

-- 이동 감속 %(표시용). maxLoadSlowdown = Config.Formulas.maxLoadSlowdown
function Controller._slowPct(f, strLv, maxLoadSlowdown)
	return math.floor(100 * maxLoadSlowdown(strLv) * f + 0.5)
end

function Controller._depthBand(d, ui)
	if type(d) ~= "number" or d ~= d then
		return nil
	end
	if d < ui.depthMidFrom then
		return "Entrance"
	elseif d < ui.depthDeepFrom then
		return "Mid"
	end
	return "Deep"
end

-- 카운트업: 길이 = clamp(Base + PerLog10 × log10(차이 + 1), Min, Max), Quad Out (UI 스펙 3.6)
function Controller._countDuration(diff, cu)
	return math.clamp(cu.Base + cu.PerLog10 * math.log10(math.max(diff, 0) + 1), cu.Min, cu.Max)
end

function Controller._countStart(c, t, target, cu, low)
	if low then
		c.active, c.shown, c.to = false, target, target
		return
	end
	c.from, c.to, c.t0 = c.shown, target, t
	c.dur = Controller._countDuration(math.abs(target - c.shown), cu)
	c.active = true
end

function Controller._countValue(c, t)
	if not c.active then
		return c.shown, true
	end
	local u = math.clamp((t - c.t0) / c.dur, 0, 1)
	local eased = 1 - (1 - u) * (1 - u)
	c.shown = c.from + (c.to - c.from) * eased
	if u >= 1 then
		c.active, c.shown = false, c.to
		return c.shown, true
	end
	return c.shown, false
end

function Controller._flyCount(total)
	local n = math.ceil(math.sqrt(math.max(total or 0, 0)))
	return math.clamp(n, FLY_MIN, FLY_MAX)
end

function Controller._bezier(a, b, c, u)
	local k = 1 - u
	return a * (k * k) + b * (2 * k * u) + c * (u * u)
end

-- 판매 연출 시간표(순수). 서버는 속성(Coins·BagKg)을 먼저 쓰고 SellResult 를 나중에 보내므로 속성이 먼저 도착할 수 있다.
-- st = 상태 표(S). _sellRequested 가 요청 시각을 적어 두면, 그 뒤 SELL_WINDOW 안의 속성 변화도 시간표를 시작한다.
-- _sellSignal(st, t, kind): kind = "result"(SellResult) | "coins"(Coins 증가) | "bag"(BagKg 감소). 먼저 온 것이 시간표를 정하고(코인 카운트업 0.35초 늦춤,
-- 가방 바 0.5초 비우기) 같은 판매의 나중 것은 따른다. 새로 시작했으면 true. 요청 없이 속성만 바뀐 경우(kind ~= "result")는 시작하지 않는다.
function Controller._sellRequested(st, t)
	st.sellWindowUntil = t + SELL_WINDOW
	st.sellStartedAt = nil
end

function Controller._sellSignal(st, t, kind)
	if kind ~= "result" and not (st.sellWindowUntil ~= nil and t < st.sellWindowUntil) then
		return false
	end
	if st.sellStartedAt ~= nil and t - st.sellStartedAt < SELL_WINDOW then
		return false
	end
	st.sellStartedAt = t
	st.holdUntil = t + SELL_COUNT_DELAY
	st.drainUntil = t + DRAIN_SECONDS + 0.2
	return true
end

-- 가방 바 그리기 판정(순수, G-03). 가득 가방 판매와 가득이 되는 순간에는 서버가 BagKg 와 BagFull 을 같은 프레임에 따로 써서 renderBag 가 연달아 두 번 불린다.
-- 뒤 호출이 앞 호출의 0.5초 비움 트윈과 흰 번쩍을 덮지 않게, 적재율이 바뀐 호출만 크기 트윈을 새로 걸고 가득이 이어지는 동안은 색을 다시 쓰지 않는다.
-- st = 상태 표(S. lastF·wasFull 은 renderBag 끝에서, drainUntil 은 _sellSignal 이 쓴다), view = _bagView 결과, low = 이펙트 줄이기, baseSeconds = BarFill 시간(줄이기 배율 적용).
-- 돌려주는 값: seconds(크기 트윈 시간. nil 이면 새로 걸지 않는다), recolor(남은 번쩍을 멈추고 상태색을 바로 쓴다), flash(흰 번쩍을 건다)
function Controller._barPlan(st, t, view, low, baseSeconds)
	local seconds = nil
	if view.f ~= st.lastF then
		local drain = st.drainUntil ~= nil and t < st.drainUntil and view.f < (st.lastF or 0)
		seconds = if drain then DRAIN_SECONDS else baseSeconds -- 판매 뒤에는 0.5초에 걸쳐 비운다
	end
	local flash = view.full and not st.wasFull and not low
	return seconds, not flash and not (view.full and st.wasFull), flash
end

-- 상점 배지 조건(UI 스펙 5.7.7): 곡괭이 또는 가방의 '현재 + 1' 단계가 열려 있고(unlockZone <= MaxZone) 코인이 가격 이상인 키 목록('Pickaxe2' 꼴)
function Controller._badgeKeys(coins, pickTier, bagTier, maxZone, cfg)
	local keys = {}
	local function consider(kind, list, tier)
		local nextEntry = list[tier + 1]
		if nextEntry ~= nil and nextEntry.unlockZone <= maxZone and coins >= nextEntry.priceCoins then
			keys[#keys + 1] = kind .. (tier + 1)
		end
	end
	consider("Pickaxe", cfg.Pickaxes, pickTier)
	consider("Bag", cfg.Bags, bagTier)
	return keys
end

-- 켜짐 = 강제(안내가 shop) 이거나 아직 알리지 않은 키가 있을 때
function Controller._badgeOn(keys, notified, forced)
	if forced then
		return true
	end
	for _, key in ipairs(keys) do
		if not notified[key] then
			return true
		end
	end
	return false
end

-- ── 화면 갱신 ───────────────────────────────────────────────
local function attr(name)
	return S.player:GetAttribute(name)
end

local function numberAttr(name, default)
	local v = attr(name)
	return if type(v) == "number" and v == v then v else default
end

local function fillLabels(root, skipKeys)
	if root == nil then
		return
	end
	local locale = M.UIState.get("locale")
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("TextLabel") or d:IsA("TextButton") then
			local key = d:GetAttribute("StringKey")
			if type(key) == "string" and (skipKeys == nil or not skipKeys[key]) then
				d.Text = M.Strings.get(key, nil, locale)
			end
		end
	end
end

local function toCanvasDp(layer, screen)
	local scaler = S.scaler
	local s = if scaler ~= nil then scaler.current() else 1
	return (screen - layer.AbsolutePosition) / s
end

local function centerOf(gui, layer)
	local scaler = S.scaler
	local s = if scaler ~= nil then scaler.current() else 1
	return (gui.AbsolutePosition + gui.AbsoluteSize / 2 - layer.AbsolutePosition) / s
end

-- 코인·광석 칩 비행의 폴백 출발점(상인·캐릭터가 카메라 뒤에 있어 화면 좌표를 못 구할 때): 레이어의 가로 가운데, 세로 60%.
-- layerSize 는 픽셀(AbsoluteSize)이고 레이어 안의 위치는 UI 배율 s 가 곱해지는 dp 라서 s 로 나눈다(N2). 계산은 toCanvasDp 와 같은 배율을 쓴다.
local function fallbackOrigin(layerSize)
	local scaler = S.scaler
	local s = if scaler ~= nil then scaler.current() else 1
	return Vector2.new(layerSize.X / 2, layerSize.Y * 0.6) / s
end
Controller._fallbackOrigin = fallbackOrigin -- 시험용 이음매(Edit 자체 점검만 쓴다)

-- 코인 알약 ------------------------------------------------
local coin = { shown = 0, from = 0, to = 0, t0 = 0, dur = 0.35, active = false }

local function writeCoins()
	if E.amount ~= nil then
		E.amount.Text = M.Format.coins(math.floor(coin.shown + 0.5))
	end
end

local function stopCountTask()
	local fx = peer("FxStepper")
	if fx ~= nil then
		fx.remove("HudCoinCount")
	end
end

local function startCount(target)
	local low = lowFx()
	Controller._countStart(coin, now(), target, M.Theme.Motion.CountUp, low)
	local fx = peer("FxStepper")
	if low or fx == nil then
		coin.active, coin.shown = false, target
		writeCoins()
		stopCountTask()
		return
	end
	fx.add("HudCoinCount", function()
		local _, done = Controller._countValue(coin, now())
		writeCoins()
		if done then
			fx.remove("HudCoinCount")
		end
	end)
end

local function floatPop(text, color)
	local label = E.deltaPop
	if label == nil then
		return
	end
	local m = M.Theme.Motion.Float
	label.Text = text
	label.TextColor3 = color
	label.TextTransparency = 0
	label.Visible = true
	local stroke = label:FindFirstChildOfClass("UIStroke")
	if stroke ~= nil then
		stroke.Transparency = 0
	end
	label.Position = UDim2.new(1, -12, 0, 0)
	local rise = if lowFx() then m.Rise / 2 else m.Rise
	play(label, TweenInfo.new(m.Tween.Time, m.Tween.Style, m.Tween.Direction), { Position = UDim2.new(1, -12, 0, -rise) }, "pop")
	local fadeInfo = TweenInfo.new(m.FadeTime, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, m.Tween.Time - m.FadeTime)
	local fade = play(label, fadeInfo, { TextTransparency = 1 }, "fade")
	if stroke ~= nil then
		play(stroke, fadeInfo, { Transparency = 1 }, "fade")
	end
	fade.Completed:Connect(function(state)
		if state == Enum.PlaybackState.Completed then
			label.Visible = false
		end
	end)
end

local function flushPop()
	S.popTimer = false
	local amount = S.popAccum
	S.popAccum = 0
	if amount > 0 then
		floatPop("+" .. M.Format.coins(amount), M.Theme.Colors.Gold)
	end
end

local function flushCount()
	S.holdScheduled = false
	local target = S.pendingTarget
	S.pendingTarget = nil
	if target ~= nil then
		startCount(target)
		bump(E.pillBump)
		if not lowFx() and E.coinIcon ~= nil then
			E.coinIcon.Rotation = 0
			play(E.coinIcon, TweenInfo.new(ICON_SPIN_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rotation = 360 }, "spin")
		end
	end
end

local function onCoins(value)
	local new = if type(value) == "number" and value == value and value >= 0 then value else 0
	local old = S.coinsValue
	S.coinsValue = new
	if old == nil then
		coin.shown, coin.to, coin.active = new, new, false
		writeCoins()
		return
	end
	if new > old then
		local t = now()
		Controller._sellSignal(S, t, "coins") -- Sell 요청 뒤 1초 안의 증가는 판매 결과로 본다(속성이 SellResult 보다 먼저 와도 0.35초 늦춘다)
		S.popAccum += new - old
		if not S.popTimer then
			S.popTimer = true
			task.delay(POP_WINDOW, flushPop)
		end
		S.pendingTarget = new
		local wait = (S.holdUntil or 0) - t
		if wait > 0 then
			if not S.holdScheduled then
				S.holdScheduled = true
				task.delay(wait, flushCount) -- 판매 직후에는 영수증 타임라인(0.35초)에 맞춰 센다
			end
		else
			flushCount()
		end
	elseif new < old then
		-- 감소는 즉시 반영하고 흔든다(구매 확인은 즉각적이어야 한다)
		S.pendingTarget = nil
		coin.shown, coin.to, coin.active = new, new, false
		stopCountTask()
		writeCoins()
		floatPop("−" .. M.Format.coins(old - new), M.Theme.Colors.Red)
		if E.pill ~= nil and not lowFx() then
			local token = (shakeToken[E.pill] or 0) + 1
			shakeToken[E.pill] = token
			task.spawn(function()
				local m = M.Theme.Motion.Shake
				local t0 = now()
				while now() - t0 < SHAKE_COIN_SECONDS and shakeToken[E.pill] == token do
					E.pill.Rotation = (if math.floor((now() - t0) / m.StepTime) % 2 == 0 then 1 else -1) * m.RotationDeg / 2
					task.wait(m.StepTime)
				end
				if shakeToken[E.pill] == token then
					E.pill.Rotation = 0
				end
			end)
		end
	end
end

-- 가방 바 --------------------------------------------------
local function renderBag()
	local ui = M.Config.Play.Ui
	local kg = numberAttr(M.Names.Attr.BagKg, 0)
	local cap = numberAttr(M.Names.Attr.BagCapacity, 0)
	local full = attr(M.Names.Attr.BagFull) == true
	local view = Controller._bagView(kg, cap, full, ui, M.Config.Play.Bag.epsilon)
	local C = M.Theme.Colors
	local barTime = M.Theme.Motion.BarFill.Tween
	local t = now()
	if view.f < (S.lastF or 0) then
		Controller._sellSignal(S, t, "bag") -- Sell 요청 뒤 1초 안의 감소는 판매 결과로 본다(속성이 SellResult 보다 먼저 와도 0.5초에 걸쳐 비운다)
	end
	local seconds, recolor, flash = Controller._barPlan(S, t, view, lowFx(), ti(barTime).Time) -- _sellSignal 다음에 부른다(drainUntil 이 먼저 정해져야 한다)
	if E.fill ~= nil then
		if seconds ~= nil then
			play(E.fill, TweenInfo.new(seconds, barTime.Style, barTime.Direction), { Size = UDim2.new(view.f, 0, 1, 0) }, "fill")
		end
		if recolor then
			local slots = live[E.fill]
			if slots ~= nil and slots.flash ~= nil then
				slots.flash:Cancel() -- 번쩍 도중 가득이 풀리면(판매, 가방 구매) 번쩍을 멈추고 새 색을 쓴다
				slots.flash = nil
			end
			E.fill.BackgroundColor3 = C[view.color]
		end
		if flash then
			E.fill.BackgroundColor3 = C.White
			play(E.fill, TweenInfo.new(FLASH_SECONDS), { BackgroundColor3 = C.Red }, "flash")
		end
	end
	if E.bagLabel ~= nil then
		local args = { cur = M.Format.kg(kg), cap = M.Format.kg(cap) }
		E.bagLabel.Text = T(if view.full then "bag.full_label" else "bag.kg", args)
		if S.lastCap ~= nil and cap > S.lastCap and not lowFx() then
			E.bagLabel.TextColor3 = C.Gold
			play(E.bagLabel, TweenInfo.new(CAP_FLASH_SECONDS), { TextColor3 = C.White }, "cap")
		end
	end
	if kg > (S.lastKg or 0) then
		bump(E.bagBump)
	end
	if view.full and not S.wasFull then
		shake(E.bagIcon)
	end
	-- 느려짐 칩
	if E.slow ~= nil then
		local pct = Controller._slowPct(view.f, numberAttr(M.Names.Attr.StrLv, 1), M.Config.Formulas.maxLoadSlowdown)
		local show = pct >= ui.slowChipMinPct
		E.slow.Visible = show
		if show then
			E.slowText.Text = T("bag.slow", { pct = tostring(pct) })
			E.slowFace.BackgroundColor3 = C[view.color]
			E.slow.BackgroundColor3 = C[view.color .. "Deep"]
			E.slowText.TextColor3 = if view.color == "Red" then C.White else C.Ink
		end
	end
	local became = view.full and not S.wasFull
	S.wasFull, S.lastF, S.lastKg, S.lastCap = view.full, view.f, kg, cap
	return became
end

local function onBagFullAttr(value)
	local full = value == true
	local was = S.bagFullAttr
	S.bagFullAttr = full
	if was == false and full then
		-- BagFull false -> true: 배너와 효과음. 처음 읽는 값(was == nil)에서는 알리지 않는다
		local toast = peer("ToastController")
		if toast ~= nil then
			toast.show("banner", "toast.bag_full")
		end
		M.Sfx.play("bag_full")
	end
end

-- 깊이 칩 --------------------------------------------------
local function findMerchant()
	local d = Controller._deps
	if d ~= nil and d.merchant ~= nil then
		return d.merchant
	end
	for _, inst in ipairs(CollectionService:GetTagged(M.Names.Tag.Merchant)) do
		if inst:IsDescendantOf(workspace) then
			return inst
		end
	end
	return nil
end

local function playerPosition()
	local character = S.player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	return if root ~= nil then root.Position else nil
end

local function renderDepth(force)
	local merchant = findMerchant()
	local pos = playerPosition()
	if merchant == nil or pos == nil then
		return
	end
	local band = Controller._depthBand((pos - merchant:GetPivot().Position).Magnitude, M.Config.Play.Ui)
	if band == nil or (band == S.band and not force) then
		return
	end
	local C = M.Theme.Colors
	for name, seg in pairs(E.segs) do
		local on = name == band
		seg.frame.BackgroundColor3 = if on then C.Gold else C.NavyDeep
		seg.label.TextColor3 = if on then C.Ink else C.Slate
	end
	if S.band ~= nil and E.depthBump ~= nil then
		bump(E.depthBump)
	end
	S.band = band
end

-- 상점 배지 ------------------------------------------------
local function renderBadge()
	if E.badge == nil then
		return
	end
	local keys = Controller._badgeKeys(
		numberAttr(M.Names.Attr.Coins, 0),
		numberAttr(M.Names.Attr.PickaxeTier, 1),
		numberAttr(M.Names.Attr.BagTier, 1),
		numberAttr(M.Names.Attr.MaxZone, 1),
		M.Config
	)
	S.badgeKeys = keys
	local on = Controller._badgeOn(keys, S.notified, S.badgeForced)
	if on == E.badge.Visible then
		return
	end
	E.badge.Visible = on
	if on and not lowFx() then
		-- 맥동은 3번 뒤 멈춘다(동시에 2개 이하: 이 HUD 에서 맥동하는 것은 이 배지 하나뿐이다)
		local m = M.Theme.Motion.Pulse
		local info = TweenInfo.new(m.Tween.Time / 2, m.Tween.Style, m.Tween.Direction, m.Repeats - 1, true)
		E.badgePulse.Scale = 1
		play(E.badgePulse, info, { Scale = 1 + (m.Scale - 1) * 3 }, "pulse")
	end
end

function Controller.setShopBadgeForced(on)
	S.badgeForced = on == true
	if S.ready then
		renderBadge()
	end
end

local function markShopSeen()
	for _, key in ipairs(S.badgeKeys or {}) do
		S.notified[key] = true
	end
	renderBadge()
end

-- 상인 이름표 · 월드 간판 -----------------------------------------
local function plate(parent, name, face, size, chip)
	local Theme = M.Theme
	local C = Theme.Colors
	local corner = if chip then Theme.Shape.ChipCorner else Theme.Shape.PlateCorner
	local base = Instance.new("Frame")
	base.Name = name
	base.Size = size
	base.BackgroundColor3 = C[face .. "Deep"]
	base.BorderSizePixel = 0
	local baseCorner = Instance.new("UICorner")
	baseCorner.Name = "Corner"
	baseCorner.CornerRadius = UDim.new(0, corner)
	baseCorner.Parent = base
	local stroke = Instance.new("UIStroke")
	stroke.Name = "Stroke"
	stroke.Color = C.Ink
	stroke.Thickness = if chip then Theme.Shape.ChipStroke else Theme.Shape.PlateStroke
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = base
	local faceFrame = Instance.new("Frame")
	faceFrame.Name = "Face"
	faceFrame.Size = UDim2.new(1, 0, 1, -Theme.Shape.Lip)
	faceFrame.BackgroundColor3 = C[face]
	faceFrame.BorderSizePixel = 0
	local faceCorner = Instance.new("UICorner")
	faceCorner.Name = "Corner"
	faceCorner.CornerRadius = UDim.new(0, corner)
	faceCorner.Parent = faceFrame
	faceFrame.Parent = base
	base.Parent = parent
	return base, faceFrame
end
Controller._plate = function(...)
	return plate(...)
end

local function buildMerchantTag(playerGui, model)
	local part = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	if part == nil then
		return nil
	end
	local box, size = model:GetBoundingBox()
	local rise = box.Position.Y + size.Y / 2 - part.Position.Y + TAG_RISE
	local gui = Instance.new("BillboardGui")
	gui.Name = "World_MerchantTag"
	gui.ResetOnSpawn = false -- 리스폰 때 PlayerGui 가 비워져도 남는다(상인 모델은 다시 추가되지 않아 이름표를 다시 만들 계기가 없다)
	gui.Size = UDim2.fromOffset(TAG_WIDTH + 16, TAG_HEIGHT + 12)
	gui.AlwaysOnTop = true
	gui.Active = false
	gui.LightInfluence = 0
	gui.MaxDistance = TAG_MAX_DISTANCE
	gui.StudsOffsetWorldSpace = Vector3.new(0, rise, 0)
	local scaleObj = Instance.new("UIScale")
	scaleObj.Name = "Scale"
	scaleObj.Parent = gui
	local chip, face = plate(gui, "Chip", "Navy", UDim2.fromOffset(TAG_WIDTH, TAG_HEIGHT), true)
	chip.AnchorPoint = Vector2.new(0.5, 0.5)
	chip.Position = UDim2.fromScale(0.5, 0.5)
	local label = Instance.new("TextLabel")
	label.Name = "Name"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.FontFace = M.Theme.Font.Bold
	label.TextSize = M.Theme.Type.Caption.Size
	label.TextColor3 = M.Theme.Colors.White
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.AutoLocalize = false
	label:SetAttribute("StringKey", "sell.merchant_name")
	label.Text = T("sell.merchant_name")
	label.Parent = face
	gui.Adornee = part
	gui.Parent = playerGui
	return gui
end
Controller._buildMerchantTag = buildMerchantTag

-- 월드 간판(언어는 ko 고정, 결정 W3-34): StringKey 가 달린 SurfaceGui 안 TextLabel 을 채운다. 스트리밍으로 다시 올 때마다 다시 채운다.
local function signArgs(key)
	if key == "world.portal2.progress" then
		local zone = M.Config.Zones[2]
		return { coins = M.Format.coins(zone.portalCostCoins), level = tostring(zone.requiredTotalLevel) }
	end
	return nil
end

function Controller._fillSign(label)
	local key = label:GetAttribute("StringKey")
	if type(key) ~= "string" then
		return false
	end
	label.Text = M.Strings.get(key, signArgs(key), "ko")
	return true
end

local function fillSignsUnder(root)
	local count = 0
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("TextLabel") and d:FindFirstAncestorWhichIsA("SurfaceGui") ~= nil and Controller._fillSign(d) then
			count += 1
		end
	end
	return count
end

-- 사이드 메뉴 ----------------------------------------------
local function wirePress(button)
	local face = button:FindFirstChild("Face")
	if face == nil then
		return
	end
	local tap = M.Theme.Motion.Tap
	conns[#conns + 1] = button.MouseButton1Down:Connect(function()
		play(face, TweenInfo.new(tap.Press.Time, tap.Press.Style, tap.Press.Direction), {
			Position = UDim2.new(0, 0, 0, tap.FaceDrop),
			Size = UDim2.new(1, 0, 1, -M.Theme.Shape.Lip - tap.FaceDrop),
		}, "tap")
	end)
	local function release()
		play(face, TweenInfo.new(tap.Release.Time, tap.Release.Style, tap.Release.Direction), {
			Position = UDim2.new(0, 0, 0, 0),
			Size = UDim2.new(1, 0, 1, -M.Theme.Shape.Lip),
		}, "tap")
	end
	conns[#conns + 1] = button.MouseButton1Up:Connect(release)
	conns[#conns + 1] = button.MouseLeave:Connect(release)
end

local function applySideLayout()
	if E.side == nil then
		return
	end
	if M.UIState.get("inputMode") == "Touch" then
		local layout = S.touchLayout
		if layout ~= nil then
			local ok, err = pcall(layout.apply, E.hud, M.UIState, { playerGui = S.playerGui, player = S.player })
			if not ok then
				warn("[SMT][Hud] 터치 배치 오류: " .. tostring(err))
			end
		end
	else
		E.side.AnchorPoint = Vector2.new(1, 0.5)
		E.side.Position = UDim2.new(1, -SIDE_PC_RIGHT, 0.5, 0)
	end
end

-- 날아가는 코인·광석 칩 -----------------------------------------
local flyers = {}

local function flyStep()
	local t = now()
	for i = #flyers, 1, -1 do
		local f = flyers[i]
		if t >= f.t0 then
			local u = (t - f.t0) / f.dur
			if u >= 1 then
				table.remove(flyers, i)
				f.gui:Destroy()
				f.onArrive()
			else
				local p = Controller._bezier(f.a, f.b, f.c, u)
				f.gui.Position = UDim2.fromOffset(p.X, p.Y)
				f.gui.Visible = true
			end
		end
	end
	if #flyers == 0 then
		local fx = peer("FxStepper")
		if fx ~= nil then
			fx.remove("HudFly")
		end
	end
end

local function addFlyer(templateName, a, c, t0, dur, spread, tint, onArrive)
	local template = E.fxTemplates and E.fxTemplates:FindFirstChild(templateName)
	local layer = E.flyLayer
	local fx = peer("FxStepper")
	if template == nil or layer == nil or fx == nil then
		onArrive()
		return
	end
	local gui = template:Clone()
	gui.Name = "Fly"
	gui.AnchorPoint = Vector2.new(0.5, 0.5)
	gui.Visible = false
	gui.Position = UDim2.fromOffset(a.X, a.Y)
	if tint ~= nil then
		local body = gui:FindFirstChild("Body")
		if body ~= nil then
			body.BackgroundColor3 = tint
		end
	end
	gui.Parent = layer
	local mid = (a + c) / 2 + Vector2.new((math.random() * 2 - 1) * spread, -math.random() * spread)
	flyers[#flyers + 1] = { gui = gui, a = a, b = mid, c = c, t0 = t0, dur = dur, onArrive = onArrive }
	fx.add("HudFly", flyStep)
end

-- 월드 점을 FlyLayer 안의 dp 로 바꾼다. WorldToScreenPoint 는 위 여백(GuiInset)을 뺀 GUI 좌표라 layer.AbsolutePosition 과 기준이 같다(G-02).
-- 카메라 뒤(Z <= 0)면 nil 이고, 부르는 쪽이 fallbackOrigin 을 쓴다(N2 그대로).
local function worldToLayer(position)
	local camera = workspace.CurrentCamera
	if camera == nil or E.flyLayer == nil then
		return nil
	end
	local v = camera:WorldToScreenPoint(position)
	if v.Z <= 0 then
		return nil
	end
	return toCanvasDp(E.flyLayer, Vector2.new(v.X, v.Y))
end

local function playTick()
	local t = now()
	if t - (S.lastTick or -1) >= TICK_MIN_GAP then
		S.lastTick = t
		M.Sfx.play("ui_tick")
	end
end

local function onSellResult(ok, _code, total)
	if not S.ready or ok ~= true then
		return
	end
	local t = now()
	Controller._sellSignal(S, t, "result") -- 속성이 먼저 와서 시간표가 이미 시작됐으면 그것을 따른다
	shake(E.bagIcon)
	if lowFx() or E.coinIcon == nil or E.flyLayer == nil then
		return
	end
	local amount = if type(total) == "number" and total == total then total else 0
	local merchant = findMerchant()
	local origin = if merchant ~= nil then worldToLayer(merchant:GetPivot().Position + Vector3.new(0, 3, 0)) else nil
	origin = origin or fallbackOrigin(E.flyLayer.AbsoluteSize)
	local target = centerOf(E.coinIcon, E.flyLayer)
	for i = 1, Controller._flyCount(amount) do
		addFlyer("FlyingCoin", origin, target, t + SELL_FLY_DELAY + (i - 1) * FLY_GAP, FLY_SECONDS, FLY_SPREAD, nil, playTick)
	end
end
Controller._onCoins, Controller._renderBag, Controller._onSellResult = onCoins, renderBag, onSellResult -- 시험용 이음매(Edit 자체 점검만 쓴다)

local function onOreGained(oreId)
	if not S.ready or lowFx() or E.bagIcon == nil or E.flyLayer == nil then
		return
	end
	local origin = nil
	local pos = playerPosition()
	if pos ~= nil then
		origin = worldToLayer(pos + Vector3.new(0, 2, 0))
	end
	origin = origin or fallbackOrigin(E.flyLayer.AbsoluteSize)
	local ore = M.Config.ById.Ore[oreId]
	local tint = if ore ~= nil then M.Theme.Rarity[ore.grade] else nil
	addFlyer("OreChip", origin, centerOf(E.bagIcon, E.flyLayer), now(), ORE_FLY_SECONDS, FLY_SPREAD / 2, tint, function()
		bump(E.bagBump)
	end)
end

-- setActionChip: 구현만(1주 차 호출 0). 우선순위가 높은 항목이 이긴다. 그리는 것은 ActionController(AmountTag)다.
local chips = {}
function Controller.setActionChip(source, text, colorToken, priority)
	if type(source) ~= "string" then
		return
	end
	if text == nil then
		chips[source] = nil
	else
		chips[source] = { text = tostring(text), color = colorToken, priority = tonumber(priority) or 0 }
	end
	fireChipChanged(Controller.getActionChip())
end

-- ActionController 가 Sell 을 보낸 직후 부른다(T16 안쪽 약속). 이 뒤 1초 안에 오는 Coins 증가·BagKg 감소를 판매 결과로 본다.
function Controller.noteSellRequest()
	Controller._sellRequested(S, now())
end

function Controller.getActionChip()
	local best = nil
	for _, c in pairs(chips) do
		if best == nil or c.priority > best.priority then
			best = c
		end
	end
	if best == nil then
		return nil, nil
	end
	return best.text, best.color
end

-- CoreGui 백팩·체력바 끄기: 시작 직후에는 실패할 수 있어 pcall 로 감싸고 몇 번 다시 시도한다(UI 스펙 2.6, 6.5-6)
local function disableCoreGui()
	task.spawn(function()
		for _ = 1, COREGUI_TRIES do
			local okA = pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Backpack, false)
			local okB = pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Health, false)
			if okA and okB then
				return
			end
			task.wait(COREGUI_GAP)
		end
	end)
end

local function watch(name, fn)
	fn(S.player:GetAttribute(name))
	conns[#conns + 1] = S.player:GetAttributeChangedSignal(name):Connect(function()
		fn(S.player:GetAttribute(name))
	end)
end

function Controller.Init()
	loadModules()
	M.Sfx.register("ui_click", "rbxasset://sounds/volume_slider.ogg", { volume = 0.4, pitch = 1.0 })
	M.Sfx.register("ui_tick", "rbxasset://sounds/volume_slider.ogg", { volume = 0.25, pitch = 1.6 })
	M.Sfx.register("ui_open", "rbxasset://sounds/volume_slider.ogg", { volume = 0.45, pitch = 1.25 })
	M.Sfx.register("ui_close", "rbxasset://sounds/volume_slider.ogg", { volume = 0.4, pitch = 0.8 })
	M.Sfx.register("bag_full", "rbxasset://sounds/action_jump_land.mp3", { volume = 0.6, pitch = 0.6 })
	S.notified = {}
	S.popAccum = 0
	M.Net.on(M.Names.Remote.SellResult, onSellResult)
	M.Net.on(M.Names.Remote.OreGained, onOreGained)
end

function Controller.Start()
	local d = Controller._deps
	S.player = if d ~= nil and d.player ~= nil then d.player else Players.LocalPlayer
	S.playerGui = if d ~= nil and d.playerGui ~= nil then d.playerGui else S.player:WaitForChild("PlayerGui", 5)
	if S.playerGui == nil then
		warn("[SMT][Hud] PlayerGui 를 찾지 못했다")
		return
	end
	local hud = S.playerGui:FindFirstChild("Hud") or S.playerGui:WaitForChild("Hud", 5)
	local hudFx = S.playerGui:FindFirstChild("HudFx") or S.playerGui:WaitForChild("HudFx", 5)
	if hud == nil then
		warn("[SMT][Hud] Hud 화면을 찾지 못했다")
		return
	end
	E.hud = hud
	local canvas = child(hud, "Canvas")
	E.status = child(canvas, "StatusBlock")
	E.pill = child(E.status, "CoinPill")
	E.amount = child(E.pill, "Face", "Amount")
	E.deltaPop = child(E.pill, "Face", "DeltaPop")
	E.coinIcon = child(E.pill, "Face", "CoinIcon")
	local bagBar = child(E.status, "BagBar")
	E.bagIcon = child(bagBar, "Face", "BagIcon")
	E.fill = child(bagBar, "Face", "Track", "Fill")
	E.bagLabel = child(bagBar, "Face", "Track", "Label")
	E.slow = child(E.status, "SlowChip")
	E.slowFace = child(E.slow, "Face")
	E.slowText = child(E.slow, "Face", "Text")
	E.mock = child(canvas, "MockBadge")
	E.side = child(canvas, "SideMenu")
	E.shopBtn = child(E.side, "ShopButton")
	E.setBtn = child(E.side, "SettingsButton")
	E.badge = child(E.shopBtn, "Badge")
	E.depth = child(canvas, "DepthChip")
	E.segs = {}
	for _, name in ipairs({ "Entrance", "Mid", "Deep" }) do
		local frame = child(E.depth, "Seg_" .. name)
		local label = child(frame, "Label")
		if frame ~= nil and label ~= nil then
			E.segs[name] = { frame = frame, label = label }
		end
	end
	E.flyLayer = child(hudFx, "Canvas", "FlyLayer")
	E.fxTemplates = child(hudFx, "Templates")

	-- 배율과 터치 배치(UIScaler·TouchLayout 은 늦게 찾는다)
	local function sharedUI(name, key)
		return dep(key, function()
			local ui = ReplicatedStorage:FindFirstChild("Shared") and ReplicatedStorage.Shared:FindFirstChild("UI")
			local module = ui and ui:FindFirstChild(name)
			if module == nil then
				return nil
			end
			local ok, value = pcall(require, module)
			return if ok then value else nil
		end)
	end
	S.scaler = sharedUI("UIScaler", "scaler")
	S.touchLayout = sharedUI("TouchLayout", "touchLayout")
	if S.scaler ~= nil then
		pcall(S.scaler.bind, M.UIState, { playerGui = S.playerGui })
	end

	-- 라벨(StringKey)과 Bump 용 UIScale. 목표 카드는 이 컨트롤러가 다루지 않는다.
	local skip = { ["bag.slow"] = true }
	fillLabels(E.status, skip)
	fillLabels(E.mock)
	fillLabels(E.side)
	fillLabels(E.depth)
	E.pillBump = addBumpScale(E.pill, { anchor = Vector2.new(0.5, 0), position = UDim2.new(0.5, 0, 0, 0) })
	E.bagBump = addBumpScale(E.bagIcon)
	E.depthBump = addBumpScale(E.depth, { anchor = Vector2.new(0.5, 1), position = UDim2.new(0.5, 0, 1, -10) })
	if E.badge ~= nil then
		E.badge.AnchorPoint = Vector2.new(0.5, 0.5)
		E.badge.Position = UDim2.new(1, 2 - 9, 0, -2 + 9)
		E.badgePulse = Instance.new("UIScale")
		E.badgePulse.Name = "Pulse"
		E.badgePulse.Parent = E.badge
	end

	-- 속성: 첫 값을 직접 읽은 뒤 변경 신호를 잇는다
	local A = M.Names.Attr
	watch(A.Coins, function(v)
		onCoins(v)
		renderBadge()
	end)
	watch(A.BagKg, renderBag)
	watch(A.BagCapacity, renderBag)
	watch(A.BagFull, function(v)
		renderBag()
		onBagFullAttr(v)
	end)
	watch(A.StrLv, renderBag)
	watch(A.PickaxeTier, renderBadge)
	watch(A.BagTier, renderBadge)
	watch(A.MaxZone, renderBadge)
	renderBag()
	local function renderMock()
		if E.mock ~= nil then
			E.mock.Visible = ReplicatedStorage:GetAttribute(A.DataMode) == "Mock"
		end
	end
	renderMock()
	conns[#conns + 1] = ReplicatedStorage:GetAttributeChangedSignal(A.DataMode):Connect(renderMock)

	-- 사이드 메뉴
	if E.shopBtn ~= nil then
		wirePress(E.shopBtn)
		conns[#conns + 1] = E.shopBtn.Activated:Connect(function()
			if M.UIState.get("modal") ~= nil then
				return
			end
			M.Sfx.play("ui_click")
			local shop = peer("ShopController")
			if shop ~= nil then
				shop.open()
			end
		end)
	end
	if E.setBtn ~= nil then
		wirePress(E.setBtn)
		conns[#conns + 1] = E.setBtn.Activated:Connect(function()
			if M.UIState.get("modal") ~= nil then
				return
			end
			M.Sfx.play("ui_click")
			local modal = peer("ModalManager")
			if modal ~= nil then
				modal.open("Settings")
			end
		end)
	end
	conns[#conns + 1] = M.UIState.changed("modal"):Connect(function(value)
		if value == "Shop" then
			markShopSeen()
		end
	end)
	conns[#conns + 1] = M.UIState.changed("inputMode"):Connect(applySideLayout)
	conns[#conns + 1] = M.UIState.changed("locale"):Connect(function()
		fillLabels(E.status, skip)
		fillLabels(E.mock)
		fillLabels(E.side)
		fillLabels(E.depth)
		renderBag()
	end)
	applySideLayout()

	-- 상인 이름표와 월드 간판
	local function ensureTag()
		if S.tag ~= nil and S.tag.Parent ~= nil then
			return
		end
		local merchant = findMerchant()
		if merchant ~= nil then
			S.tag = buildMerchantTag(S.playerGui, merchant)
		end
	end
	ensureTag()
	conns[#conns + 1] = CollectionService:GetInstanceAddedSignal(M.Names.Tag.Merchant):Connect(function()
		task.defer(ensureTag)
	end)
	conns[#conns + 1] = S.player.CharacterAdded:Connect(function()
		task.defer(ensureTag) -- 리스폰 뒤에도 이름표가 없으면 다시 만든다(안전망)
	end)
	local zone1 = workspace:FindFirstChild("Zone1")
	if zone1 ~= nil then
		fillSignsUnder(zone1)
	end
	conns[#conns + 1] = workspace.DescendantAdded:Connect(function(inst)
		if inst:IsA("TextLabel") and inst:GetAttribute("StringKey") ~= nil and inst:FindFirstAncestorWhichIsA("SurfaceGui") ~= nil then
			Controller._fillSign(inst)
		end
	end)

	-- 깊이 칩(4Hz)
	local fx = peer("FxStepper")
	if fx ~= nil then
		local acc = 0
		fx.add("HudDepth", function(dt)
			acc += dt
			if acc >= DEPTH_STEP_SECONDS then
				acc = 0
				renderDepth(false)
			end
		end)
	end
	renderDepth(true)

	disableCoreGui()
	S.ready = true
	renderBadge()
end

return Controller
