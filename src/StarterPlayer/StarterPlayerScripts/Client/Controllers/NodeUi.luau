--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.NodeUi  [T15]
-- 노드 HP 바·이름 칩·'자리 부족' 칩(월드 GUI, UI 스펙 5.4). PlayerGui 직속 BillboardGui World_NodeHp 하나를 내 대상에 옮겨 붙인다(노드마다 만들지 않는다).
--   setTarget(nodeId?)       내 채굴 대상(MiningController 가 부른다). nil 이면 내린다: HP 가 가득이면 바로, 깎여 있으면 1.5초 뒤, 방금 깨진 노드(NodeBroken)는 0.15초 뒤(VT15-14).
--   isTooHeavy(nodeId)       '자리 부족' 칩을 보이는 노드인가(F1). 겨눴지만 가방에 안 들어가는 노드이거나 서버가 TooHeavy 로 끝낸 노드.
--   markTooHeavy(nodeId, on) 서버 MineState 사유 TooHeavy 를 받은 노드를 바로 표시한다(가방 속성이 바뀌면 풀린다)
-- 구조: World_NodeHp(BillboardGui, Size 120×44, AlwaysOnTop, MaxDistance 40) > Scale(UIScale, BillboardGui 바로 아래. 값은 UIScaler 몫이라 쓰지 않는다, VT15-2),
--   Root(Frame, 120×44 오프셋 크기·가운데 기준이라 배율이 가운데에서 커진다) > Pop(UIScale, 이름이 Scale 이 아니라 UIScaler 가 건드리지 않는다. PopIn·PopOut 만 쓴다),
--   NameChip(GradeDot + NameLabel), HpTrack(Trail + Fill + Flash), HeavyChip. 판 레시피는 결정 W3 2.3의 10(Base + Face, Theme 값만 쓴다).
-- 위치: 닻 파트(Workspace.ClientFx, 물리 모두 끔)를 노드 경계 상자 윗면 + 1.4 에 놓고 Adornee 로 쓴다. Model 을 직접 Adornee 로 쓸 때의 위치가
--   엔진마다 다를 수 있어서 위치를 우리가 정한다(T18 이 화면에서 확인한다). 다른 플레이어가 캐는 노드에는 붙이지 않는다(내 대상만).
-- HP 의 원본은 노드 속성 Hp 이고 MineHit 의 hpAfter 는 더 빨리 그리기 위한 값이다(유실돼도 속성 신호가 맞춘다).
-- 서버에는 아무것도 보내지 않는다. 시험용 이음매(Edit 자체 점검만 쓴다): NodeUi._deps = { names, config, theme, strings, net, player, playerGui, fxRoot, tweenService },
--   _build, _textWidth, _chipWidth

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)
local TargetSelector = require(script.Parent.TargetSelector)

local NodeUi = {}
NodeUi.Name = "NodeUi"
NodeUi.Order = 38
NodeUi._deps = nil

-- UI 스펙 5.4 의 치수와 시간. Config 에 없는 값이라 여기 지역 상수로 둔다.
local GUI_WIDTH = 120
local GUI_HEIGHT = 44
local MAX_DISTANCE = 40
local ABOVE_STUDS = 1.4 -- 노드 윗면 위 간격
local NAME_HEIGHT = 20
local TRACK_WIDTH = 96
local TRACK_HEIGHT = 12
local TRACK_Y = 28
local HEAVY_Y = 24
local DOT_SIZE = 10
local CHIP_PAD = 8
local CHIP_GAP = 4
local CHIP_MIN_WIDTH = 40
local LABEL_SIZE = 12
local WIDE_GLYPH = 1 -- 한글·한자 같은 넓은 글자의 폭(글자 크기 배)
local NARROW_GLYPH = 0.58 -- 영문·숫자 평균
local POPIN_SECONDS = 0.12
local LINGER_SECONDS = 1.5
local TRAIL_DELAY = 0.25
local FLASH_SECONDS = 0.08
local BREAK_FADE_SECONDS = 0.15
local ANCHOR_SIZE = Vector3.new(0.2, 0.2, 0.2)

local function dep(key, loader)
	local d = NodeUi._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function names()
	return dep("names", function()
		return require(ReplicatedStorage.Shared.Names)
	end)
end

local function config()
	return dep("config", function()
		return require(ReplicatedStorage.Shared.Config)
	end)
end

local function theme()
	return dep("theme", function()
		return require(ReplicatedStorage.Shared.UI.Theme)
	end)
end

local function strings()
	return dep("strings", function()
		return require(ReplicatedStorage.Shared.Strings)
	end)
end

local function net()
	return dep("net", function()
		return require(Core.NetClient)
	end)
end

local function localPlayer()
	return dep("player", function()
		return Players.LocalPlayer
	end)
end

local function tweenService()
	return dep("tweenService", function()
		return TweenService
	end)
end

local function playerGui()
	local d = NodeUi._deps
	if d ~= nil and d.playerGui ~= nil then
		return d.playerGui
	end
	local player = localPlayer()
	if player == nil then
		return nil
	end
	return player:FindFirstChildOfClass("PlayerGui")
end

local function fxRoot()
	return dep("fxRoot", function()
		local root = workspace:FindFirstChild("ClientFx")
		if root == nil then
			root = Instance.new("Folder")
			root.Name = "ClientFx"
			root.Parent = workspace
		end
		return root
	end)
end

local function lowFx()
	return UIState.get("lowFx") == true
end

local function timeScale()
	if lowFx() then
		return theme().Motion.LowFxTimeScale
	end
	return 1
end

-- ── 순수 함수: 칩 폭 ────────────────────────────────────────────────────────────────────────

-- 글자 폭 어림(dp). 한글 같은 넓은 글자는 글자 크기만큼, 그 밖은 0.58배. 칩 폭을 미리 정하려는 값이라 몇 dp 남는 것은 괜찮다.
function NodeUi._textWidth(text, size)
	local ok, total = pcall(function()
		local width = 0
		for _, codepoint in utf8.codes(text) do
			width += if codepoint >= 0x2E80 then size * WIDE_GLYPH else size * NARROW_GLYPH
		end
		return width
	end)
	if not ok then
		total = #text * size * NARROW_GLYPH
	end
	return math.ceil(total)
end

-- 이름 칩 폭 = 양쪽 여백 + (등급 점 + 간격) + 글자 폭. 점이 없는 칩은 withDot = false.
function NodeUi._chipWidth(text, withDot)
	local width = CHIP_PAD * 2 + NodeUi._textWidth(text, LABEL_SIZE)
	if withDot then
		width += DOT_SIZE + CHIP_GAP
	end
	return math.max(CHIP_MIN_WIDTH, width)
end

-- ── GUI 만들기 ─────────────────────────────────────────────────────────────────────────────

local function corner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
	return c
end

local function stroke(parent, thickness, color)
	local s = Instance.new("UIStroke")
	s.Thickness = thickness
	s.Color = color
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function frame(parent, name, size, position, anchor, color)
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = size
	f.Position = position
	f.AnchorPoint = anchor or Vector2.zero
	f.BorderSizePixel = 0
	f.Active = false
	if color ~= nil then
		f.BackgroundColor3 = color
	else
		f.BackgroundTransparency = 1
	end
	f.Parent = parent
	return f
end

-- 칩 판: Base(진한 색 + Ink 외곽선) > Face(밝은 색, 아래 Lip 만큼 비움). 이름과 모서리·외곽선은 칩 값(Theme.Shape.Chip*)이다.
local function chip(parent, name, faceName, width, y)
	local T = theme()
	local holder = frame(parent, name, UDim2.fromOffset(width, NAME_HEIGHT), UDim2.new(0.5, 0, 0, y), Vector2.new(0.5, 0), nil)
	local base = frame(holder, "Base", UDim2.fromScale(1, 1), UDim2.new(), nil, T.Colors[faceName .. "Deep"])
	corner(base, UDim.new(0, T.Shape.ChipCorner))
	stroke(base, T.Shape.ChipStroke, T.Colors.Ink)
	local face = frame(base, "Face", UDim2.new(1, 0, 1, -T.Shape.Lip), UDim2.new(), nil, T.Colors[faceName])
	corner(face, UDim.new(0, T.Shape.ChipCorner))
	return holder, face
end

local function label(parent, name, color)
	local T = theme()
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = UDim2.fromScale(1, 1)
	l.Text = ""
	l.TextSize = LABEL_SIZE
	l.FontFace = T.Font.Bold
	l.TextColor3 = color
	l.TextXAlignment = Enum.TextXAlignment.Center
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.Active = false
	l.AutoLocalize = false -- 글자는 Strings 엔진이 정한다(UI 스펙 3.4). 엔진의 자동 번역이 덮어쓰지 않게 한다
	l.Parent = parent
	return l
end

local function makeAnchor(root)
	local part = Instance.new("Part")
	part.Name = "NodeHpAnchor"
	part.Size = ANCHOR_SIZE
	part.Transparency = 1
	part.CastShadow = false
	part.Anchored = true -- 만들 때(부모 지정 전에) 물리를 모두 끈다(조건 T15-5)
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Massless = true
	part.Parent = root
	return part
end

-- World_NodeHp 를 만든다. guiParent = PlayerGui, anchorRoot = Workspace.ClientFx. 만든 요소 참조 표를 돌려준다.
function NodeUi._build(guiParent, anchorRoot)
	local T = theme()
	local anchor = makeAnchor(anchorRoot)
	local gui = Instance.new("BillboardGui")
	gui.Name = "World_NodeHp"
	gui.Size = UDim2.fromOffset(GUI_WIDTH, GUI_HEIGHT)
	gui.AlwaysOnTop = true
	gui.MaxDistance = MAX_DISTANCE
	gui.LightInfluence = 0
	gui.Active = false
	gui.AutoLocalize = false
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.Adornee = anchor
	-- Scale 은 BillboardGui 바로 아래(UIScaler 가 관리하는 자리). Root 는 오프셋 크기 + 가운데 기준이라 배율이 가운데에서 커진다.
	local scale = Instance.new("UIScale")
	scale.Name = "Scale"
	scale.Parent = gui
	local root = frame(gui, "Root", UDim2.fromOffset(GUI_WIDTH, GUI_HEIGHT), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), nil)
	-- Pop: PopIn(0.85 → 1)·PopOut(1 → 0.92)용. 이름이 Scale 이 아니다(UIScaler 가 값을 쓰지 않는다).
	local pop = Instance.new("UIScale")
	pop.Name = "Pop"
	pop.Parent = root
	-- 이름 칩: 등급 점 + 이름
	local nameChip, nameFace = chip(root, "NameChip", "Navy", NodeUi._chipWidth("", true), 0)
	local dot = frame(nameFace, "GradeDot", UDim2.fromOffset(DOT_SIZE, DOT_SIZE), UDim2.new(0, CHIP_PAD, 0.5, 0), Vector2.new(0, 0.5), T.Rarity.Common)
	corner(dot, T.Shape.FullCorner)
	stroke(dot, T.Shape.ChipStroke, T.Colors.Ink)
	local nameLabel = label(nameFace, "NameLabel", T.Colors.White)
	nameLabel.Position = UDim2.fromOffset(CHIP_PAD + DOT_SIZE + CHIP_GAP, 0)
	nameLabel.Size = UDim2.new(1, -(CHIP_PAD * 2 + DOT_SIZE + CHIP_GAP), 1, 0)
	-- HP 바: Trail(늦게 따라오는 연한 빨강) + Fill(빨강 + Gloss) + Flash(타격 때 흰 번쩍)
	local track = frame(root, "HpTrack", UDim2.fromOffset(TRACK_WIDTH, TRACK_HEIGHT), UDim2.new(0.5, 0, 0, TRACK_Y), Vector2.new(0.5, 0), T.Colors.NavyDeep)
	corner(track, T.Shape.FullCorner)
	stroke(track, T.Shape.ChipStroke, T.Colors.Ink)
	local trail = frame(track, "Trail", UDim2.fromScale(1, 1), UDim2.new(), nil, T.Colors.RedLight)
	corner(trail, T.Shape.FullCorner)
	local fill = frame(track, "Fill", UDim2.fromScale(1, 1), UDim2.new(), nil, T.Colors.Red)
	corner(fill, T.Shape.FullCorner)
	local gloss = frame(fill, "Gloss", UDim2.fromScale(1, 0.4), UDim2.new(), nil, T.Colors.White)
	gloss.BackgroundTransparency = 0.8
	corner(gloss, T.Shape.FullCorner)
	local flash = frame(track, "Flash", UDim2.fromScale(1, 1), UDim2.new(), nil, T.Colors.White)
	flash.BackgroundTransparency = 1
	flash.ZIndex = 3
	corner(flash, T.Shape.FullCorner)
	-- 자리 부족 칩: 빨강 판
	local heavyText = strings().get("mine.too_heavy", nil, UIState.get("locale"))
	local heavyChip, heavyFace = chip(root, "HeavyChip", "Red", NodeUi._chipWidth(heavyText, false), HEAVY_Y)
	local heavyLabel = label(heavyFace, "Label", T.Colors.White)
	heavyLabel.Text = heavyText
	heavyChip.Visible = false
	gui.Parent = guiParent
	return {
		gui = gui,
		anchor = anchor,
		root = root,
		scale = scale,
		pop = pop,
		nameChip = nameChip,
		dot = dot,
		nameLabel = nameLabel,
		track = track,
		trail = trail,
		fill = fill,
		flash = flash,
		heavyChip = heavyChip,
		heavyLabel = heavyLabel,
	}
end

-- ── 상태 ────────────────────────────────────────────────────────────────────────────────

local ui = nil
local desiredTarget = nil -- setTarget 으로 받은 내 채굴 대상
local attachedId = nil
local attachedHeavy = false
local hpConnection = nil
local lingerToken = 0
local lingering = false -- 대상을 내린 뒤 깎인 HP 바를 잠깐 남기는 중
local breakingId = nil -- 깨짐 연출 중인 노드(VT15-14). 같은 프레임의 setTarget(nil)이 Hp 0 인 노드를 '깎인 노드'로 보고 1.5초 남기지 않게 한다
local popTween = nil -- Pop(UIScale) 트윈
local popPhase = nil -- 'in' | 'out' | nil
local fillTweens = {}
local trailToken = 0
local forcedHeavy = {} -- markTooHeavy 로 켠 노드
local started = false
local connections = {}

local function cancelFill()
	for _, tween in ipairs(fillTweens) do
		pcall(function()
			tween:Cancel()
		end)
	end
	fillTweens = {}
end

local function modelRatio(model)
	local A = names().Attr
	local hp = model:GetAttribute(A.Hp)
	local maxHp = model:GetAttribute(A.MaxHp)
	if type(hp) ~= "number" or type(maxHp) ~= "number" or maxHp <= 0 then
		return 1
	end
	return math.clamp(hp / maxHp, 0, 1)
end

-- 채움을 ratio 로 바꾼다. animate 이면 BarFill 로 움직이고 Trail 은 늦게 따라온다.
local function setFill(ratio, animate)
	if ui == nil then
		return
	end
	cancelFill()
	trailToken += 1
	local token = trailToken
	local size = UDim2.fromScale(ratio, 1)
	if not animate then
		ui.fill.Size = size
		ui.trail.Size = size
		return
	end
	local B = theme().Motion.BarFill.Tween
	local ts = tweenService()
	local scale = timeScale()
	local fillTween = ts:Create(ui.fill, TweenInfo.new(B.Time * scale, B.Style, B.Direction), { Size = size })
	fillTweens[#fillTweens + 1] = fillTween
	fillTween:Play()
	task.delay(TRAIL_DELAY * scale, function()
		if token == trailToken and ui ~= nil then
			local trailTween = ts:Create(ui.trail, TweenInfo.new(B.Time * scale, B.Style, B.Direction), { Size = size })
			fillTweens[#fillTweens + 1] = trailTween
			trailTween:Play()
		end
	end)
end

local function flashBar(strength)
	if ui == nil then
		return
	end
	ui.flash.BackgroundTransparency = if strength then strength else 0.3
	local tween = tweenService():Create(ui.flash, TweenInfo.new(FLASH_SECONDS * timeScale(), Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})
	tween:Play()
end

local function disconnectHp()
	if hpConnection ~= nil then
		hpConnection:Disconnect()
		hpConnection = nil
	end
end

local function hide()
	disconnectHp()
	attachedId = nil
	attachedHeavy = false
	lingering = false
	breakingId = nil
	if ui ~= nil then
		ui.gui.Enabled = false
	end
end

local function cancelPopTween()
	local tween = popTween
	popTween = nil
	popPhase = nil
	if tween ~= nil then
		pcall(function()
			tween:Cancel()
		end)
	end
end

-- PopIn(UI 스펙 5.4, 0.12초): Pop(UIScale)을 0.85 → 1 로. Root 크기가 아니라 UIScale 이라 안의 칩·바도 같이 커진다(VT15-10).
local function popIn()
	if ui == nil then
		return
	end
	cancelPopTween()
	local T = theme()
	ui.pop.Scale = T.Motion.PopIn.ScaleFrom
	local P = T.Motion.PopIn.Tween
	local tween = tweenService():Create(ui.pop, TweenInfo.new(POPIN_SECONDS * timeScale(), P.Style, P.Direction), { Scale = 1 })
	popTween = tween
	popPhase = "in"
	tween:Play()
end

-- PopOut: Pop(UIScale)을 1 → 0.92 로 줄이며 사라진다.
local function popOut()
	if ui == nil then
		return
	end
	local ghost = attachedId
	local token = lingerToken
	local P = theme().Motion.PopOut
	cancelPopTween()
	local tween = tweenService():Create(ui.pop, TweenInfo.new(P.Tween.Time * timeScale(), P.Tween.Style, P.Tween.Direction), {
		Scale = P.ScaleTo,
	})
	popTween = tween
	popPhase = "out"
	tween:Play()
	task.delay(P.Tween.Time * timeScale(), function()
		if token == lingerToken and attachedId == ghost then
			hide()
		end
	end)
end

local function oreName(model)
	local A = names().Attr
	local oreId = model:GetAttribute(A.OreId)
	return strings().get("ore." .. tostring(oreId), nil, UIState.get("locale"))
end

local function gradeColor(model)
	local A = names().Attr
	local T = theme()
	local grade = model:GetAttribute(A.Grade)
	local ok, id = pcall(function()
		return config().OreGrades[grade].id
	end)
	if ok and T.Rarity[id] ~= nil then
		return T.Rarity[id]
	end
	return T.Rarity.Common
end

local function applyName(model)
	if ui == nil then
		return
	end
	local text = oreName(model)
	ui.nameLabel.Text = text
	local width = NodeUi._chipWidth(text, true)
	ui.nameChip.Size = UDim2.fromOffset(width, NAME_HEIGHT)
	ui.dot.BackgroundColor3 = gradeColor(model)
end

-- 언어가 바뀌었을 때(UIState locale): '자리 부족' 칩 문구와 폭은 붙어 있는 노드가 없어도 새 언어로 맞추고, 이름 칩은 붙어 있을 때만 맞춘다(VT15-5).
local function refreshLocale()
	if ui == nil then
		return
	end
	local heavyText = strings().get("mine.too_heavy", nil, UIState.get("locale"))
	ui.heavyLabel.Text = heavyText
	ui.heavyChip.Size = UDim2.fromOffset(NodeUi._chipWidth(heavyText, false), NAME_HEIGHT)
	if attachedId ~= nil then
		local record = TargetSelector.getRecord(attachedId)
		if record ~= nil then
			applyName(record.model)
		end
	end
end

function NodeUi.isTooHeavy(nodeId)
	if nodeId == nil then
		return false
	end
	return forcedHeavy[nodeId] == true or TargetSelector.heavy() == nodeId or TargetSelector.isWeightExcluded(nodeId)
end

-- 노드에 붙인다. 같은 노드·같은 모드이면 이름·위치만 다시 맞춘다(팝인은 새로 붙일 때만).
local function attach(record, heavyMode)
	if ui == nil or record == nil or record.cframe == nil then
		return
	end
	lingerToken += 1
	lingering = false
	breakingId = nil
	local fresh = attachedId ~= record.id or not ui.gui.Enabled
	attachedId = record.id
	attachedHeavy = heavyMode == true
	applyName(record.model)
	ui.anchor.CFrame = CFrame.new(record.cframe.Position + Vector3.new(0, record.half.Y + ABOVE_STUDS, 0))
	ui.track.Visible = not attachedHeavy
	ui.heavyChip.Visible = attachedHeavy
	if popPhase ~= "in" then
		-- 내리는 중(PopOut)이었으면 되돌린다. PopIn 이 도는 중이면 그대로 둔다.
		cancelPopTween()
		ui.pop.Scale = 1
	end
	if fresh then
		ui.gui.Enabled = true
		setFill(modelRatio(record.model), false)
		popIn()
		disconnectHp()
		local A = names().Attr
		local model = record.model
		hpConnection = model:GetAttributeChangedSignal(A.Hp):Connect(function()
			if attachedId == record.id then
				setFill(modelRatio(model), true)
			end
		end)
	end
end

local function refresh()
	if ui == nil then
		return
	end
	if desiredTarget ~= nil then
		local record = TargetSelector.getRecord(desiredTarget)
		if record ~= nil and record.cframe ~= nil then
			attach(record, NodeUi.isTooHeavy(desiredTarget))
			return
		end
	end
	local heavy = TargetSelector.heavy()
	if heavy ~= nil then
		local record = TargetSelector.getRecord(heavy)
		if record ~= nil and record.cframe ~= nil then
			attach(record, true)
			return
		end
	end
	if attachedId ~= nil and ui.gui.Enabled then
		if breakingId == attachedId then
			return -- 깨진 노드다: onNodeBroken 이 0.15초 뒤 숨김을 예약했다. Hp 0 인 노드를 '깎인 노드'로 보고 1.5초 남기지 않는다(VT15-14)
		end
		if lingering then
			return -- 이미 내리는 중이다(남은 시간을 다시 늘리지 않는다)
		end
		-- 대상을 내린다: HP 가 가득이면 바로, 깎여 있으면 LINGER_SECONDS 뒤 팝아웃
		local record = TargetSelector.getRecord(attachedId)
		local damaged = record ~= nil and record.model.Parent ~= nil and modelRatio(record.model) < 1 and not attachedHeavy
		lingerToken += 1
		local token = lingerToken
		if damaged then
			lingering = true
			task.delay(LINGER_SECONDS, function()
				if token == lingerToken then
					popOut()
				end
			end)
		else
			hide()
		end
	end
end

function NodeUi.setTarget(nodeId)
	desiredTarget = nodeId
	refresh()
end

function NodeUi.markTooHeavy(nodeId, on)
	if nodeId == nil then
		return
	end
	if on == true then
		forcedHeavy[nodeId] = true
	else
		forcedHeavy[nodeId] = nil
	end
	refresh()
end

-- ── 서버 이벤트 ─────────────────────────────────────────────────────────────────────────────

local function onMineHit(nodeId, _damage, hpAfter, _byUserId)
	if ui == nil or nodeId ~= attachedId or attachedHeavy then
		return -- 내 대상이 아닌 노드의 타격은 그리지 않는다(UI 스펙 5.4)
	end
	local record = TargetSelector.getRecord(nodeId)
	if record ~= nil and type(hpAfter) == "number" then
		local A = names().Attr
		local maxHp = record.model:GetAttribute(A.MaxHp)
		if type(maxHp) == "number" and maxHp > 0 then
			setFill(math.clamp(hpAfter / maxHp, 0, 1), true)
		end
	end
	flashBar(nil)
end

local function onNodeBroken(nodeId)
	if ui == nil or nodeId ~= attachedId then
		return
	end
	breakingId = nodeId
	setFill(0, true)
	flashBar(0)
	lingerToken += 1
	local token = lingerToken
	task.delay(BREAK_FADE_SECONDS * timeScale(), function()
		if token == lingerToken and attachedId == nodeId then
			hide()
		end
	end)
end

function NodeUi.Init()
	local Names = names()
	local N = net()
	N.on(Names.Remote.MineHit, onMineHit)
	N.on(Names.Remote.NodeBroken, onNodeBroken)
end

function NodeUi.Start()
	if started then
		return
	end
	started = true
	local gui = playerGui()
	if gui ~= nil then
		ui = NodeUi._build(gui, fxRoot())
	end
	connections[#connections + 1] = TargetSelector.heavyChanged:Connect(function()
		refresh()
	end)
	connections[#connections + 1] = UIState.changed("locale"):Connect(refreshLocale)
	local player = localPlayer()
	if player ~= nil then
		local A = names().Attr
		local function clearForced()
			forcedHeavy = {}
			refresh()
		end
		connections[#connections + 1] = player:GetAttributeChangedSignal(A.BagKg):Connect(clearForced)
		connections[#connections + 1] = player:GetAttributeChangedSignal(A.BagCapacity):Connect(clearForced)
	end
	refresh() -- Start 전에 받아 둔 대상이 있으면 지금 그린다
end

-- 시험용 이음매 ---------------------------------------------------------------------------------
function NodeUi._setUi(built)
	ui = built
end

function NodeUi._attachedId()
	return attachedId, attachedHeavy
end

function NodeUi._refresh()
	refresh()
end

NodeUi._refreshLocale = refreshLocale

function NodeUi._popState()
	return popPhase, popTween ~= nil
end

function NodeUi._onNodeBroken(nodeId)
	onNodeBroken(nodeId)
end

function NodeUi._onMineHit(nodeId, damage, hpAfter, byUserId)
	onMineHit(nodeId, damage, hpAfter, byUserId)
end

function NodeUi._reset()
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	connections = {}
	disconnectHp()
	cancelFill()
	cancelPopTween()
	ui, desiredTarget, attachedId, attachedHeavy, started = nil, nil, nil, false, false
	breakingId = nil
	lingerToken += 1
	lingering = false
	forcedHeavy = {}
end

return NodeUi
