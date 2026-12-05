--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.GuideController  [T16]
-- 길 안내(UI 스펙 5.5.2, 결정 W3-35): 목표 위의 핀 World_GuidePin, 멀리서 보이는 비콘 World_GuideBeacon(Workspace.ClientFx 안의 파트), 화면 밖일 때의 가장자리 화살표 HudFx.EdgeArrow.
--   안내 대상은 한 번에 하나다. 우선순위: 가방 가득이면 상인(bag_full) > setOverride 로 덮은 것(숫자가 클수록 먼저) > 서버의 GuideKind·GuideTarget(튜토리얼).
--   UIState.guideOn 이 false 면 튜토리얼 안내(서버 값과 setOverride)를 끈다. 가방이 가득일 때의 상인 안내는 채굴이 막힌 상황이라 켜 둔다(UI 스펙 5.5.2).
--   상대가 14스터드(Config.Play.Ui.guideNearHide) 안이면 비콘·화살표를 숨기고, 핀도 숨긴다. 단 대상이 상인이고 BagKg > 0 이면 14 안에서도 핀이 남고(W4-54), 상인 사거리(12스터드) 안에서는 문구가 guide.sell_here 로 바뀐다.
--   GuideKind 가 shop 이면 핀 없이 HudController.setShopBadgeForced(true)로 상점 버튼 배지를 강제로 켠다. 갱신은 FxStepper(30Hz) 한 곳이고 안내 대상이 없으면 등록을 뺀다.
-- 로컬 파트(비콘·핀 닻)는 Anchored, CanCollide·CanTouch·CanQuery = false, Massless = true 로 부모 지정 전에 만든다. 난수는 쓰지 않는다. 표시만 한다.
-- 공개: setOverride(source, kind?, target?, priority). 'P1 상인 방향 힌트'(가득이 아닌 적재율 60% 이상의 작은 화살표)는 이번에 넣지 않는다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")

local Controller = { Name = "GuideController", Order = 52 }
-- 시험용 이음매(Edit 자체 점검만 쓴다): names, config, strings, format, theme, iconKit, uiState, player, playerGui, peers, now, merchant, fxRoot
Controller._deps = nil

-- 화면 연출 상수(UI 스펙 5.5.2). Config.Play.Ui 에 없는 값만 여기 둔다.
local BAG_FULL_PRIORITY = 1000 -- bag_full 안내가 이긴다
local TUTORIAL_PRIORITY = 10
local BEACON_HEIGHT, BEACON_DIAMETER = 70, 4
local BEACON_ALPHA_MIN, BEACON_ALPHA_MAX, BEACON_PERIOD = 0.55, 0.70, 1.2
local BEACON_STATIC_ALPHA = 0.65 -- LowFx
local PIN_W, PIN_H, PIN_ICON = 120, 72, 36 -- 핀: 이름 칩 20 + 거리 14 + 핀 아이콘 36
local PIN_BOB, PIN_BOB_PERIOD = 6, 0.8 -- 위아래 ±6dp, 0.8초 Sine
local PIN_LIFT = 3 -- 목표 위로 띄우는 스터드(상인 이외)
local ARROW_SIZE = 44
local ARROW_RECT = { l = 24, t = 122, rTouch = 90, rPc = 96, bTouch = 150, bPc = 100 } -- 4.1 EdgeArrow 허용 영역
local UPDATE_FALLBACK_SECONDS = 1 / 30
local KIND_COLOR = { merchant = "Gold", node = "White", point = "Orange", portal = "Sky" }
local BEACON_KINDS = { merchant = true, point = true, portal = true }

local M = {}
local E = {}
local S = { ready = false, overrides = {}, kind = "none", conns = {} }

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
	M.IconKit = dep("iconKit", function()
		return require(ReplicatedStorage.Shared.UI.IconKit)
	end)
	M.UIState = dep("uiState", function()
		return require(script.Parent.Parent.Core.UIState)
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

-- ── 순수 계산(Edit 자체 점검이 직접 부른다) ───────────────────
-- 안내 대상을 고른다. i = { guideOn, bagFull, merchantPos?, serverKind?, serverTarget?, overrides = { {source, kind, target?, priority} } }
-- 돌려주는 값: { source, kind, target?, priority } 또는 nil. kind 가 shop 이면 target 은 nil(핀 없음).
function Controller._select(i)
	local best = nil
	local function consider(c)
		if best == nil or c.priority > best.priority then
			best = c
		end
	end
	if i.bagFull and i.merchantPos ~= nil then
		consider({ source = "bag_full", kind = "merchant", target = i.merchantPos, priority = BAG_FULL_PRIORITY })
	end
	if i.guideOn then
		for _, o in ipairs(i.overrides or {}) do
			local target = o.target
			if o.kind == "merchant" and target == nil then
				target = i.merchantPos
			end
			if o.kind == "shop" or target ~= nil then
				consider({ source = "override:" .. o.source, kind = o.kind, target = if o.kind == "shop" then nil else target, priority = o.priority })
			end
		end
		local kind = i.serverKind
		if kind == "shop" then
			consider({ source = "tutorial", kind = "shop", target = nil, priority = TUTORIAL_PRIORITY })
		elseif kind == "merchant" then
			local target = i.merchantPos or i.serverTarget
			if target ~= nil then
				consider({ source = "tutorial", kind = "merchant", target = target, priority = TUTORIAL_PRIORITY })
			end
		elseif kind == "node" or kind == "point" or kind == "portal" then
			local target = i.serverTarget
			if target ~= nil and target.Magnitude > 1e-3 then
				consider({ source = "tutorial", kind = kind, target = target, priority = TUTORIAL_PRIORITY })
			end
		end
	end
	return best
end

-- 어느 층을 보일지. sel = _select 결과, d = 플레이어와 대상 사이 거리(스터드, 모르면 nil), cfg = { guideNearHide, sellRange }
function Controller._visuals(sel, d, cfg, bagKg)
	if sel == nil or sel.target == nil then
		return { pin = false, beacon = false, arrow = false, sellHere = false }
	end
	local near = d ~= nil and d <= cfg.guideNearHide
	local sellHere = sel.kind == "merchant" and d ~= nil and d <= cfg.sellRange and (bagKg or 0) > 0
	return {
		pin = (not near) or (sel.kind == "merchant" and (bagKg or 0) > 0), -- 상인이 대상이고 가방에 광석이 있으면 14 안에서도 핀을 남긴다(W4-54)
		beacon = BEACON_KINDS[sel.kind] == true and not near,
		arrow = not near,
		sellHere = sellHere,
	}
end

-- 핀 이름 칩의 문구 키(없으면 nil). band = 현재 목표 단계의 guide.band
function Controller._labelKey(kind, band, sellHere)
	if kind == "merchant" then
		return if sellHere then "guide.sell_here" else "guide.merchant"
	elseif kind == "node" then
		return if band == "Deep" then "guide.deep" else "guide.first_rock"
	elseif kind == "portal" then
		return "guide.portal"
	end
	return nil
end

-- 가장자리 화살표(UI 스펙 5.5.2 의사코드). v = WorldToScreenPoint 결과(X, Y 는 위 여백을 뺀 GUI 픽셀이라 canvasAbs 와 기준이 같다(G-02), Z 깊이), canvasAbs = 캔버스 AbsolutePosition, s = 배율, rect = 허용 영역(캔버스 dp)
-- 돌려주는 값: (위치 Vector2, 각도 deg) 또는 nil(화면 안이라 숨김)
function Controller._edgeArrow(v, canvasAbs, s, rect)
	local p = (Vector2.new(v.X, v.Y) - canvasAbs) / s
	local c = Vector2.new((rect.l + rect.r) / 2, (rect.t + rect.b) / 2)
	if v.Z < 0 then
		p = c - (p - c) -- 카메라 뒤면 방향을 뒤집는다
	end
	local inside = p.X > rect.l and p.X < rect.r and p.Y > rect.t and p.Y < rect.b
	if inside and v.Z > 0 then
		return nil
	end
	local d = p - c
	if d.Magnitude < 1 then
		d = Vector2.new(0, 1) -- 정확히 뒤쪽이면 아래로
	end
	local k = math.min((rect.r - rect.l) / 2 / math.max(math.abs(d.X), 1e-3), (rect.b - rect.t) / 2 / math.max(math.abs(d.Y), 1e-3))
	return c + d * k, math.deg(math.atan2(d.Y, d.X)) + 90
end

function Controller._beaconAlpha(t, low)
	if low then
		return BEACON_STATIC_ALPHA
	end
	local mid, amp = (BEACON_ALPHA_MIN + BEACON_ALPHA_MAX) / 2, (BEACON_ALPHA_MAX - BEACON_ALPHA_MIN) / 2
	return mid + amp * math.sin(t / BEACON_PERIOD * 2 * math.pi)
end

-- 클라이언트가 만드는 파트: 물리 플래그를 모두 부모 지정 전에 정한다(결정 2.3의 10, 조건 T16-4)
function Controller._newFxPart(name, parent)
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Massless = true
	part.CastShadow = false
	part.Parent = parent
	return part
end

-- ── 상태 읽기 ───────────────────────────────────────────────
local function attr(name)
	return S.player:GetAttribute(name)
end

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

local function merchantInfo()
	local model = findMerchant()
	if model == nil then
		return nil
	end
	local box, size = model:GetBoundingBox()
	return { pivot = model:GetPivot().Position, top = Vector3.new(box.Position.X, box.Position.Y + size.Y / 2, box.Position.Z) }
end

local function rootPosition()
	local character = S.player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	return if root ~= nil then root.Position else nil
end

local function currentBand()
	local ok, band = pcall(function()
		local step = attr(M.Names.Attr.TutorialStep)
		local list = M.Config.getObjectives()
		local entry = if type(step) == "number" then list[step] else nil
		return if entry ~= nil and entry.guide ~= nil then entry.guide.band else nil
	end)
	return if ok then band else nil
end

local function ensureFxFolder()
	local d = Controller._deps
	if d ~= nil and d.fxRoot ~= nil then
		return d.fxRoot
	end
	local folder = workspace:FindFirstChild("ClientFx")
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = "ClientFx"
		folder.Parent = workspace
	end
	return folder
end

-- ── 그리기 ─────────────────────────────────────────────────
local function plate(parent, name, face, size)
	local Theme = M.Theme
	local C = Theme.Colors
	local base = Instance.new("Frame")
	base.Name = name
	base.Size = size
	base.BackgroundColor3 = C[face .. "Deep"]
	base.BorderSizePixel = 0
	local baseCorner = Instance.new("UICorner")
	baseCorner.Name = "Corner"
	baseCorner.CornerRadius = UDim.new(0, Theme.Shape.ChipCorner)
	baseCorner.Parent = base
	local stroke = Instance.new("UIStroke")
	stroke.Name = "Stroke"
	stroke.Color = C.Ink
	stroke.Thickness = Theme.Shape.ChipStroke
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
	faceCorner.CornerRadius = UDim.new(0, Theme.Shape.ChipCorner)
	faceCorner.Parent = faceFrame
	faceFrame.Parent = base
	base.Parent = parent
	return base, faceFrame
end

local function textLabel(parent, name, font, size, color, position, boxSize)
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.FontFace = font
	l.TextSize = size
	l.TextColor3 = color
	l.TextXAlignment = Enum.TextXAlignment.Center
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.AutoLocalize = false
	l.Text = "" -- 글자는 step 이 채운다(비워 두지 않으면 엔진 기본 글자 'Label' 이 보인다)
	l.Position = position
	l.Size = boxSize
	l.Parent = parent
	return l
end

-- PlayerGui 직속 World_GuidePin 을 한 번 만든다. SizeOffset(0, 0.5)로 아래 가장자리(핀 끝)가 닻 위치에 오게 한다.
local function ensurePin()
	if E.pin ~= nil and E.pin.Parent ~= nil then
		return
	end
	S.pinKey, S.pinMeters = nil, nil -- 새로 만든 핀은 글자가 비어 있으니 다음 step 이 이름과 거리를 다시 채운다
	local Theme = M.Theme
	local gui = Instance.new("BillboardGui")
	gui.Name = "World_GuidePin"
	gui.ResetOnSpawn = false -- 리스폰 때 PlayerGui 가 비워져도 남는다
	gui.Size = UDim2.fromOffset(PIN_W, PIN_H)
	gui.SizeOffset = Vector2.new(0, 0.5)
	gui.AlwaysOnTop = true
	gui.Active = false
	gui.LightInfluence = 0
	gui.MaxDistance = math.huge
	gui.Enabled = false
	local scaleObj = Instance.new("UIScale")
	scaleObj.Name = "Scale"
	scaleObj.Parent = gui
	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.AnchorPoint = Vector2.new(0.5, 1)
	root.Position = UDim2.fromScale(0.5, 1)
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = gui
	local chip, face = plate(root, "Chip", "Navy", UDim2.fromOffset(PIN_W - 24, 20))
	chip.AnchorPoint = Vector2.new(0.5, 0)
	chip.Position = UDim2.new(0.5, 0, 0, 0)
	local name = textLabel(face, "Name", Theme.Font.Bold, Theme.Type.Caption.Size, Theme.Colors.White, UDim2.fromScale(0, 0), UDim2.fromScale(1, 1))
	local dist = textLabel(root, "Dist", Theme.Font.Body, Theme.Type.Caption.Size, Theme.Colors.White, UDim2.fromOffset(0, 22), UDim2.new(1, 0, 0, 14))
	local distStroke = Instance.new("UIStroke")
	distStroke.Name = "TextStroke"
	distStroke.Color = Theme.Colors.Ink
	distStroke.Thickness = Theme.Shape.TextStroke
	distStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	distStroke.Parent = dist
	E.pin, E.pinRoot, E.pinChip, E.pinName, E.pinDist = gui, root, chip, name, dist
	gui.Parent = S.playerGui
end

local function setPinIcon(kind)
	if E.pinIconKind == kind and E.pinIcon ~= nil and E.pinIcon.Parent ~= nil then
		return
	end
	if E.pinIcon ~= nil then
		E.pinIcon:Destroy()
	end
	local color = M.Theme.Colors[KIND_COLOR[kind] or "Gold"]
	local icon = M.IconKit.build("Pin", PIN_ICON, color)
	icon.AnchorPoint = Vector2.new(0.5, 1)
	icon.Position = UDim2.new(0.5, 0, 1, 0)
	icon.Rotation = 180 -- 뾰족한 쪽이 아래(대상)를 가리킨다
	icon.Parent = E.pinRoot
	E.pinIcon, E.pinIconKind = icon, kind
end

local function ensureParts()
	if E.anchor ~= nil and E.anchor.Parent ~= nil then
		return
	end
	local folder = ensureFxFolder()
	E.anchor = Controller._newFxPart("GuideAnchor", folder)
	E.anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	E.anchor.Transparency = 1
	E.beacon = Controller._newFxPart("World_GuideBeacon", folder)
	E.beacon.Shape = Enum.PartType.Cylinder
	E.beacon.Material = Enum.Material.Neon
	E.beacon.Size = Vector3.new(BEACON_HEIGHT, BEACON_DIAMETER, BEACON_DIAMETER)
	E.beacon.Transparency = 1
end

local function hideAll()
	if E.pin ~= nil then
		E.pin.Enabled = false
	end
	if E.beacon ~= nil then
		E.beacon.Transparency = 1
	end
	if E.arrow ~= nil then
		E.arrow.Visible = false
	end
end

-- 30Hz 갱신: 현재 대상에 맞춰 핀·비콘·화살표를 놓는다
local function step()
	local sel = S.selection
	if sel == nil or sel.target == nil then
		hideAll()
		return
	end
	local pos = rootPosition()
	local d = if pos ~= nil then (pos - sel.target).Magnitude else nil
	local ui = M.Config.Play.Ui
	local bagKg = attr(M.Names.Attr.BagKg)
	local vis = Controller._visuals(sel, d, { guideNearHide = ui.guideNearHide, sellRange = M.Config.Play.Sell.rangeStuds }, if type(bagKg) == "number" then bagKg else 0)
	local t = now()
	ensurePin()
	ensureParts()
	local anchorPos = sel.anchorPos or sel.target
	E.anchor.CFrame = CFrame.new(anchorPos)
	-- 핀
	E.pin.Adornee = E.anchor
	E.pin.Enabled = vis.pin
	if vis.pin then
		setPinIcon(sel.kind)
		local key = Controller._labelKey(sel.kind, S.band, vis.sellHere)
		E.pinChip.Visible = key ~= nil
		if key ~= nil and S.pinKey ~= key then
			S.pinKey = key
			E.pinName.Text = T(key)
		end
		if d ~= nil then
			local meters = string.gsub(M.Format.meters(d), "m$", "")
			if S.pinMeters ~= meters then
				S.pinMeters = meters
				E.pinDist.Text = T("guide.dist", { m = meters })
			end
		end
		local bob = if M.UIState.get("lowFx") == true then 0 else math.sin(t / PIN_BOB_PERIOD * 2 * math.pi) * PIN_BOB
		E.pinRoot.Position = UDim2.new(0.5, 0, 1, bob)
	end
	-- 비콘
	local low = M.UIState.get("lowFx") == true
	if vis.beacon then
		local base = sel.target
		E.beacon.Color = M.Theme.Colors[KIND_COLOR[sel.kind] or "Gold"]
		E.beacon.CFrame = CFrame.new(base + Vector3.new(0, BEACON_HEIGHT / 2 - 3, 0)) * CFrame.Angles(0, 0, math.rad(90))
		E.beacon.Transparency = Controller._beaconAlpha(t, low)
	else
		E.beacon.Transparency = 1
	end
	-- 가장자리 화살표(대상이 화면 밖이거나 카메라 뒤일 때만)
	if E.arrow ~= nil then
		local camera = workspace.CurrentCamera
		local show = false
		if vis.arrow and camera ~= nil and E.arrowCanvas ~= nil then
			local scaler = S.scaler
			local s = if scaler ~= nil then scaler.current() else 1
			local size = E.arrowCanvas.AbsoluteSize / s
			local touch = M.UIState.get("inputMode") == "Touch"
			local rect = {
				l = ARROW_RECT.l,
				t = ARROW_RECT.t,
				r = size.X - (if touch then ARROW_RECT.rTouch else ARROW_RECT.rPc),
				b = size.Y - (if touch then ARROW_RECT.bTouch else ARROW_RECT.bPc),
			}
			local v = camera:WorldToScreenPoint(anchorPos) -- 위 여백(GuiInset)을 뺀 GUI 좌표(G-02)
			local position, angle = Controller._edgeArrow(v, E.arrowCanvas.AbsolutePosition, s, rect)
			if position ~= nil then
				show = true
				E.arrow.Position = UDim2.fromOffset(position.X, position.Y)
				if E.arrowPin ~= nil then
					E.arrowPin.Rotation = angle
				end
				if E.arrowDist ~= nil and d ~= nil then
					E.arrowDist.Text = M.Format.meters(d)
				end
			end
		end
		E.arrow.Visible = show
	end
end

-- 대상이 바뀌었을 수 있는 모든 때에 부른다: 대상을 다시 고르고, 갱신 루프를 켜거나 끈다
local function refresh()
	if not S.ready then
		return
	end
	local A = M.Names.Attr
	local merchant = merchantInfo()
	local serverTarget = attr(A.GuideTarget)
	local guideOn = M.UIState.get("guideOn") ~= false
	local serverKind = attr(A.GuideKind)
	local sel = Controller._select({
		guideOn = guideOn,
		bagFull = attr(A.BagFull) == true,
		merchantPos = if merchant ~= nil then merchant.top else nil,
		serverKind = serverKind,
		serverTarget = if typeof(serverTarget) == "Vector3" then serverTarget else nil,
		overrides = S.overrideList(),
	})
	-- 핀은 상인 머리 위, 비콘은 상인 발 근처에 둔다. 다른 대상은 위로 조금 띄운다.
	if sel ~= nil and sel.target ~= nil then
		if sel.kind == "merchant" and merchant ~= nil then
			sel.anchorPos = merchant.top + Vector3.new(0, 1, 0)
			sel.target = merchant.pivot
		else
			sel.anchorPos = sel.target + Vector3.new(0, PIN_LIFT, 0)
		end
	end
	S.selection = sel
	S.band = currentBand()
	S.pinKey, S.pinMeters = nil, nil
	-- 상점 버튼 배지: GuideKind 가 shop 이고 길 안내가 켜져 있으면 강제로 켠다
	local hud = peer("HudController")
	if hud ~= nil and hud.setShopBadgeForced ~= nil then
		hud.setShopBadgeForced(guideOn and serverKind == "shop")
	end
	local fx = peer("FxStepper")
	if sel ~= nil and sel.target ~= nil then
		step()
		if fx ~= nil then
			fx.add("GuideUpdate", step)
		elseif not S.fallbackRunning then
			S.fallbackRunning = true
			task.spawn(function()
				while S.selection ~= nil and S.selection.target ~= nil do
					step()
					task.wait(UPDATE_FALLBACK_SECONDS)
				end
				S.fallbackRunning = false
			end)
		end
	else
		if fx ~= nil then
			fx.remove("GuideUpdate")
		end
		hideAll()
	end
end

function S.overrideList()
	local list = {}
	for source, o in pairs(S.overrides) do
		list[#list + 1] = { source = source, kind = o.kind, target = o.target, priority = o.priority }
	end
	table.sort(list, function(a, b)
		return a.priority > b.priority
	end)
	return list
end

-- 패키지·다른 컨트롤러가 안내를 덮어쓴다. 숫자가 클수록 먼저이고 kind 가 nil 이면 그 source 의 덮어쓰기를 푼다.
function Controller.setOverride(source, kind, target, priority)
	if type(source) ~= "string" then
		return
	end
	if kind == nil then
		S.overrides[source] = nil
	elseif type(kind) == "string" then
		S.overrides[source] = { kind = kind, target = if typeof(target) == "Vector3" then target else nil, priority = tonumber(priority) or 0 }
	end
	refresh()
end

function Controller.Init()
	loadModules()
end

function Controller.Start()
	local d = Controller._deps
	S.player = if d ~= nil and d.player ~= nil then d.player else Players.LocalPlayer
	S.playerGui = if d ~= nil and d.playerGui ~= nil then d.playerGui else S.player:WaitForChild("PlayerGui", 5)
	if S.playerGui == nil then
		warn("[SMT][Guide] PlayerGui 를 찾지 못했다")
		return
	end
	local hudFx = S.playerGui:FindFirstChild("HudFx") or S.playerGui:WaitForChild("HudFx", 5)
	E.arrowCanvas = if hudFx ~= nil then hudFx:FindFirstChild("Canvas") else nil
	E.arrow = if E.arrowCanvas ~= nil then E.arrowCanvas:FindFirstChild("EdgeArrow") else nil
	E.arrowPin = if E.arrow ~= nil then E.arrow:FindFirstChild("Pin") else nil
	E.arrowDist = if E.arrow ~= nil then E.arrow:FindFirstChild("DistLabel") else nil
	local scalerModule = dep("scaler", function()
		local ui = ReplicatedStorage:FindFirstChild("Shared") and ReplicatedStorage.Shared:FindFirstChild("UI")
		local module = ui and ui:FindFirstChild("UIScaler")
		if module == nil then
			return nil
		end
		local ok, value = pcall(require, module)
		return if ok then value else nil
	end)
	S.scaler = scalerModule
	S.ready = true
	local A = M.Names.Attr
	for _, name in ipairs({ A.GuideKind, A.GuideTarget, A.BagFull, A.TutorialStep }) do
		S.conns[#S.conns + 1] = S.player:GetAttributeChangedSignal(name):Connect(refresh)
	end
	S.conns[#S.conns + 1] = M.UIState.changed("guideOn"):Connect(refresh)
	S.conns[#S.conns + 1] = M.UIState.changed("locale"):Connect(refresh)
	S.conns[#S.conns + 1] = CollectionService:GetInstanceAddedSignal(M.Names.Tag.Merchant):Connect(function()
		task.defer(refresh)
	end)
	refresh()
end

return Controller
