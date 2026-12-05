--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.ShopController  [T17]
-- 상점 화면(UI 스펙 5.7). Order 60. 가격·단계·상태는 Config 와 서버 속성을 표시만 한다. 판정은 서버(ShopBuy)가 한다(조건 T17-4).
--   열기: ShopController.open({ tab?, highlight? }). 옵션이 없으면 현재 목표 단계의 guide(kind = 'shop')의 tab·tier 를 먼저 쓰고(W3-40),
--         없을 때만 UI 스펙 5.7.1 순서(살 수 있는 다음 단계가 있는 탭, 둘 다면 곡괭이 > 마지막에 본 탭 > 곡괭이)를 쓴다. 실제 열기는 ModalManager 가 한다.
--   카드 6상태(5.7.4): Equipped, Owned, Soon / LockedZone, Next, NextShort, LockedOrder (+ 모두 샀으면 HintLine 에 Maxed).
--         아직 안 열린 존(Soon)의 카드는 첫 한 장만 보인다. Next 카드는 키우지 않고 Pulse 는 NextRibbon 에만 건다.
--   구매(조건 T17-2, W3-40): NetClient.invoke('ShopBuy', 'Pickaxe' | 'Bag', 현재 + 1)만 보낸다. 현재 단계 = max(속성, 마지막 성공 응답의 tier).
--         응답을 기다리는 동안 모든 구매 버튼을 잠근다. 응답 뒤 0.5초는 새 구매를 받지 않는다(서버 버킷 5 / 초당 2를 넘지 않게).
--         시간 초과·ServerError·RateLimited 에도 자동으로 다시 보내지 않는다. 응답이 nil·표 아님·code 가 문자열 아님이면 ServerError 로 본다.
--         성공 표시는 응답 ok 로만 한다. 구매 버튼이 없는 카드(Equipped, Owned, Soon, LockedZone, LockedOrder)는 아무것도 보내지 않는다.
--   미리보기(W3-40): Tool 을 복제하지 않는다. 빈 Model 에 Pickaxe_0N 의 자식(부품·WeldConstraint)만 Clone 해 ViewportFrame 에 넣는다(동시 4개 이하).
--         Tool 이 없는 단계(Soon 등)와 가방 카드는 IconKit 평면 아이콘이다.
--   Fit(W3-32): min(1, (캔버스 폭 - 16) / 패널 폭, (캔버스 높이 - 16) / 패널 높이). 캔버스 dp = Shop.Canvas.AbsoluteSize / Shop.Canvas.Scale.Scale.
--         UIScaler 를 부르지 않고 Scale 값은 읽기만 한다. 패널 Fit 은 이 컨트롤러만 쓴다.
--   패드: 카드·탭은 Selectable 이고 선택 테두리는 카드 둘레 8dp 안(바깥 4 + 선 3)에 둔다. A 버튼은 선택한 카드의 구매로 이어진다.
--   남의 컨트롤러(ModalManager, ToastController)는 맨 위에서 require 하지 않고 쓸 때 늦게 찾는다(W3-31).
--   플레이어 속성은 읽기만 한다(클라이언트는 쓰지 않는다). 효과음은 Init 에서 ui_buy 만 등록하고 나머지(ui_deny 등)는 재생만 한다(W3-42).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)
local NetClient = require(Core.NetClient)
local Sfx = require(Core.Sfx)

local Controller = {}
Controller.Name = "ShopController"
Controller.Order = 60

-- 시험용 이음매(Edit 자체 점검만 쓴다): player, playerGui, sharedRoot, lib, net, sfx, peers, clock, noTween, noSchedule, assets, tabs
Controller._deps = nil

-- 탭 표(UI 스펙 5.7.8). 탭을 늘리려면 한 줄 더한다. attr 은 Names.Attr 의 키, kind 는 ShopBuy 의 첫 인자(대문자로 시작).
local TABS = {
	{ id = "pickaxe", kind = "Pickaxe", configKey = "Pickaxes", attr = "PickaxeTier", labelKey = "shop.tab.pickaxe", icon = "Pickaxe", nameKey = "pickaxe." },
	{ id = "bag", kind = "Bag", configKey = "Bags", attr = "BagTier", labelKey = "shop.tab.bag", icon = "Bag", nameKey = "bag." },
}

local WAIT_GUI_SECONDS = 20
local FIT_MARGIN_DP = 16 -- UI 스펙 5.7.2: 캔버스 가장자리에서 8dp씩
local BUY_GAP_SECONDS = 0.5 -- 응답 뒤 다음 구매까지 최소 간격(서버 버킷 5 / 초당 2 이하)
local SCROLL_SECONDS = 0.3 -- UI 스펙 5.7.4: 열릴 때 Next 카드를 가운데로 0.3초(Quad Out)
local STAMP_SECONDS = 0.25 -- UI 스펙 5.7.6: '구매 완료!' 스탬프 스케일 1.4 -> 1 (Back Out 0.25초)
local STAMP_SHOW_SECONDS = 1.0
local STAMP_SCALE_FROM = 1.4
local FLASH_SECONDS = 0.1 -- 카드 흰 번쩍
local MAX_VIEWPORTS = 4 -- UI 스펙 6.5-9: ViewportFrame 은 동시에 4개 이하
local PREVIEW_FOV = 40
local PREVIEW_ROLL_DEG = 35
local FADE_OWNED = 0.6 -- 보유 카드: 전체 60% 투명(UI 스펙 5.7.4)
local FADE_LOCKED_ORDER = 0.7 -- 순서 대기 카드: 70% 투명
local SELECT_OUTSET_DP = 4 -- 패드 선택 테두리: 카드 바깥 4dp + 선 3dp = 7dp < 스크롤러 여백 8dp
local SELECT_STROKE_DP = 3
local BUY_SFX_ID = "rbxasset://sounds/action_jump.mp3" -- 임시음(엔진 내장 파일. ui_open 과 다른 파일로 골랐다)

-- ── 상태 ───────────────────────────────────────────────────────────
local libs = nil
local ui = nil -- 화면 참조(bind 가 채운다)
local cards = {} -- 단계 -> { frame, tier, spec, buy, orig = { [인스턴스] = 원래 투명도 }, hasViewport }
local cardsTab = nil
local currentTab = nil
local lastTab = nil
local pending = nil -- { tab, tier }
local lastOk = {} -- kind -> 마지막 성공 응답의 tier
local lastReplyAt = -math.huge
local coinOverride = nil -- { value, base, tierAttr, tier }: 구매 응답의 남은 코인(임시 표시값). 구매가 속성에 닿기 전까지만 쓴다(W4-57)
local openOpts = nil
local viewportCount = 0
local refreshQueued = false
local connections = {}
local peerCache = {}
local warnedPeer = {}
local pulseTweens = {}
local scrollTween = nil
local selectionImage = nil

-- ── 이음매·공통 도우미 ──────────────────────────────────────────────
local function deps()
	return Controller._deps
end

local function clock()
	local d = deps()
	if d and d.clock then
		return d.clock()
	end
	return os.clock()
end

local function sharedModule(path)
	local d = deps()
	local node = (d and d.sharedRoot) or ReplicatedStorage:FindFirstChild("Shared") or ReplicatedStorage:WaitForChild("Shared", 10)
	for part in string.gmatch(path, "[^.]+") do
		node = node:FindFirstChild(part) or node:WaitForChild(part, 10)
	end
	return require(node)
end

local function L()
	if libs ~= nil then
		return libs
	end
	local d = deps()
	if d and d.lib then
		libs = d.lib
		return libs
	end
	libs = {
		Names = sharedModule("Names"),
		Config = sharedModule("Config"),
		Strings = sharedModule("Strings"),
		Format = sharedModule("Format"),
		Theme = sharedModule("UI.Theme"),
		IconKit = sharedModule("UI.IconKit"),
	}
	return libs
end

local function thePlayer()
	local d = deps()
	if d and d.player then
		return d.player
	end
	return Players.LocalPlayer
end

local function thePlayerGui()
	local d = deps()
	if d and d.playerGui then
		return d.playerGui
	end
	local player = thePlayer()
	return player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", WAIT_GUI_SECONDS)
end

local function theNet()
	local d = deps()
	return (d and d.net) or NetClient
end

local function theSfx()
	local d = deps()
	return (d and d.sfx) or Sfx
end

local function tabs()
	local d = deps()
	return (d and d.tabs) or TABS
end

local function tabById(id)
	for _, tab in ipairs(tabs()) do
		if tab.id == id then
			return tab
		end
	end
	return nil
end

-- 남의 컨트롤러는 쓸 때 늦게 찾는다: _deps.peers[이름]이 있으면 그것, 없으면 Controllers 폴더의 같은 이름을 pcall(require). 없으면 nil.
local function peer(name)
	local d = deps()
	if d and d.peers then
		return d.peers[name]
	end
	local cached = peerCache[name]
	if cached ~= nil then
		return cached
	end
	local module = script.Parent:FindFirstChild(name)
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and type(result) == "table" then
		peerCache[name] = result
		return result
	end
	if not warnedPeer[name] then
		warnedPeer[name] = true
		warn("[SMT][Shop] 컨트롤러를 불러오지 못했다 " .. name .. " " .. tostring(result))
	end
	return nil
end

local function path(root, ...)
	local node = root
	for _, name in ipairs({ ... }) do
		if node == nil then
			return nil
		end
		node = node:FindFirstChild(name)
	end
	return node
end

local function locale()
	local value = UIState.get("locale")
	if value == "ko" or value == "en" then
		return value
	end
	return "ko"
end

local function lowFx()
	return UIState.get("lowFx") == true
end

local function animate()
	local d = deps()
	return not (d and d.noTween) and not lowFx()
end

local function str(key, args)
	return L().Strings.get(key, args, locale())
end

local function attrNumber(name, default)
	local ok, value = pcall(function()
		return thePlayer():GetAttribute(name)
	end)
	if ok and type(value) == "number" and value == value then
		return value
	end
	return default
end

local function hex(color)
	return "#" .. color:ToHex()
end

-- ── 현재 값 ────────────────────────────────────────────────────────
-- 현재 단계 = max(속성, 마지막 성공 응답의 tier). 속성이 응답보다 늦게 올 수 있다(조건 T17-2). 표의 마지막 단계를 넘지 않는다.
local function currentTier(tab)
	local lib = L()
	local attr = attrNumber(lib.Names.Attr[tab.attr], 1)
	local last = lastOk[tab.kind] or 0
	return math.min(#lib.Config[tab.configKey], math.max(1, attr, last))
end
Controller._currentTier = currentTier

local function coinsNow()
	local attr = attrNumber(L().Names.Attr.Coins, 0)
	if coinOverride ~= nil then
		-- 코인 속성이 바뀌었거나 산 단계의 속성이 이미 왔으면 구매가 속성에 닿은 것이다: 바로 버린다(W4-57).
		-- 가격과 목표 보상이 같아 코인 속성이 구매 전 값으로 돌아온 경우도 단계 속성으로 알아챈다
		if attr == coinOverride.base and attrNumber(coinOverride.tierAttr, 1) < coinOverride.tier then
			return coinOverride.value
		end
		coinOverride = nil
	end
	return attr
end

-- ── 순수 로직 ──────────────────────────────────────────────────────
-- 카드 상태(UI 스펙 5.7.4). info = { tier, current, coins, price, unlockZone, configMaxZone, maxZone }
function Controller._cardState(info)
	if info.tier == info.current then
		return "Equipped"
	end
	if info.tier < info.current then
		return "Owned"
	end
	if info.unlockZone > info.configMaxZone then
		return "Soon"
	end
	if info.unlockZone > info.maxZone then
		return "LockedZone"
	end
	if info.tier == info.current + 1 then
		if info.coins >= info.price then
			return "Next"
		end
		return "NextShort"
	end
	return "LockedOrder"
end

-- 한 탭에 보일 카드 목록. 아직 안 열린 존(Soon)의 카드는 첫 한 장만 보이고 나머지는 숨긴다.
-- source = Config.Pickaxes 또는 Config.Bags, ctx = { current, coins, configMaxZone, maxZone }
function Controller._visibleCards(source, ctx)
	local list = {}
	local soonShown = false
	for tier, item in ipairs(source) do
		local state = Controller._cardState({
			tier = tier,
			current = ctx.current,
			coins = ctx.coins,
			price = item.priceCoins,
			unlockZone = item.unlockZone,
			configMaxZone = ctx.configMaxZone,
			maxZone = ctx.maxZone,
		})
		local show = true
		if state == "Soon" then
			show = not soonShown
			soonShown = true
		end
		if show then
			list[#list + 1] = { tier = tier, state = state, price = item.priceCoins, unlockZone = item.unlockZone }
		end
	end
	return list
end

-- 기본 탭(UI 스펙 5.7.1 + W3-40). ctx = { opts, guide, tabsInfo = { { id, hasAffordableNext } }, lastTab }
-- 돌려주는 값: 탭 id, 강조할 단계(없으면 nil)
function Controller._pickTab(ctx)
	local opts = ctx.opts
	if opts ~= nil and opts.tab ~= nil and tabById(opts.tab) ~= nil then
		return opts.tab, opts.highlight
	end
	local guide = ctx.guide
	if (opts == nil or opts.tab == nil) and guide ~= nil and guide.kind == "shop" and guide.tab ~= nil and tabById(guide.tab) ~= nil then
		return guide.tab, (opts and opts.highlight) or guide.tier
	end
	for _, info in ipairs(ctx.tabsInfo) do
		if info.hasAffordableNext then
			return info.id, opts and opts.highlight
		end
	end
	if ctx.lastTab ~= nil and tabById(ctx.lastTab) ~= nil then
		return ctx.lastTab, opts and opts.highlight
	end
	return tabs()[1].id, opts and opts.highlight
end

-- 패널 맞춤(UI 스펙 5.7.2). 캔버스 dp 와 패널 크기(dp)를 받는다.
function Controller._fit(canvasW, canvasH, panelW, panelH)
	return math.min(1, (canvasW - FIT_MARGIN_DP) / panelW, (canvasH - FIT_MARGIN_DP) / panelH)
end

-- 응답 한 번을 { ok, code, tier?, coins?, timedOut? } 로 정리한다. nil·표 아님·code 가 문자열 아님은 ServerError 다.
function Controller._normalizeReply(reply)
	if type(reply) ~= "table" or type(reply.code) ~= "string" then
		return { ok = false, code = "ServerError", timedOut = type(reply) == "table" and reply.timedOut == true }
	end
	if reply.ok == true then
		return {
			ok = true,
			code = reply.code,
			tier = if type(reply.tier) == "number" then reply.tier else nil,
			coins = if type(reply.coins) == "number" then reply.coins else nil,
		}
	end
	return { ok = false, code = reply.code, timedOut = reply.timedOut == true }
end

-- 구매 요청이 나갈 수 있는지(순수). 나가면 (kind, tier), 아니면 (nil, 이유)
function Controller._buyPlan(tabId, tier, current, isPending, now, lastReply, gap)
	local tab = tabById(tabId)
	if tab == nil then
		return nil, "tab"
	end
	if isPending then
		return nil, "pending"
	end
	if now - lastReply < gap then
		return nil, "gap"
	end
	if tier ~= current + 1 then
		return nil, "order"
	end
	return tab.kind, tier
end

-- 타수 칩(UI 스펙 5.7.3·5.7.5): 현재 -> 이 카드의 곡괭이에서 줄어드는 광석 가운데 가장 낮은 등급 하나.
-- 돌려주는 값: { oreId, from, to } 또는 nil
function Controller._hitChip(cfg, zone, fromDamage, toDamage)
	local best, bestGrade = nil, math.huge
	for _, ore in ipairs(cfg.Ores) do
		if ore.zone == zone then
			local grade = cfg.ById.OreGrade[ore.grade]
			local order = if grade ~= nil then grade.index else math.huge
			local from = cfg.Formulas.hitsToBreak(ore.hp, fromDamage)
			local to = cfg.Formulas.hitsToBreak(ore.hp, toDamage)
			if to < from and order < bestGrade then
				best, bestGrade = { oreId = ore.id, from = from, to = to }, order
			end
		end
	end
	return best
end

-- 카드의 표시 문구들(순수. Strings 호출만 한다). item = Config 항목, currentItem = 현재 단계 항목(비교용), showDelta = Next 계열
function Controller._statTexts(tab, item, currentItem, showDelta, carry)
	local lib = L()
	local Format, Theme = lib.Format, lib.Theme
	local green = hex(Theme.Colors.GreenInk)
	local function withDelta(text, delta)
		if showDelta and delta ~= nil and delta > 0 then
			return text .. ' <font color="' .. green .. '">(+' .. Format.coins(delta) .. ")</font>"
		end
		return text
	end
	if tab.id == "pickaxe" then
		local dps = math.floor(item.damage / item.swingInterval + 0.5)
		local curDps = math.floor(currentItem.damage / currentItem.swingInterval + 0.5)
		return {
			withDelta(str("shop.stat.damage", { n = Format.coins(item.damage) }), item.damage - currentItem.damage),
			str("shop.stat.interval", { s = Format.interval(item.swingInterval) }),
			withDelta(str("shop.stat.dps", { n = Format.dps(item.damage / item.swingInterval) }), dps - curDps),
		}
	end
	local delta = item.capacityKg - currentItem.capacityKg
	local capacity = str("shop.stat.capacity", { n = Format.kg(item.capacityKg) })
	if showDelta and delta > 0 then
		capacity = capacity .. ' <font color="' .. green .. '">(+' .. Format.kg(delta) .. ")</font>"
	end
	return {
		capacity,
		str("shop.stat.carry", { ore = carry.name, n = Format.coins(math.floor(item.capacityKg / carry.weight)) }),
		"",
	}
end

-- 상태별 겉모습(UI 스펙 5.7.4 표). 색 이름은 Theme.Colors 의 키다.
local STATE_VIEW = {
	Equipped = { halo = "Green", haloThickness = 3, badge = true, plate = "Green", plateIcon = true, textKey = "shop.state.equipped" },
	Owned = { plate = "Gray", textKey = "shop.state.owned", fade = FADE_OWNED },
	Soon = { halo = "Purple", haloThickness = 2, lock = true, plate = "Gray", textKey = "shop.state.soon" },
	LockedZone = { halo = "Purple", haloThickness = 2, lock = true, plate = "Gray", textKey = "shop.state.locked_zone" },
	Next = { halo = "Gold", haloThickness = 3, ribbon = true, pulse = true, buy = "ready" },
	NextShort = { halo = "Gold", haloThickness = 3, ribbon = true, buy = "short" },
	LockedOrder = { lock = true, plate = "Gray", textKey = "shop.state.locked_order", fade = FADE_LOCKED_ORDER },
}
Controller._STATE_VIEW = STATE_VIEW

-- ── 투명도(보유·순서 대기 카드) ──────────────────────────────────────
local function remember(info, inst)
	local orig = info.orig[inst]
	if orig == nil then
		orig = {}
		if inst:IsA("GuiObject") then
			orig.bg = inst.BackgroundTransparency
		end
		if inst:IsA("TextLabel") or inst:IsA("TextButton") then
			orig.text = inst.TextTransparency
			orig.stroke = inst.TextStrokeTransparency
		end
		if inst:IsA("ImageLabel") or inst:IsA("ViewportFrame") then
			orig.image = inst.ImageTransparency
		end
		if inst:IsA("UIStroke") then
			orig.line = inst.Transparency
		end
		info.orig[inst] = orig
	end
	return orig
end

local function blend(base, alpha)
	return 1 - (1 - base) * (1 - alpha)
end

local function applyFade(info, alpha)
	local nodes = info.frame:GetDescendants()
	table.insert(nodes, info.frame)
	for _, inst in ipairs(nodes) do
		local orig = remember(info, inst)
		if orig.bg ~= nil then
			inst.BackgroundTransparency = blend(orig.bg, alpha)
		end
		if orig.text ~= nil then
			inst.TextTransparency = blend(orig.text, alpha)
			inst.TextStrokeTransparency = blend(orig.stroke, alpha)
		end
		if orig.image ~= nil then
			inst.ImageTransparency = blend(orig.image, alpha)
		end
		if orig.line ~= nil then
			inst.Transparency = blend(orig.line, alpha)
		end
	end
end

-- ── 미리보기 ───────────────────────────────────────────────────────
-- Tool 을 복제하지 않는다. 빈 Model 에 Tool 의 자식 부품만 Clone 한다(결과 Model 안에 Tool 클래스 0, 허용 목록 UNLISTED 방지).
function Controller._previewModel(tool)
	if tool == nil then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = "Preview"
	local copies = {}
	for _, child in ipairs(tool:GetChildren()) do
		if child:IsA("BasePart") then
			local copy = child:Clone()
			copy.Anchored = true
			copy.CanCollide = false
			copy.CanTouch = false
			copy.CanQuery = false
			copy.Massless = true
			copy.Parent = model
			copies[child.Name] = copy
			if child.Name == "Handle" then
				model.PrimaryPart = copy
			end
		end
	end
	-- 복제한 WeldConstraint 의 Part0·Part1 을 복제한 부품으로 다시 잇는다(원본 Tool 의 부품을 가리키지 않게)
	for _, weld in ipairs(model:GetDescendants()) do
		if weld:IsA("WeldConstraint") then
			local p0 = weld.Part0 and copies[weld.Part0.Name]
			local p1 = weld.Part1 and copies[weld.Part1.Name]
			weld.Part0 = p0
			weld.Part1 = p1
		end
	end
	return model
end

-- 가장 얇은 축 쪽에서 보고 가장 긴 축을 위로 세운 뒤 조금 눕힌다. 지름이 뷰포트 높이에 맞는 거리에 둔다.
function Controller._frameCamera(camera, boxCFrame, boxSize)
	local axes = {
		{ v = boxCFrame.RightVector, s = boxSize.X },
		{ v = boxCFrame.UpVector, s = boxSize.Y },
		{ v = boxCFrame.LookVector, s = boxSize.Z },
	}
	table.sort(axes, function(a, b)
		return a.s < b.s
	end)
	local viewAxis = axes[1].v
	local upAxis = axes[3].v
	local radius = boxSize.Magnitude / 2
	local distance = radius / math.sin(math.rad(PREVIEW_FOV / 2)) * 1.05
	local up = CFrame.fromAxisAngle(viewAxis, math.rad(PREVIEW_ROLL_DEG)):VectorToWorldSpace(upAxis)
	local center = boxCFrame.Position
	camera.FieldOfView = PREVIEW_FOV
	camera.CFrame = CFrame.lookAt(center + viewAxis * distance, center, up)
end

local function fillViewport(viewport, model)
	model.Parent = viewport
	local camera = Instance.new("Camera")
	camera.Name = "PreviewCamera"
	local boxCFrame, boxSize = model:GetBoundingBox()
	Controller._frameCamera(camera, boxCFrame, boxSize)
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	viewport.Ambient = Color3.fromRGB(190, 190, 190)
	viewport.LightColor = Color3.fromRGB(255, 255, 255)
	viewport.LightDirection = Vector3.new(-1, -1, -0.6)
end

local function pickaxeTool(tier)
	local d = deps()
	local assets = (d and d.assets) or ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Pickaxes")
	return folder and folder:FindFirstChild(string.format("Pickaxe_%02d", tier))
end

-- ── 카드 만들기와 그리기 ─────────────────────────────────────────────
local function colorOf(name)
	return L().Theme.Colors[name]
end

local function setStatus(action, view, tab, spec)
	local plate = path(action, "StatusPlate")
	local buy = path(action, "BuyButton")
	if buy ~= nil then
		buy.Visible = view.buy ~= nil
	end
	if plate == nil then
		return
	end
	plate.Visible = view.buy == nil
	if view.buy ~= nil then
		return
	end
	local face = plate:FindFirstChild("Face")
	local label = face and face:FindFirstChild("Label")
	local icon = face and face:FindFirstChild("Icon")
	local deep = if view.plate == "Green" then colorOf("GreenDeep") else colorOf("GrayDeep")
	plate.BackgroundColor3 = deep
	if face ~= nil then
		face.BackgroundColor3 = colorOf(view.plate)
	end
	if icon ~= nil then
		icon.Visible = view.plateIcon == true
	end
	if label ~= nil then
		if view.plateIcon then
			label.Position = UDim2.new(0, 38, 0, 0)
			label.Size = UDim2.new(1, -46, 1, 0)
		else
			label.Position = UDim2.new(0, 8, 0, 0)
			label.Size = UDim2.new(1, -16, 1, 0)
		end
		local args = nil
		if view.textKey == "shop.state.locked_zone" then
			args = { zone = str("zone." .. spec.unlockZone) }
		end
		label.Text = str(view.textKey, args)
	end
end

local function setBuyButton(action, view, spec, isPending, anyPending)
	local buy = path(action, "BuyButton")
	if buy == nil or view.buy == nil then
		return
	end
	local face = buy:FindFirstChild("Face")
	local label = face and face:FindFirstChild("Label")
	local priceRow = face and face:FindFirstChild("PriceRow")
	local price = priceRow and priceRow:FindFirstChild("Price")
	local ready = view.buy == "ready"
	buy.BackgroundColor3 = if ready then colorOf("GreenDeep") else colorOf("GrayDeep")
	if face ~= nil then
		face.BackgroundColor3 = if ready then colorOf("Green") else colorOf("Gray")
	end
	if label ~= nil then
		label.Text = if isPending then str("shop.pending") else str("shop.buy")
	end
	if price ~= nil then
		price.Text = L().Format.coins(spec.price)
		price.TextColor3 = if ready then colorOf("Ink") else colorOf("RedDeep")
	end
	buy.Active = not anyPending
	buy.Selectable = false -- 패드는 카드를 선택하고 A 로 구매한다(카드 Selectable)
end

local function stopPulse(ribbon)
	local tween = pulseTweens[ribbon]
	if tween ~= nil then
		tween:Cancel()
		pulseTweens[ribbon] = nil
	end
	local scale = ribbon:FindFirstChild("Pulse")
	if scale ~= nil then
		scale.Scale = 1
	end
end

local function startPulse(ribbon)
	stopPulse(ribbon)
	if not animate() then
		return
	end
	local Pulse = L().Theme.Motion.Pulse
	local scale = ribbon:FindFirstChild("Pulse")
	if scale == nil then
		scale = Instance.new("UIScale")
		scale.Name = "Pulse"
		scale.Parent = ribbon
	end
	scale.Scale = 1
	local info = TweenInfo.new(Pulse.Tween.Time / 2, Pulse.Tween.Style, Pulse.Tween.Direction, Pulse.Repeats - 1, true)
	local tween = TweenService:Create(scale, info, { Scale = Pulse.Scale })
	pulseTweens[ribbon] = tween
	tween:Play()
end

local function setText(label, text)
	if label ~= nil then
		label.Text = text
	end
end

-- 카드 하나를 지금 상태로 다시 그린다(이전 상태와 상관없이 모든 칸을 정한다).
local function applyCard(card, env)
	local spec = card.spec
	local state = spec.state
	local view = STATE_VIEW[state]
	local frame = card.frame
	local face = frame:FindFirstChild("Face")
	local halo = frame:FindFirstChild("Halo")
	local ribbon = frame:FindFirstChild("NextRibbon")
	-- 투명도를 먼저 되돌린다(새로 생긴 자손도 원래 값을 기억한 뒤 섞는다)
	applyFade(card, 0)

	local stats = spec.stats
	setText(path(face, "NameLabel"), str(env.tab.nameKey .. spec.tier))
	setText(path(face, "TierLabel"), str("shop.tier", { n = spec.tier }))
	setText(path(face, "StatA"), stats[1])
	setText(path(face, "StatB"), stats[2])
	setText(path(face, "StatC"), stats[3])

	if halo ~= nil then
		halo.Visible = view.halo ~= nil
		if view.halo ~= nil then
			local stroke = halo:FindFirstChildOfClass("UIStroke")
			if stroke ~= nil then
				stroke.Color = colorOf(view.halo)
				stroke.Thickness = view.haloThickness
			end
		end
	end
	if ribbon ~= nil then
		ribbon.Visible = view.ribbon == true
		if view.pulse then
			startPulse(ribbon)
		else
			stopPulse(ribbon)
		end
	end
	local badge = path(face, "CheckBadge")
	if badge ~= nil then
		badge.Visible = view.badge == true
	end
	local lockOverlay = path(face, "LockOverlay")
	if lockOverlay ~= nil then
		lockOverlay.Visible = view.lock == true
		local reason = lockOverlay:FindFirstChild("Reason")
		if reason ~= nil then
			reason.Text = ""
		end
	end
	local chip = path(face, "Preview", "EffectChip")
	if chip ~= nil then
		chip.Visible = spec.chip ~= nil
		local label = chip:FindFirstChild("Face") and chip.Face:FindFirstChild("Label")
		if label ~= nil and spec.chip ~= nil then
			label.Text = spec.chip
		end
	end
	local stamp = path(face, "Stamp")
	if stamp ~= nil and not card.stamping then
		stamp.Visible = false
		stamp.Text = str("shop.bought")
	end
	local action = path(face, "Action")
	if action ~= nil then
		setStatus(action, view, env.tab, spec)
		setBuyButton(action, view, spec, env.pending ~= nil and env.pending.tab == env.tab.id and env.pending.tier == spec.tier, env.pending ~= nil)
	end
	if view.fade ~= nil then
		applyFade(card, view.fade)
	end
end

local function removeCard(card)
	local pulse = card.frame:FindFirstChild("NextRibbon")
	if pulse ~= nil then
		stopPulse(pulse)
	end
	if card.hasViewport then
		viewportCount = math.max(0, viewportCount - 1)
	end
	card.frame:Destroy()
end

local function fillPreview(card, tab, tier)
	local lib = L()
	local face = card.frame:FindFirstChild("Face")
	local preview = face and face:FindFirstChild("Preview")
	if preview == nil then
		return
	end
	local viewport = preview:FindFirstChild("Viewport")
	local slot = preview:FindFirstChild("IconSlot")
	local model = nil
	if tab.id == "pickaxe" and viewportCount < MAX_VIEWPORTS and viewport ~= nil then
		model = Controller._previewModel(pickaxeTool(tier))
	end
	if model ~= nil then
		fillViewport(viewport, model)
		viewport.Visible = true
		if slot ~= nil then
			slot.Visible = false
		end
		card.hasViewport = true
		viewportCount += 1
		return
	end
	if viewport ~= nil then
		viewport.Visible = false
	end
	if slot ~= nil then
		slot.Visible = true
		local color = nil
		if tab.id == "bag" then
			color = lib.Theme.BagTierColor[tier]
		end
		local icon = lib.IconKit.build(tab.icon, slot.Size.X.Offset, color)
		icon.Name = "Icon"
		icon.Size = UDim2.fromScale(1, 1)
		icon.Position = UDim2.fromScale(0, 0)
		icon.Parent = slot
	end
end

local function makeCard(tab, spec, env)
	local template = path(ui.gui, "Templates", "ItemCard")
	local frame = template:Clone()
	frame.Name = "Card_" .. spec.tier
	frame.LayoutOrder = spec.tier
	frame.Visible = true
	frame.Selectable = true
	if selectionImage ~= nil then
		frame.SelectionImageObject = selectionImage
	end
	local card = { frame = frame, tier = spec.tier, spec = spec, orig = {}, hasViewport = false, stamping = false }
	frame.Parent = ui.scroller
	fillPreview(card, tab, spec.tier)
	local buy = path(frame, "Face", "Action", "BuyButton")
	if buy ~= nil then
		buy.Activated:Connect(function()
			Controller._requestBuy(tab.id, spec.tier)
		end)
	end
	return card
end

-- 한 탭의 카드 목록을 맞춘다(없는 카드는 만들고, 사라진 카드는 지우고, 남은 카드는 그 자리에서 다시 그린다).
local function syncCards(tab)
	local lib = L()
	local Config = lib.Config
	local source = Config[tab.configKey]
	local A = lib.Names.Attr
	local current = currentTier(tab)
	local ctx = {
		current = current,
		coins = coinsNow(),
		configMaxZone = Config.getMaxZone(),
		maxZone = attrNumber(A.MaxZone, 1),
	}
	local list = Controller._visibleCards(source, ctx)
	local want = {}
	for _, spec in ipairs(list) do
		want[spec.tier] = spec
	end
	for tier, card in pairs(cards) do
		if want[tier] == nil then
			removeCard(card)
			cards[tier] = nil
		end
	end
	-- 비교·운반 계산에 쓰는 값
	local currentItem = source[current]
	local zone = math.max(1, math.min(Config.getMaxZone(), ctx.maxZone))
	local carry = { name = "", weight = 1 }
	local zoneInfo = Config.Zones[zone]
	if zoneInfo ~= nil then
		local ore = Config.ById.Ore[zoneInfo.oreIds[1]]
		if ore ~= nil then
			carry = { name = str("ore." .. ore.id), weight = math.max(ore.weight, 1e-6) }
		end
	end
	local env = { tab = tab, pending = pending }
	for _, spec in ipairs(list) do
		local item = source[spec.tier]
		local showDelta = spec.state == "Next" or spec.state == "NextShort"
		spec.stats = Controller._statTexts(tab, item, currentItem, showDelta, carry)
		spec.chip = nil
		if showDelta and tab.id == "pickaxe" then
			local hit = Controller._hitChip(Config, zone, currentItem.damage, item.damage)
			if hit ~= nil then
				local ore = str("ore." .. hit.oreId)
				spec.chip = if hit.to == 1 then str("shop.one_hit", { ore = ore }) else str("shop.hits", { ore = ore, from = hit.from, to = hit.to })
			end
		end
		local card = cards[spec.tier]
		if card == nil then
			card = makeCard(tab, spec, env)
			cards[spec.tier] = card
		end
		card.spec = spec
		applyCard(card, env)
	end
	return list
end

-- ── 머리·탭·힌트 ───────────────────────────────────────────────────
local function tabButtonName(id)
	return "Tab_" .. string.upper(string.sub(id, 1, 1)) .. string.sub(id, 2)
end

-- 탭 단추: 미리 들어 있는 것(Tab_Pickaxe, Tab_Bag)은 그대로 쓰고, 없는 id 만 Templates.TabButton 을 복제한다. LayoutOrder = 탭 표 순서(1부터).
local function ensureTabButtons()
	local rail = ui.tabRail
	local template = path(ui.gui, "Templates", "TabButton")
	for index, tab in ipairs(tabs()) do
		local button = rail:FindFirstChild(tabButtonName(tab.id))
		if button == nil and template ~= nil then
			button = template:Clone()
			button.Name = tabButtonName(tab.id)
			button.Visible = true
			local icon = path(button, "Face", "Icon")
			if icon ~= nil then
				icon:Destroy()
				local newIcon = L().IconKit.build(tab.icon, 28)
				newIcon.Name = "Icon"
				newIcon.AnchorPoint = Vector2.new(0.5, 0)
				newIcon.Position = UDim2.new(0.5, 0, 0, 4)
				newIcon.Parent = path(button, "Face")
			end
			local label = path(button, "Face", "Label")
			if label ~= nil then
				label.Text = str(tab.labelKey)
				ui.tabLabels[tab.id] = label -- 언어가 바뀌면 fillStatic 이 다시 채운다
			end
			button.Parent = rail
		end
		if button ~= nil then
			button.LayoutOrder = index
			if selectionImage ~= nil then
				button.SelectionImageObject = selectionImage
			end
			if ui.tabButtons[tab.id] == nil then
				ui.tabButtons[tab.id] = button
				table.insert(
					connections,
					button.Activated:Connect(function()
						theSfx().play("ui_click")
						Controller._selectTab(tab.id)
					end)
				)
			end
		end
	end
end

local function paintTabs()
	local Colors = L().Theme.Colors
	for id, button in pairs(ui.tabButtons) do
		local selected = id == currentTab
		button.BackgroundColor3 = if selected then Colors.CreamDeep else Colors.GrayDeep
		local face = button:FindFirstChild("Face")
		if face ~= nil then
			face.BackgroundColor3 = if selected then Colors.Cream else Colors.CreamDeep
		end
		local stroke = button:FindFirstChildOfClass("UIStroke")
		if stroke ~= nil then
			stroke.Color = if selected then Colors.Gold else Colors.Ink
		end
	end
end

local function paintHeader()
	if ui.coinAmount ~= nil then
		ui.coinAmount.Text = L().Format.coins(coinsNow())
	end
end

-- HintLine: 현재 탭에 코인이 모자란 다음 카드가 있으면 부족액, 다 샀으면 Maxed, 아니면 다른 탭에 살 수 있는 게 있을 때 알려 준다.
local function paintHint(list, tab)
	if ui.hintLine == nil then
		return
	end
	local lib = L()
	local current = currentTier(tab)
	local coins = coinsNow()
	local text = ""
	local source = lib.Config[tab.configKey]
	for _, spec in ipairs(list) do
		if spec.state == "NextShort" then
			text = str("shop.need_more", { n = lib.Format.coins(math.max(1, spec.price - coins)) })
		end
	end
	if text == "" and current >= #source then
		text = str("shop.state.maxed")
	end
	if text == "" then
		for _, other in ipairs(tabs()) do
			if other.id ~= tab.id then
				local otherSource = lib.Config[other.configKey]
				local otherCurrent = currentTier(other)
				local nextItem = otherSource[otherCurrent + 1]
				if
					nextItem ~= nil
					and nextItem.unlockZone <= lib.Config.getMaxZone()
					and nextItem.unlockZone <= attrNumber(lib.Names.Attr.MaxZone, 1)
					and coins >= nextItem.priceCoins
				then
					text = str("shop.hint.affordable")
				end
			end
		end
	end
	ui.hintLine.Text = text
end

-- 스크롤 단추: 스크롤할 게 있을 때만 보인다(터치는 스와이프라 숨김).
local function paintScrollButtons()
	local scroller = ui.scroller
	if scroller == nil or ui.scrollLeft == nil or ui.scrollRight == nil then
		return
	end
	local touch = UIState.get("inputMode") == "Touch"
	local position = scroller.CanvasPosition.X
	local maxScroll = scroller.AbsoluteCanvasSize.X - scroller.AbsoluteWindowSize.X
	ui.scrollLeft.Visible = not touch and position > 1
	ui.scrollRight.Visible = not touch and maxScroll > 1 and position < maxScroll - 1
end

local function updateFit()
	if ui == nil or ui.fit == nil or ui.canvas == nil or ui.panelW <= 0 or ui.panelH <= 0 then
		return
	end
	local scale = ui.scale and ui.scale.Scale or 1
	if scale <= 0 then
		scale = 1
	end
	local size = ui.canvas.AbsoluteSize
	local w, h = size.X / scale, size.Y / scale
	if w <= 0 or h <= 0 then
		return
	end
	ui.fit.Scale = Controller._fit(w, h, ui.panelW, ui.panelH)
end
Controller._updateFit = updateFit

-- ── 스크롤 ─────────────────────────────────────────────────────────
-- 카드 i 의 왼쪽(캔버스 dp) = 왼쪽 패딩 + i × (카드 폭 + 간격). 레이아웃이 한 프레임 늦어도 계산이 같다.
function Controller._scrollTarget(index, count, cardW, gap, padL, padR, viewW)
	local total = padL + count * cardW + math.max(0, count - 1) * gap + padR
	local left = padL + index * (cardW + gap)
	local target = left + cardW / 2 - viewW / 2
	return math.clamp(target, 0, math.max(0, total - viewW))
end

-- mode: "open" = 처음 위치에서 끌어온다, "move" = 지금 위치에서 끌어온다, "instant" = 바로 옮긴다
local function scrollTo(tier, mode)
	local scroller = ui.scroller
	if scroller == nil then
		return
	end
	local order = {}
	for t in pairs(cards) do
		order[#order + 1] = t
	end
	table.sort(order)
	local index = table.find(order, tier)
	if index == nil then
		return
	end
	local list = scroller:FindFirstChildOfClass("UIListLayout")
	local pad = scroller:FindFirstChildOfClass("UIPadding")
	local gap = list and list.Padding.Offset or 12
	local padL = pad and pad.PaddingLeft.Offset or 8
	local padR = pad and pad.PaddingRight.Offset or 8
	local cardW = cards[tier].frame.Size.X.Offset
	local viewW = scroller.Size.X.Offset
	local target = Controller._scrollTarget(index - 1, #order, cardW, gap, padL, padR, viewW)
	if scrollTween ~= nil then
		scrollTween:Cancel()
		scrollTween = nil
	end
	local d = deps()
	if mode == "instant" or not animate() or (d and d.noSchedule) then
		scroller.CanvasPosition = Vector2.new(target, 0)
		return
	end
	-- AutomaticCanvasSize 는 레이아웃이 끝나야 커진다. 한 프레임 뒤에 시작한다.
	task.defer(function()
		task.wait()
		if ui == nil or scroller.Parent == nil then
			return
		end
		if mode == "open" then
			scroller.CanvasPosition = Vector2.new(0, 0)
		end
		scrollTween = TweenService:Create(scroller, TweenInfo.new(SCROLL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CanvasPosition = Vector2.new(target, 0) })
		scrollTween:Play()
	end)
end

-- ── 그리기 한 번 ───────────────────────────────────────────────────
local function currentObjectiveGuide()
	local lib = L()
	local steps = lib.Config.getObjectives()
	local index = attrNumber(lib.Names.Attr.TutorialStep, 1)
	local step = steps[index]
	if step ~= nil then
		return step.guide
	end
	return nil
end

-- 탭 하나를 그린다. highlight: 가운데로 끌어올 단계(nil 이면 Next 카드, false 면 스크롤하지 않는다)
local function renderTab(tabId, highlight)
	local tab = tabById(tabId)
	if tab == nil or ui == nil then
		return
	end
	if cardsTab ~= tabId then
		for tier, card in pairs(cards) do
			removeCard(card)
			cards[tier] = nil
		end
		cardsTab = tabId
	end
	currentTab = tabId
	lastTab = tabId
	local list = syncCards(tab)
	paintTabs()
	paintHeader()
	paintHint(list, tab)
	if highlight ~= false then
		local target = highlight
		if target == nil or cards[target] == nil then
			target = nil
			for _, spec in ipairs(list) do
				if spec.state == "Next" or spec.state == "NextShort" then
					target = spec.tier
				end
			end
			if target == nil then
				for _, spec in ipairs(list) do
					if spec.state == "Equipped" then
						target = spec.tier
					end
				end
			end
		end
		if target ~= nil then
			scrollTo(target, "open")
		end
	end
	paintScrollButtons()
end
Controller._renderTab = renderTab

local function isOpen()
	return UIState.get("modal") == "Shop"
end

local function refresh()
	if ui == nil or currentTab == nil then
		return
	end
	renderTab(currentTab, false)
end
Controller._refresh = refresh

local function scheduleRefresh()
	local d = deps()
	if d and d.noSchedule then
		return
	end
	if refreshQueued then
		return
	end
	refreshQueued = true
	task.defer(function()
		refreshQueued = false
		if isOpen() then
			refresh()
		end
	end)
end

-- 열렸다: 탭과 강조 카드를 정한다.
local function applyOpen(opts)
	if ui == nil then
		return
	end
	local lib = L()
	local info = {}
	for _, tab in ipairs(tabs()) do
		local source = lib.Config[tab.configKey]
		local list = Controller._visibleCards(source, {
			current = currentTier(tab),
			coins = coinsNow(),
			configMaxZone = lib.Config.getMaxZone(),
			maxZone = attrNumber(lib.Names.Attr.MaxZone, 1),
		})
		local affordable = false
		for _, spec in ipairs(list) do
			if spec.state == "Next" then
				affordable = true
			end
		end
		info[#info + 1] = { id = tab.id, hasAffordableNext = affordable }
	end
	local tabId, highlight = Controller._pickTab({
		opts = opts,
		guide = currentObjectiveGuide(),
		tabsInfo = info,
		lastTab = lastTab,
	})
	renderTab(tabId, highlight)
	updateFit()
end
Controller._applyOpen = applyOpen

function Controller.open(opts)
	if ui == nil then
		return false
	end
	if isOpen() then
		applyOpen(opts)
		return true
	end
	openOpts = opts
	local modal = peer("ModalManager")
	if modal ~= nil and type(modal.open) == "function" then
		modal.open("Shop")
	end
	if not isOpen() then
		openOpts = nil
		return false
	end
	return true
end

local function onModalChanged(new, old)
	if new == "Shop" then
		coinOverride = nil -- 열 때도 버린다: 닫힌 뒤에 처리된 구매 응답이 만든 값이 다시 연 화면에 남지 않게(VFB-3)
		local opts = openOpts
		openOpts = nil
		applyOpen(opts)
	elseif old == "Shop" then
		coinOverride = nil -- 닫으면 응답이 알려 준 남은 코인(임시 표시값)을 버린다. 닫힌 사이 속성이 같은 값으로 돌아와도 옛 값이 남지 않게(VT17-6)
		if scrollTween ~= nil then
			scrollTween:Cancel()
			scrollTween = nil
		end
	end
end
Controller._onModalChanged = onModalChanged

-- ── 구매 ───────────────────────────────────────────────────────────
local function toast(kind, key, params)
	local target = peer("ToastController")
	if target ~= nil and type(target.show) == "function" then
		local ok, err = pcall(target.show, kind, key, params)
		if not ok then
			warn("[SMT][Shop] 토스트 오류 " .. tostring(err))
		end
	end
end

local function playStamp(tier)
	local card = cards[tier]
	if card == nil then
		return
	end
	local face = card.frame:FindFirstChild("Face")
	local stamp = face and face:FindFirstChild("Stamp")
	if stamp == nil then
		return
	end
	card.stamping = true
	stamp.Text = str("shop.bought")
	stamp.Visible = true
	if animate() then
		local scale = stamp:FindFirstChild("Pop")
		if scale == nil then
			scale = Instance.new("UIScale")
			scale.Name = "Pop"
			scale.Parent = stamp
		end
		scale.Scale = STAMP_SCALE_FROM
		TweenService:Create(scale, TweenInfo.new(STAMP_SECONDS, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		local flash = Instance.new("Frame")
		flash.Name = "Flash"
		flash.Size = UDim2.fromScale(1, 1)
		flash.BackgroundColor3 = L().Theme.Colors.White
		flash.BackgroundTransparency = 0.2
		flash.BorderSizePixel = 0
		flash.Active = false
		flash.ZIndex = 5
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, L().Theme.Shape.CardCorner)
		corner.Parent = flash
		flash.Parent = card.frame
		local tween = TweenService:Create(flash, TweenInfo.new(FLASH_SECONDS), { BackgroundTransparency = 1 })
		tween.Completed:Connect(function()
			flash:Destroy()
		end)
		tween:Play()
	end
	local d = deps()
	if d and d.noSchedule then
		return
	end
	task.delay(STAMP_SHOW_SECONDS, function()
		card.stamping = false
		if stamp.Parent ~= nil then
			stamp.Visible = false
		end
	end)
end

local function shake(card)
	if not animate() or card == nil then
		return
	end
	local buy = path(card.frame, "Face", "Action", "BuyButton")
	if buy == nil then
		return
	end
	local S = L().Theme.Motion.Shake
	local home = buy.Position
	task.spawn(function()
		for i = 1, S.Steps do
			if buy.Parent == nil then
				return
			end
			local sign = if i % 2 == 1 then 1 else -1
			buy.Position = UDim2.new(home.X.Scale, home.X.Offset + sign * S.Amplitude, home.Y.Scale, home.Y.Offset)
			task.wait(S.StepTime)
		end
		if buy.Parent ~= nil then
			buy.Position = home
		end
	end)
end

local function itemName(tab, tier)
	return str(tab.nameKey .. tier)
end

local function handleReply(tab, tier, reply, coinsBefore, coinsAttrBefore)
	local lib = L()
	local result = Controller._normalizeReply(reply)
	local card = if currentTab == tab.id then cards[tier] else nil -- 응답을 기다리는 동안 탭을 바꿨으면 지금 보이는 카드는 다른 탭의 것이다(흔들기 없음, VT17-4)
	if result.ok then
		lastOk[tab.kind] = math.max(lastOk[tab.kind] or 0, result.tier or tier)
		if result.coins ~= nil then
			-- 코인 속성이 아직 '보낼 때의 원값'일 때만 응답의 남은 코인을 잠깐 보여 준다. 이미 달라졌으면 속성이 응답과 같거나
			-- 더 새 값(목표 보상 포함)이라 만들지 않고 남아 있던 값도 지운다(H-01, W4-57·W4-77)
			local attr = attrNumber(lib.Names.Attr.Coins, 0)
			coinOverride = if attr == coinsAttrBefore then { value = result.coins, base = attr, tierAttr = lib.Names.Attr[tab.attr], tier = result.tier or tier } else nil
		end
		theSfx().play("ui_buy")
		toast("success", "toast.buy_ok", { name = itemName(tab, tier) })
		return "ok"
	end
	local code = result.code
	local names = lib.Names.Code
	if code == names.NoCoins then
		local price = lib.Config[tab.configKey][tier].priceCoins
		local need = math.max(1, price - coinsBefore)
		theSfx().play("ui_deny")
		shake(card)
		toast("warn", "toast.not_enough_coins", { need = lib.Format.coins(need) })
	elseif code == names.Order then
		lastOk[tab.kind] = nil -- UI 가 서버보다 앞서 있었다: 속성으로 다시 계산한다
	elseif code == names.Owned then
		lastOk[tab.kind] = math.max(lastOk[tab.kind] or 0, tier) -- 서버가 이미 이 단계 이상이다
	elseif code == names.Locked then
		local zone = lib.Config[tab.configKey][tier].unlockZone
		toast("warn", "shop.state.locked_zone", { zone = str("zone." .. zone) })
	elseif code == names.Busy then
		toast("warn", "toast.busy")
	else
		toast("error", "toast.buy_fail")
	end
	return code
end

-- 구매 단추를 눌렀다. 정직한 UI 는 현재 + 1 단계만 보낸다.
function Controller._requestBuy(tabId, tier)
	if ui == nil or not isOpen() then
		return nil, "closed"
	end
	local tab = tabById(tabId)
	if tab == nil then
		return nil, "tab"
	end
	local kind, plannedTier = Controller._buyPlan(tabId, tier, currentTier(tab), pending ~= nil, clock(), lastReplyAt, BUY_GAP_SECONDS)
	if kind == nil then
		return nil, plannedTier
	end
	pending = { tab = tabId, tier = plannedTier }
	local coinsBefore = coinsNow()
	local coinsAttrBefore = attrNumber(L().Names.Attr.Coins, 0) -- 보낼 때의 코인 속성 원값(W4-77). 덮어쓰기 비교에만 쓴다(coinsBefore 는 덮어쓰기 값일 수 있어 부족액 토스트에만 쓴다)
	-- 구매 대기 표시(단추 잠금 그림)가 오류를 내도 보내기와 pending 풀기는 그대로 이어진다(VT17-5)
	local okWait, errWait = pcall(refresh)
	if not okWait then
		warn("[SMT][Shop] 구매 대기 표시 오류 " .. tostring(errWait))
	end
	local ok, reply = pcall(function()
		return theNet().invoke("ShopBuy", kind, plannedTier)
	end)
	if not ok then
		reply = nil
	end
	pending = nil
	lastReplyAt = clock()
	local okReply, outcome = pcall(handleReply, tab, plannedTier, reply, coinsBefore, coinsAttrBefore)
	if not okReply then
		warn("[SMT][Shop] 응답 처리 오류 " .. tostring(outcome))
		outcome = nil
	end
	if ui ~= nil and isOpen() then
		local okAfter, errAfter = pcall(function()
			refresh()
			-- 스탬프와 새 Next 카드 스크롤은 보낸 탭을 아직 보고 있을 때만 한다(탭을 바꿨으면 토스트·소리만, VT17-4)
			if outcome == "ok" and currentTab == tabId then
				playStamp(plannedTier)
				-- 새 Next 카드를 가운데로(UI 스펙 5.7.6)
				local nextTier = nil
				for t, card in pairs(cards) do
					if card.spec.state == "Next" or card.spec.state == "NextShort" then
						nextTier = t
					end
				end
				if nextTier ~= nil then
					scrollTo(nextTier, "move")
				end
			end
		end)
		if not okAfter then
			warn("[SMT][Shop] 구매 뒤 표시 오류 " .. tostring(errAfter))
		end
	end
	return outcome
end

-- 탭 단추
function Controller._selectTab(tabId)
	if ui == nil or tabById(tabId) == nil or tabId == currentTab then
		return
	end
	renderTab(tabId, nil)
end

-- ── 패드 A: 선택한 카드의 구매 ──────────────────────────────────────
local function cardOf(object)
	local node = object
	while node ~= nil do
		if node.Parent == ui.scroller then
			return node
		end
		node = node.Parent
	end
	return nil
end

local function onPadButton(input)
	if input.KeyCode ~= Enum.KeyCode.ButtonA or not isOpen() or ui == nil then
		return
	end
	local selected = nil
	pcall(function()
		selected = GuiService.SelectedObject
	end)
	if selected == nil then
		return
	end
	local frame = cardOf(selected)
	if frame == nil then
		return
	end
	for tier, card in pairs(cards) do
		if card.frame == frame and (card.spec.state == "Next" or card.spec.state == "NextShort") then
			task.spawn(Controller._requestBuy, currentTab, tier)
		end
	end
end

-- ── 화면 찾기와 글자 채우기 ──────────────────────────────────────────
local function fillStatic()
	if ui == nil then
		return
	end
	local Strings = L().Strings
	local lang = locale()
	for _, inst in ipairs(ui.gui:GetDescendants()) do
		if inst:IsA("TextLabel") or inst:IsA("TextButton") then
			local key = inst:GetAttribute("StringKey")
			-- 자리표시가 있는 키(shop.tier, shop.one_hit)는 카드를 그리는 쪽이 인자와 함께 채운다
			if type(key) == "string" and key ~= "" and key ~= "shop.tier" and key ~= "shop.one_hit" then
				inst.Text = Strings.get(key, nil, lang)
			end
		end
	end
	for id, label in pairs(ui.tabLabels) do
		local tab = tabById(id)
		if tab ~= nil then
			label.Text = Strings.get(tab.labelKey, nil, lang)
		end
	end
end

local function makeSelectionImage()
	local frame = Instance.new("Frame")
	frame.Name = "SelectionBox"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.new(1, SELECT_OUTSET_DP * 2, 1, SELECT_OUTSET_DP * 2)
	frame.Position = UDim2.new(0, -SELECT_OUTSET_DP, 0, -SELECT_OUTSET_DP)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, L().Theme.Shape.CardCorner + SELECT_OUTSET_DP)
	corner.Parent = frame
	local stroke = Instance.new("UIStroke")
	stroke.Color = L().Theme.Colors.Gold
	stroke.Thickness = SELECT_STROKE_DP
	stroke.Parent = frame
	return frame
end

-- 화면 참조를 잡는다(Start 가 부른다. 시험은 사본 PlayerGui 로 부른다).
function Controller._bind(playerGui)
	local gui = playerGui:FindFirstChild("Shop") or playerGui:WaitForChild("Shop", WAIT_GUI_SECONDS)
	if gui == nil then
		warn("[SMT][Shop] Shop 화면을 찾지 못했다")
		return false
	end
	local canvas = gui:FindFirstChild("Canvas")
	local panel = path(canvas, "Panel")
	local face = path(panel, "Face")
	local scroller = path(face, "CardScroller")
	if canvas == nil or panel == nil or face == nil or scroller == nil or path(face, "TabRail") == nil or path(gui, "Templates", "ItemCard") == nil then
		warn("[SMT][Shop] Shop 화면 요소가 모자란다")
		return false
	end
	selectionImage = makeSelectionImage()
	ui = {
		gui = gui,
		canvas = canvas,
		scale = canvas:FindFirstChild("Scale"),
		panel = panel,
		fit = panel:FindFirstChild("Fit"),
		panelW = panel.Size.X.Offset, -- 패널 크기는 트리(Panel.Size)에서 읽는다(코드에 치수를 쓰지 않는다)
		panelH = panel.Size.Y.Offset,
		tabRail = path(face, "TabRail"),
		scroller = scroller,
		hintLine = path(face, "HintLine"),
		coinAmount = path(face, "Header", "CoinMini", "Face", "Amount"),
		scrollLeft = path(face, "ScrollLeft"),
		scrollRight = path(face, "ScrollRight"),
		tabButtons = {},
		tabLabels = {},
	}
	ensureTabButtons()
	fillStatic()
	-- 스크롤 단추
	if ui.scrollLeft ~= nil and ui.scrollRight ~= nil then
		local step = function(direction)
			local list = scroller:FindFirstChildOfClass("UIListLayout")
			local template = path(gui, "Templates", "ItemCard")
			local move = (template and template.Size.X.Offset or 156) + (list and list.Padding.Offset or 12)
			local x = math.max(0, scroller.CanvasPosition.X + direction * move)
			if animate() then
				TweenService:Create(scroller, TweenInfo.new(SCROLL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CanvasPosition = Vector2.new(x, 0) }):Play()
			else
				scroller.CanvasPosition = Vector2.new(x, 0)
			end
		end
		table.insert(
			connections,
			ui.scrollLeft.Activated:Connect(function()
				step(-1)
			end)
		)
		table.insert(
			connections,
			ui.scrollRight.Activated:Connect(function()
				step(1)
			end)
		)
	end
	table.insert(connections, scroller:GetPropertyChangedSignal("CanvasPosition"):Connect(paintScrollButtons))
	table.insert(connections, scroller:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(paintScrollButtons))
	table.insert(connections, scroller:GetPropertyChangedSignal("AbsoluteWindowSize"):Connect(paintScrollButtons))
	table.insert(connections, canvas:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateFit))
	if ui.scale ~= nil then
		table.insert(connections, ui.scale:GetPropertyChangedSignal("Scale"):Connect(updateFit))
	end
	updateFit()
	return true
end

Controller._fillStatic = fillStatic

function Controller._ui()
	return ui
end

function Controller._cards()
	return cards
end

function Controller._viewportCount()
	return viewportCount
end

function Controller._reset()
	for tier, card in pairs(cards) do
		pcall(removeCard, card)
		cards[tier] = nil
	end
	ui = nil
	libs = nil
	cardsTab, currentTab, lastTab, pending = nil, nil, nil, nil
	table.clear(lastOk)
	lastReplyAt = -math.huge
	coinOverride = nil
	openOpts = nil
	viewportCount = 0
end

-- ── 수명 주기 ──────────────────────────────────────────────────────
function Controller.Init()
	-- 효과음 한 키만 등록한다(나머지는 T16 이 등록한 것을 재생만 한다). 남의 컨트롤러를 부르지 않는다.
	theSfx().register("ui_buy", BUY_SFX_ID, { volume = 0.5, pitch = 1.7 })
end

function Controller.Start()
	local lib = L()
	local playerGui = thePlayerGui()
	if not Controller._bind(playerGui) then
		return
	end
	local player = thePlayer()
	local A = lib.Names.Attr
	-- 속성은 첫 값을 직접 읽은 뒤(그릴 때 읽는다) 변경 신호를 잇는다
	for _, name in ipairs({ A.Coins, A.PickaxeTier, A.BagTier, A.MaxZone, A.TutorialStep }) do
		table.insert(
			connections,
			player:GetAttributeChangedSignal(name):Connect(function()
				scheduleRefresh()
			end)
		)
	end
	table.insert(connections, UIState.changed("modal"):Connect(onModalChanged))
	table.insert(
		connections,
		UIState.changed("locale"):Connect(function()
			fillStatic()
			if isOpen() then
				refresh()
			end
		end)
	)
	table.insert(
		connections,
		UIState.changed("lowFx"):Connect(function()
			if isOpen() then
				refresh()
			end
		end)
	)
	table.insert(
		connections,
		UIState.changed("inputMode"):Connect(function()
			paintScrollButtons()
		end)
	)
	table.insert(connections, UserInputService.InputBegan:Connect(onPadButton))
	if isOpen() then
		applyOpen(nil)
	end
end

return Controller
