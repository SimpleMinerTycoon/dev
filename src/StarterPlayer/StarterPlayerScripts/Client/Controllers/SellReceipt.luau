--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.SellReceipt  [T16]
-- 판매 결과 영수증 World_SellReceipt(UI 스펙 5.6.3, 결정 W3-41). PlayerGui 직속 BillboardGui, Adornee = 상인(Merchant 모델의 몸통 부품), 머리 위 +4스터드.
--   SellResult(ok, code, total, lines): 성공이면 영수증 약 2초(헤더 -> 줄이 0.12초 간격으로 -> 합계 팝 0.35초 -> 1.6초에 0.3초 페이드)와 효과음 sell_cha.
--   줄은 가치 높은 순으로 클라이언트가 정렬하고 최대 4행(넘치면 마지막 행이 '외 N종')이다. 코인 비행·카운트업은 HudController 가 같은 SellResult 로 한다.
--   실패(TooFar -> toast.merchant_far, Empty -> toast.nothing_to_sell, 나머지 -> error.generic): 토스트 + ui_deny + 버튼 흔들기(흔들기는 ActionController).
--   LowFx: 줄을 한 번에 표시한다. 판매 연출은 이동·채굴을 막지 않는다. 표시만 한다(SellResult 값을 서버에 되묻거나 다시 보내지 않는다).
-- 공개: isShowing()(ToastController 가 목표 달성 토스트를 0.6초 미룰지 본다). 새 모듈 없이 이 파일 안 지역 함수로만 만든다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")

local Controller = { Name = "SellReceipt", Order = 56 }
-- 시험용 이음매(Edit 자체 점검만 쓴다): names, config, strings, format, theme, iconKit, uiState, net, sfx, player, playerGui, peers, now, merchant
Controller._deps = nil

-- 화면 연출 상수(UI 스펙 5.6.3 타임라인). Config 에 없는 값만 여기 둔다.
local RECEIPT_SECONDS = 2.0 -- 전체 약 2.0초
local ROW_GAP_SECONDS = 0.12 -- 줄이 슬라이드 인 하는 간격
local TOTAL_AT = 0.35 -- 합계 팝
local FADE_AT, FADE_SECONDS = 1.6, 0.3
local MAX_ROWS = 4 -- '외 N종' 행 포함
local RISE_ABOVE = 4 -- 머리 위 +4스터드
local CARD_WIDTH, HEADER_H, ROW_H, TOTAL_H, PAD = 200, 20, 18, 36, 8
local CARD_AREA_H = 160 -- 5.6.3 영수증이 차지하는 높이(4행이면 카드 153)
local BOARD_MARGIN = 20 -- 카드 사방의 빈 여백(dp): 카드 바깥으로 그려지는 외곽선(3dp)과 합계 팝(1.3배)이 CanvasGroup 에 잘리지 않게 한다
local BOARD_SIZE = UDim2.fromOffset(CARD_WIDTH + 2 * BOARD_MARGIN, CARD_AREA_H + 2 * BOARD_MARGIN) -- 5.6.3 BillboardGui 200x160 + 사방 여백(카드 자리는 그대로)
local FAIL_TOAST = { -- 실패 코드 -> (토스트 종류, 키)
	TooFar = { "warn", "toast.merchant_far" },
	Empty = { "warn", "toast.nothing_to_sell" },
}
local FAIL_DEFAULT = { "error", "error.generic" }

local M = {}
local S = { ready = false, activeUntil = -math.huge }
local live = setmetatable({}, { __mode = "k" })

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

-- ── 순수 계산 ──────────────────────────────────────────────
-- 줄을 가치 높은 순(같으면 광석 id 순)으로 정렬하고 최대 maxRows 행으로 만든다. 돌려주는 값: (행 목록, 남은 종류 수)
-- 행 = { ore, count, coins }. 넘치면 앞 maxRows - 1 행만 두고 남은 종류 수를 돌려준다(그 자리에 '외 N종' 행을 그린다).
function Controller._prepareRows(lines, maxRows)
	local list = {}
	if type(lines) == "table" then
		for _, line in ipairs(lines) do
			if type(line) == "table" and type(line.ore) == "string" and type(line.count) == "number" and type(line.coins) == "number" then
				list[#list + 1] = { ore = line.ore, count = math.floor(line.count), coins = line.coins }
			end
		end
	end
	table.sort(list, function(a, b)
		if a.coins ~= b.coins then
			return a.coins > b.coins
		end
		return a.ore < b.ore
	end)
	if #list <= maxRows then
		return list, 0
	end
	local shown = {}
	for i = 1, maxRows - 1 do
		shown[i] = list[i]
	end
	return shown, #list - (maxRows - 1)
end

function Controller._failToast(code)
	local entry = FAIL_TOAST[code] or FAIL_DEFAULT
	return entry[1], entry[2]
end

function Controller.isShowing()
	return now() < S.activeUntil
end

-- ── 만들기 ──────────────────────────────────────────────────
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
	baseCorner.CornerRadius = UDim.new(0, Theme.Shape.PlateCorner)
	baseCorner.Parent = base
	local stroke = Instance.new("UIStroke")
	stroke.Name = "Stroke"
	stroke.Color = C.Ink
	stroke.Thickness = Theme.Shape.PlateStroke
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
	faceCorner.CornerRadius = UDim.new(0, Theme.Shape.PlateCorner)
	faceCorner.Parent = faceFrame
	faceFrame.Parent = base
	base.Parent = parent
	return base, faceFrame
end

local function label(parent, name, text, font, size, color, align, position, boxSize)
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.FontFace = font
	l.TextSize = size
	l.TextColor3 = color
	l.TextXAlignment = align
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.AutoLocalize = false
	l.Position = position
	l.Size = boxSize
	l.Text = text
	l.Parent = parent
	return l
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

-- PlayerGui 직속 World_SellReceipt 한 개를 만든다(없을 때만). Adornee 는 상인 모델의 몸통 부품이고 위로 +4스터드.
local function ensureBoard()
	if S.board ~= nil and S.board.Parent ~= nil then
		return S.board
	end
	local model = findMerchant()
	if model == nil then
		return nil
	end
	local part = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	if part == nil then
		return nil
	end
	local box, size = model:GetBoundingBox()
	local rise = box.Position.Y + size.Y / 2 - part.Position.Y + RISE_ABOVE
	local gui = Instance.new("BillboardGui")
	gui.Name = "World_SellReceipt"
	gui.ResetOnSpawn = false -- 리스폰 때 PlayerGui 가 비워져도 남는다
	gui.Size = BOARD_SIZE
	gui.AlwaysOnTop = true
	gui.Active = false
	gui.LightInfluence = 0
	gui.StudsOffsetWorldSpace = Vector3.new(0, rise, 0)
	gui.Enabled = false
	local scaleObj = Instance.new("UIScale")
	scaleObj.Name = "Scale"
	scaleObj.Parent = gui
	gui.Adornee = part
	gui.Parent = S.playerGui
	S.board = gui
	return gui
end

-- 영수증 카드 한 장을 만들어 board 아래에 붙인다. 돌려주는 값: { root, card, rows, total, totalLabel }
function Controller._buildCard(board, total, lines)
	local C, Theme = M.Theme.Colors, M.Theme
	local rows, more = Controller._prepareRows(lines, MAX_ROWS)
	local rowCount = #rows + (if more > 0 then 1 else 0)
	local height = PAD + HEADER_H + rowCount * ROW_H + 4 + TOTAL_H + PAD + Theme.Shape.Lip
	local root = Instance.new("CanvasGroup")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromScale(1, 1)
	local pop = Instance.new("UIScale")
	pop.Name = "Pop"
	pop.Parent = root
	local card, face = plate(root, "Card", "Navy", UDim2.new(0, CARD_WIDTH, 0, height))
	card.AnchorPoint = Vector2.new(0.5, 1)
	card.Position = UDim2.new(0.5, 0, 1, -BOARD_MARGIN)
	label(face, "Header", T("sell.done"), Theme.Font.Bold, Theme.Type.Label.Size, C.Gold, Enum.TextXAlignment.Center, UDim2.fromOffset(0, PAD), UDim2.new(1, 0, 0, HEADER_H))
	local rowFrames = {}
	local y = PAD + HEADER_H
	local function addRow(left, right)
		local row = Instance.new("Frame")
		row.Name = "Row"
		row.BackgroundTransparency = 1
		row.Position = UDim2.fromOffset(12, y)
		row.Size = UDim2.new(1, -24, 0, ROW_H)
		row.Visible = false
		label(row, "Name", left, Theme.Font.Bold, Theme.Type.Body.Size, C.White, Enum.TextXAlignment.Left, UDim2.fromOffset(0, 0), UDim2.new(0.62, 0, 1, 0))
		if right ~= nil then
			label(row, "Coins", right, Theme.Font.Display, Theme.Type.Body.Size, C.Gold, Enum.TextXAlignment.Right, UDim2.fromScale(0.62, 0), UDim2.fromScale(0.38, 1))
		end
		row.Parent = face
		rowFrames[#rowFrames + 1] = row
		y += ROW_H
	end
	for _, line in ipairs(rows) do
		local oreName = M.Strings.get("ore." .. line.ore, nil, M.UIState.get("locale"))
		addRow(T("sell.row", { ore = oreName, n = M.Format.coins(line.count) }), "+" .. M.Format.coins(line.coins))
	end
	if more > 0 then
		addRow(T("sell.more", { n = tostring(more) }), nil)
	end
	local totalFrame = Instance.new("Frame")
	totalFrame.Name = "Total"
	totalFrame.BackgroundTransparency = 1
	totalFrame.AnchorPoint = Vector2.new(0.5, 0)
	totalFrame.Position = UDim2.new(0.5, 0, 0, y + 4)
	totalFrame.Size = UDim2.new(1, -24, 0, TOTAL_H)
	totalFrame.Visible = false
	local icon = M.IconKit.build("Coin", 28)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 22, 0.5, 0)
	icon.Parent = totalFrame
	local totalLabel = label(totalFrame, "Amount", "+" .. M.Format.coins(total), Theme.Font.Display, 28, C.Gold, Enum.TextXAlignment.Right, UDim2.new(0, 56, 0, 0), UDim2.new(1, -56, 1, 0))
	local stroke = Instance.new("UIStroke")
	stroke.Name = "TextStroke"
	stroke.Color = C.Ink
	stroke.Thickness = Theme.Shape.TextStroke
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Parent = totalLabel
	local totalPop = Instance.new("UIScale")
	totalPop.Name = "Pop"
	totalPop.Parent = totalFrame
	totalFrame.Parent = face
	root.Parent = board
	return { root = root, pop = pop, rows = rowFrames, totalFrame = totalFrame, totalPop = totalPop }
end

local function showReceipt(total, lines)
	local board = ensureBoard()
	if board == nil then
		return
	end
	S.token = (S.token or 0) + 1
	local token = S.token
	for _, c in ipairs(board:GetChildren()) do
		if c.Name == "Root" then
			c:Destroy() -- 앞 영수증이 남아 있으면 치운다
		end
	end
	local card = Controller._buildCard(board, total, lines)
	board.Enabled = true
	S.activeUntil = now() + RECEIPT_SECONDS
	local low = lowFx()
	local popIn = M.Theme.Motion.PopIn
	if low then
		for _, row in ipairs(card.rows) do
			row.Visible = true
		end
		card.totalFrame.Visible = true
	else
		card.root.GroupTransparency = 1
		card.pop.Scale = popIn.ScaleFrom
		play(card.root, TweenInfo.new(popIn.Tween.Time, popIn.Tween.Style, popIn.Tween.Direction), { GroupTransparency = 0 }, "fade")
		play(card.pop, TweenInfo.new(popIn.Tween.Time, popIn.Tween.Style, popIn.Tween.Direction), { Scale = 1 }, "pop")
		for index, row in ipairs(card.rows) do
			task.delay(index * ROW_GAP_SECONDS, function()
				if S.token == token and row.Parent ~= nil then
					row.Visible = true
				end
			end)
		end
		task.delay(TOTAL_AT, function()
			if S.token ~= token or card.totalFrame.Parent == nil then
				return
			end
			card.totalFrame.Visible = true
			card.totalPop.Scale = 1.3
			play(card.totalPop, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }, "pop")
		end)
	end
	task.delay(FADE_AT, function()
		if S.token == token and card.root.Parent ~= nil then
			play(card.root, TweenInfo.new(FADE_SECONDS), { GroupTransparency = 1 }, "fade")
		end
	end)
	task.delay(RECEIPT_SECONDS, function()
		if S.token == token then
			board.Enabled = false
			card.root:Destroy()
		end
	end)
end

local function onSellResult(ok, code, total, lines)
	if not S.ready then
		return
	end
	if ok == true then
		M.Sfx.play("sell_cha")
		showReceipt(if type(total) == "number" and total == total then total else 0, lines)
		return
	end
	local kind, key = Controller._failToast(code)
	local toast = peer("ToastController")
	if toast ~= nil then
		toast.show(kind, key)
	end
	M.Sfx.play("ui_deny")
	local action = peer("ActionController")
	if action ~= nil and action.shakeButton ~= nil then
		action.shakeButton()
	end
end
Controller._onSellResult = onSellResult
Controller._ensureBoard = ensureBoard -- 시험용: 판을 만들어 크기·ResetOnSpawn 을 본다(Edit 자체 점검만 쓴다)

function Controller.Init()
	loadModules()
	M.Sfx.register("sell_cha", "rbxasset://sounds/volume_slider.ogg", { volume = 0.55, pitch = 2.0 })
	M.Net.on(M.Names.Remote.SellResult, onSellResult)
end

function Controller.Start()
	local d = Controller._deps
	local player = if d ~= nil and d.player ~= nil then d.player else Players.LocalPlayer
	S.playerGui = if d ~= nil and d.playerGui ~= nil then d.playerGui else player:WaitForChild("PlayerGui", 5)
	if S.playerGui == nil then
		warn("[SMT][Receipt] PlayerGui 를 찾지 못했다")
		return
	end
	ensureBoard()
	CollectionService:GetInstanceAddedSignal(M.Names.Tag.Merchant):Connect(function()
		task.defer(ensureBoard)
	end)
	S.ready = true
end

return Controller
