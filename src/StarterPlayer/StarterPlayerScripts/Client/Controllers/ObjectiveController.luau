--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.ObjectiveController  [T17]
-- 목표 카드(Hud.Canvas.ObjectiveCard, UI 스펙 5.8). Order 62. 카드는 이 컨트롤러만 쓴다(T16 은 쓰지 않는다).
--   데이터로만 그린다: Config.getObjectives()·getObjectivesId() 와 서버 속성(TutorialStep·TutorialProgress·TutorialRewardLeft)만 읽고
--   단계 id 를 코드에 쓰지 않는다(기본 9단계와 패키지 14단계가 모두 같은 코드로 돈다).
--   문구: Strings.get(text.key, { goal = Format.coins(check.atLeast) }, 로케일). text.altWhenOff 패키지가 켜져 있지 않으면 text.altKey 를 쓴다.
--   Row3(W3-40): check.path 로 정한다. Stats.TotalOres·Stats.OreCounts.*·Zones.TeaserPeak = 진행 막대 '현재/목표', Stats.BagFulls = 가방 kg 막대,
--   Gear.BagTier·Gear.PickaxeTier = 코인/가격 막대, 그 밖 = NextPreview('다음: 다음 단계 문구', 마지막 단계면 숨김). 가격 칩 요소는 만들지 않는다.
--   보상 칩 = min(단계 보상, TutorialRewardLeft). 0 이면 칩을 숨긴다. 배지 = obj.header { i, n }.
--   높이·Footer 위치는 카드 속성(HeightCollapsed, HeightExpanded, HeightExpandedNoSide, FooterY, FooterYNoSide)에서 읽는다. 코드에 숫자를 쓰지 않는다.
--   축하(W3-10): Notify('goal', 'toast.step_done', { n, id, i, total })를 받았을 때만 카드 축하(흰 띠, 체크 팝). 속성 변화만으로는 축하하지 않는다.
--   전체 완료로 바뀌는 순간에 ToastController.show('banner', 'toast.soon_zone')를 한 번 부른다(접속 때 이미 완료였으면 부르지 않는다).
--   ActionChip: guide.kind 가 shop 이면 '상점 열기'(ShopController.open({ tab, highlight })), none 이면 숨김, 그 밖에는 '길 안내' 토글.
--   길 안내 토글은 SettingsController.requestSet('Guide', 값)으로 보낸다(같은 키를 보내는 길은 설정 큐 하나다).
--   보조 줄(SideLine): side.requires 패키지가 켜져 있을 때만. 리졸버(registerSideResolver)가 있으면 그것이 돌려준 (키, 매개변수), 없으면 side.key.
--   키가 nil 이면 숨긴다. refreshSide() 와 TutorialStep·TutorialProgress 변화 때 다시 그린다. 1주 차에는 패키지가 꺼져 있어 나오지 않는다.
--   남의 컨트롤러(ShopController, ToastController)와 같은 작업의 SettingsController 는 맨 위에서 require 하지 않고 쓸 때 늦게 찾는다(W3-31).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)
local NetClient = require(Core.NetClient)
local Sfx = require(Core.Sfx)

local Controller = {}
Controller.Name = "ObjectiveController"
Controller.Order = 62

-- 시험용 이음매(Edit 자체 점검만 쓴다): player, playerGui, sharedRoot, lib, sfx, peers, clock, noTween, noSchedule
Controller._deps = nil

local WAIT_GUI_SECONDS = 20
local AUTO_EXPAND_SECONDS = 3 -- UI 스펙 5.8.1: 새 단계가 시작되면 접혀 있어도 3초 동안 펼친다
local DONE_COLLAPSE_SECONDS = 5 -- UI 스펙 5.8.3: 종료 카드는 5초 뒤 접힌다
local SLIDE_SECONDS = 0.25 -- UI 스펙 5.8.2: 새 문구가 오른쪽에서 들어온다(0.25초)
local SLIDE_OFFSET_DP = 24
local BAND_SECONDS = 0.4 -- UI 스펙 5.8.2: 흰 띠가 좌에서 우로 훑는다(0.4초)
local BAND_WIDTH_DP = 36
local BAND_TRANSPARENCY = 0.55
local CHECK_SIZE_DP = 40 -- 체크 팝
local CHECK_HOLD_SECONDS = 0.6
local CHECK_POP_SCALE = 1.2
local COLLAPSED_BADGE_W = 32 -- 접힘 한 줄: '3/9' + 문구 + 화살표(UI 스펙 5.8.1)
local COLLAPSED_GAP = 4
local COLLAPSED_TEXT_SIZE = 14
local COUNT_MIN_W = 36 -- Count 라벨 최소 폭(트리 값). 긴 숫자('399/400')는 폭을 늘리고 Track 을 줄인다
local COUNT_CHAR_W = 7
local COUNT_MAX_W = 72
local COUNT_GAP = 4

-- 카드를 그리는 데 꼭 있어야 하는 요소(없으면 이 컨트롤러는 카드를 그리지 않고 오류 줄만 남긴다). 입력만 받는 HitArea 와 화살표 아이콘은 없어도 그린다.
local REQUIRED_REFS = {
	"card", "face", "header", "badge", "chevron", "stepText", "row3", "progress", "track", "fill", "count", "nextPreview",
	"sideLine", "footer", "rewardChip", "rewardAmount", "actionChip", "actionFace", "actionLabel",
}

local libs = nil
local ui = nil
local orig = {}
local collapsed = false
local tempExpand = false
local collapseToken = 0
local resolvers = {}
local lastModel = nil
local lastStep = nil
local wasDone = nil
local renderQueued = false
local connections = {}
local peerCache = {}
local warnedPeer = {}
local started = false
local barTween = nil
local slideTween = nil

-- ── 이음매·공통 도우미 ──────────────────────────────────────────────
local function deps()
	return Controller._deps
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

local function theSfx()
	local d = deps()
	return (d and d.sfx) or Sfx
end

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
		warn("[SMT][Objective] 컨트롤러를 불러오지 못했다 " .. name .. " " .. tostring(result))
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

local function schedulable()
	local d = deps()
	return not (d and d.noSchedule)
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

-- ── 순수 로직 ──────────────────────────────────────────────────────
-- 단계 문구 키: altWhenOff 패키지가 꺼져 있으면 altKey, 아니면 key
function Controller._stepTextKey(step, Config)
	local text = step.text or {}
	if text.altKey ~= nil and text.altWhenOff ~= nil and not Config.isPackageEnabled(text.altWhenOff) then
		return text.altKey
	end
	return text.key
end

-- Row3 갈래(W3-40): check.path 로 정한다.
function Controller._rowKind(checkPath)
	if type(checkPath) ~= "string" then
		return "next"
	end
	if checkPath == "Stats.TotalOres" or checkPath == "Zones.TeaserPeak" or string.sub(checkPath, 1, 16) == "Stats.OreCounts." then
		return "count"
	end
	if checkPath == "Stats.BagFulls" then
		return "bag"
	end
	if checkPath == "Gear.BagTier" or checkPath == "Gear.PickaxeTier" then
		return "price"
	end
	return "next"
end

-- 카드가 보여 줄 것을 정한다(순수). env = { lib, locale, steps, stepIndex, progress, rewardLeft, coins, bagKg, bagCapacity }
function Controller._describe(env)
	local lib = env.lib
	local Config, Strings, Format = lib.Config, lib.Strings, lib.Format
	local lang = env.locale
	local steps = env.steps
	local n = #steps
	local index = math.floor(env.stepIndex)
	if index > n then
		-- 종료 카드: obj.done_all, 보조 문구 obj.save_portal.sub
		return {
			done = true,
			i = n,
			n = n,
			text = Strings.get("obj.done_all", nil, lang),
			badge = Strings.get("obj.header", { i = n, n = n }, lang),
			shortBadge = Strings.get("obj.progress", { cur = n, goal = n }, lang),
			row3 = { mode = "text", text = Strings.get("obj.save_portal.sub", nil, lang) },
			reward = 0,
			action = { kind = "none" },
			step = nil,
		}
	end
	if index < 1 then
		index = 1
	end
	local step = steps[index]
	local check = step.check or {}
	local goal = check.atLeast or 0
	local function textOf(s)
		return Strings.get(Controller._stepTextKey(s, Config), { goal = Format.coins((s.check or {}).atLeast or 0) }, lang)
	end
	local function countText(cur, total)
		return Strings.get("obj.progress", { cur = cur, goal = total }, lang)
	end
	local kind = Controller._rowKind(check.path)
	local row3 = { mode = "none" }
	if kind == "count" then
		local cur = math.min(math.max(env.progress, 0), goal)
		row3 = { mode = "bar", ratio = if goal > 0 then cur / goal else 1, count = countText(Format.coins(cur), Format.coins(goal)) }
	elseif kind == "bag" then
		local cap = env.bagCapacity
		local ratio = if cap > 0 then math.clamp(env.bagKg / cap, 0, 1) else 0
		row3 = { mode = "bar", ratio = ratio, count = countText(Format.kg(env.bagKg), Format.kg(cap)) }
	elseif kind == "price" then
		local list = if check.path == "Gear.BagTier" then Config.Bags else Config.Pickaxes
		local item = list[goal]
		if item ~= nil then
			local price = item.priceCoins
			local ratio = if price > 0 then math.clamp(env.coins / price, 0, 1) else 1
			row3 = { mode = "bar", ratio = ratio, count = countText(Format.coins(env.coins), Format.coins(price)) }
		end
	else
		local following = steps[index + 1]
		if following ~= nil then
			row3 = { mode = "text", text = Strings.get("obj.next", { text = textOf(following) }, lang) }
		end
	end
	local guide = step.guide or {}
	local action = { kind = "none" }
	if guide.kind == "shop" then
		action = { kind = "shop", tab = guide.tab, tier = guide.tier, label = Strings.get("obj.open_shop", nil, lang) }
	elseif guide.kind ~= nil and guide.kind ~= "none" then
		action = { kind = "guide", label = Strings.get("guide.toggle", nil, lang) }
	end
	local reward = math.max(0, math.min(step.reward or 0, env.rewardLeft))
	return {
		done = false,
		i = index,
		n = n,
		text = textOf(step),
		badge = Strings.get("obj.header", { i = index, n = n }, lang),
		shortBadge = Strings.get("obj.progress", { cur = index, goal = n }, lang),
		row3 = row3,
		reward = reward,
		action = action,
		step = step,
	}
end

-- 보조 줄(순수). 돌려주는 값: 문구 키, 매개변수(없으면 nil: 줄을 숨긴다)
function Controller._resolveSide(step, resolverTable, Config)
	if step == nil then
		return nil
	end
	local side = step.side
	if side == nil then
		return nil
	end
	if side.requires ~= nil and not Config.isPackageEnabled(side.requires) then
		return nil
	end
	local fn = if side.resolver ~= nil then resolverTable[side.resolver] else nil
	if fn ~= nil then
		local ok, key, params = pcall(fn, step)
		if not ok then
			return nil
		end
		return key, params
	end
	return side.key, side.params
end

-- 카드 높이와 Footer 위치(순수). attrs = 카드 속성 다섯 개, 접힘이면 본문을 숨긴다.
function Controller._layout(attrs, isCollapsed, sideShown)
	if isCollapsed then
		return { height = attrs.HeightCollapsed, body = false }
	end
	if sideShown then
		return { height = attrs.HeightExpanded, footerY = attrs.FooterY, body = true }
	end
	return { height = attrs.HeightExpandedNoSide, footerY = attrs.FooterYNoSide, body = true }
end

-- 전체 완료로 바뀌는 순간인가(순수). 첫 값(known = false)이 이미 완료였으면 false 다.
function Controller._becameDone(known, wasDoneBefore, nowDone)
	return known and not wasDoneBefore and nowDone
end

-- ── 화면 쓰기 ──────────────────────────────────────────────────────
local function readEnv()
	local lib = L()
	local A = lib.Names.Attr
	return {
		lib = lib,
		locale = locale(),
		steps = lib.Config.getObjectives(),
		stepIndex = attrNumber(A.TutorialStep, 1),
		progress = attrNumber(A.TutorialProgress, 0),
		rewardLeft = attrNumber(A.TutorialRewardLeft, 0),
		coins = attrNumber(A.Coins, 0),
		bagKg = attrNumber(A.BagKg, 0),
		bagCapacity = attrNumber(A.BagCapacity, 0),
	}
end

local function tween(instance, seconds, props, style)
	if not animate() or seconds <= 0 then
		for name, value in pairs(props) do
			instance[name] = value
		end
		return nil
	end
	local made = TweenService:Create(instance, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	made:Play()
	return made
end

local function fillLabels()
	local Strings = L().Strings
	local lang = locale()
	for _, inst in ipairs(ui.card:GetDescendants()) do
		if inst:IsA("TextLabel") or inst:IsA("TextButton") then
			local key = inst:GetAttribute("StringKey")
			-- 자리표시가 있거나(obj.header, obj.next) 상황에 따라 바뀌는(guide.toggle) 라벨은 아래 그리기가 채운다
			if type(key) == "string" and key ~= "" and key ~= "obj.header" and key ~= "obj.next" and key ~= "guide.toggle" then
				inst.Text = Strings.get(key, nil, lang)
			end
		end
	end
end

local function cardAttrs()
	local card = ui.card
	return {
		HeightCollapsed = card:GetAttribute("HeightCollapsed"),
		HeightExpanded = card:GetAttribute("HeightExpanded"),
		HeightExpandedNoSide = card:GetAttribute("HeightExpandedNoSide"),
		FooterY = card:GetAttribute("FooterY"),
		FooterYNoSide = card:GetAttribute("FooterYNoSide"),
	}
end

local function setCountWidth(text)
	local width = math.clamp(COUNT_CHAR_W * (utf8.len(text) or #text) + COUNT_GAP, COUNT_MIN_W, COUNT_MAX_W)
	ui.count.Size = UDim2.new(0, width, orig.countSize.Y.Scale, orig.countSize.Y.Offset)
	ui.track.Size = UDim2.new(orig.trackSize.X.Scale, -(width + COUNT_GAP), orig.trackSize.Y.Scale, orig.trackSize.Y.Offset)
end

local function paintChevron()
	if ui.chevronIcon ~= nil then
		ui.chevronIcon.Rotation = if collapsed then 0 else 180
	end
end

local function paintActionChip(model)
	local Colors = L().Theme.Colors
	local action = model.action
	ui.actionChip.Visible = action.kind ~= "none"
	if action.kind == "none" then
		return
	end
	ui.actionLabel.Text = action.label
	local on = action.kind == "shop" or UIState.get("guideOn") == true
	ui.actionChip.BackgroundColor3 = if on then Colors.SkyDeep else Colors.GrayDeep
	ui.actionFace.BackgroundColor3 = if on then Colors.Sky else Colors.Gray
end

-- 접힘·펼침 배치. 접힘은 Header 줄에 '3/9 + 현재 문구 한 줄'(문구 라벨을 Header 줄로 옮기고 글자 14)을 보인다.
local function applyLayout(model, sideShown)
	local card = ui.card
	local attrs = cardAttrs()
	local layout = Controller._layout(attrs, collapsed, sideShown)
	if type(layout.height) == "number" then
		card.Size = UDim2.new(card.Size.X.Scale, card.Size.X.Offset, 0, layout.height)
	end
	paintChevron()
	if layout.body then
		ui.badge.Size = orig.badgeSize
		ui.badge.Text = model.badge
		ui.stepText.Position = orig.stepPos
		ui.stepText.Size = orig.stepSize
		ui.stepText.TextSize = orig.stepTextSize
		ui.stepText.TextWrapped = orig.stepWrapped
		ui.stepText.TextYAlignment = orig.stepYAlign
		ui.footer.Visible = true
		if type(layout.footerY) == "number" then
			ui.footer.Position = UDim2.new(orig.footerPos.X.Scale, orig.footerPos.X.Offset, 0, layout.footerY)
		end
	else
		ui.badge.Size = UDim2.new(0, COLLAPSED_BADGE_W, orig.badgeSize.Y.Scale, orig.badgeSize.Y.Offset)
		ui.badge.Text = model.shortBadge
		-- Face 좌표: Header 왼쪽 + 배지 폭 + 간격에서 시작해 화살표(Chevron) 왼쪽 간격 앞에서 끝난다
		local left = orig.headerLeft + COLLAPSED_BADGE_W + COLLAPSED_GAP
		ui.stepText.Position = UDim2.new(0, left, orig.headerPosY.Scale, orig.headerPosY.Offset)
		ui.stepText.Size = UDim2.new(1, -(left + orig.headerLeft + orig.chevronW + COLLAPSED_GAP), 0, orig.headerHeight)
		ui.stepText.TextSize = COLLAPSED_TEXT_SIZE
		ui.stepText.TextWrapped = false
		ui.stepText.TextYAlignment = Enum.TextYAlignment.Center
		ui.footer.Visible = false
		ui.row3.Visible = false
		ui.sideLine.Visible = false
	end
	return layout
end

local function applyRow3(model, layout)
	ui.row3.Visible = layout.body and model.row3.mode ~= "none"
	local mode = model.row3.mode
	ui.progress.Visible = mode == "bar"
	ui.nextPreview.Visible = mode == "text"
	if mode == "bar" then
		setCountWidth(model.row3.count)
		ui.count.Text = model.row3.count
		local size = UDim2.new(model.row3.ratio, 0, 1, 0)
		if barTween ~= nil then
			barTween:Cancel()
			barTween = nil
		end
		barTween = tween(ui.fill, L().Theme.Motion.BarFill.Tween.Time, { Size = size }, L().Theme.Motion.BarFill.Tween.Style)
	elseif mode == "text" then
		ui.nextPreview.Text = model.row3.text
	end
end

-- 카드 전체를 지금 값으로 그린다.
local function render()
	if ui == nil then
		return nil
	end
	local lib = L()
	local env = readEnv()
	local model = Controller._describe(env)
	local previous = lastModel
	lastModel = model
	-- 보조 줄
	local sideKey, sideParams = nil, nil
	if not model.done then
		sideKey, sideParams = Controller._resolveSide(model.step, resolvers, lib.Config)
	end
	local sideShown = sideKey ~= nil
	if sideShown then
		ui.sideLine.Text = lib.Strings.get(sideKey, sideParams, env.locale)
	end
	ui.sideLine.Visible = sideShown and not collapsed
	-- 문구(새 단계면 오른쪽에서 미끄러져 들어온다)
	local changed = previous == nil or previous.i ~= model.i or previous.done ~= model.done
	ui.stepText.Text = model.text
	local layout = applyLayout(model, sideShown)
	applyRow3(model, layout)
	ui.sideLine.Visible = layout.body and sideShown
	-- 보상 칩, 행동 칩
	local rewardOn = layout.body and model.reward > 0
	ui.rewardChip.Visible = rewardOn
	if rewardOn then
		ui.rewardAmount.Text = "+" .. lib.Format.coins(model.reward)
	end
	paintActionChip(model)
	ui.actionChip.Visible = ui.actionChip.Visible and layout.body
	if changed and previous ~= nil and not collapsed and animate() then
		if slideTween ~= nil then
			slideTween:Cancel()
		end
		local home = ui.stepText.Position
		ui.stepText.Position = UDim2.new(home.X.Scale, home.X.Offset + SLIDE_OFFSET_DP, home.Y.Scale, home.Y.Offset)
		slideTween = tween(ui.stepText, SLIDE_SECONDS, { Position = home }, Enum.EasingStyle.Quart)
	end
	return model
end
Controller._render = render

local function scheduleRender()
	if not schedulable() then
		return
	end
	if renderQueued then
		return
	end
	renderQueued = true
	task.defer(function()
		renderQueued = false
		render()
	end)
end

-- ── 접힘 ───────────────────────────────────────────────────────────
local function setCollapsed(value)
	collapsed = value
	render()
end

local function afterSeconds(seconds, fn)
	if not schedulable() then
		return
	end
	collapseToken += 1
	local token = collapseToken
	task.delay(seconds, function()
		if token == collapseToken then
			fn()
		end
	end)
end

local function onChevron()
	collapseToken += 1 -- 사용자가 직접 바꾸면 자동 접힘·펼침 예약을 취소한다
	tempExpand = false
	theSfx().play("ui_click")
	setCollapsed(not collapsed)
end
Controller._onChevron = onChevron

-- 새 단계가 시작됐다: 접혀 있으면 3초 동안 펼친다
local function onNewStep()
	if collapsed then
		tempExpand = true
		setCollapsed(false)
		afterSeconds(AUTO_EXPAND_SECONDS, function()
			if tempExpand then
				tempExpand = false
				setCollapsed(true)
			end
		end)
	end
end

-- ── 속성 변화 ──────────────────────────────────────────────────────
local function toast(kind, key, params)
	local target = peer("ToastController")
	if target ~= nil and type(target.show) == "function" then
		local ok, err = pcall(target.show, kind, key, params)
		if not ok then
			warn("[SMT][Objective] 토스트 오류 " .. tostring(err))
		end
	end
end

-- TutorialStep 이 바뀐 것을 본다. 조용히 다시 그리고, 전체 완료로 바뀌는 순간에만 toast.soon_zone 을 한 번 부른다.
local function onStepAttribute()
	local lib = L()
	local n = #lib.Config.getObjectives()
	local step = attrNumber(lib.Names.Attr.TutorialStep, 1)
	local nowDone = step > n
	local known = wasDone ~= nil
	if Controller._becameDone(known, wasDone == true, nowDone) then
		toast("banner", "toast.soon_zone")
	end
	local newStep = known and lastStep ~= step
	if newStep then
		if nowDone then
			-- 종료 카드: 펼쳐서 보여 주고 5초 뒤 접는다
			tempExpand = false
			collapsed = false
			afterSeconds(DONE_COLLAPSE_SECONDS, function()
				setCollapsed(true)
			end)
		else
			onNewStep()
		end
	end
	wasDone = nowDone
	lastStep = step
	scheduleRender()
end
Controller._onStepAttribute = onStepAttribute

-- ── 축하 ───────────────────────────────────────────────────────────
-- 흰 띠(좌 -> 우, 0.4초)와 체크 팝. goal 알림이 올 때만 부른다.
local function celebrate()
	if ui == nil then
		return nil
	end
	local lib = L()
	local Theme = lib.Theme
	theSfx().play("goal_done")
	local face = ui.face
	local created = {}
	local clip = nil
	if animate() then
		clip = Instance.new("Frame")
		clip.Name = "CelebrateClip"
		clip.BackgroundTransparency = 1
		clip.BorderSizePixel = 0
		clip.Size = UDim2.fromScale(1, 1)
		clip.ClipsDescendants = true
		clip.Active = false
		clip.ZIndex = 10
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, Theme.Shape.PlateCorner)
		corner.Parent = clip
		local band = Instance.new("Frame")
		band.Name = "Band"
		band.BackgroundColor3 = Theme.Colors.White
		band.BackgroundTransparency = BAND_TRANSPARENCY
		band.BorderSizePixel = 0
		band.Active = false
		band.Size = UDim2.new(0, BAND_WIDTH_DP, 1, 0)
		band.Position = UDim2.new(0, -BAND_WIDTH_DP, 0, 0)
		band.ZIndex = 10
		band.Parent = clip
		clip.Parent = face
		table.insert(created, clip)
		TweenService:Create(band, TweenInfo.new(BAND_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = UDim2.new(1, 0, 0, 0) }):Play()
	end
	local check = lib.IconKit.build("Check", CHECK_SIZE_DP)
	check.Name = "CelebrateCheck"
	check.AnchorPoint = Vector2.new(0.5, 0.5)
	check.Position = UDim2.fromScale(0.5, 0.5)
	check.ZIndex = 11
	if animate() then
		local scale = Instance.new("UIScale")
		scale.Scale = 0.2
		scale.Parent = check
		check.Parent = face
		TweenService:Create(scale, TweenInfo.new(Theme.Motion.PopIn.Tween.Time, Theme.Motion.PopIn.Tween.Style, Theme.Motion.PopIn.Tween.Direction), { Scale = CHECK_POP_SCALE }):Play()
	else
		check.Parent = face
	end
	table.insert(created, check)
	if schedulable() then
		task.delay(CHECK_HOLD_SECONDS, function()
			for _, inst in ipairs(created) do
				if inst.Parent ~= nil then
					inst:Destroy()
				end
			end
		end)
	end
	-- 막대는 가득 채워 보인다(다음 그리기가 새 단계 값으로 바꾼다)
	if lastModel ~= nil and lastModel.row3.mode == "bar" then
		ui.fill.Size = UDim2.new(1, 0, 1, 0)
	end
	return created
end
Controller._celebrate = celebrate

-- Notify 한 건. goal 종류의 step_done 만 축하한다(속성 변화만으로는 축하하지 않는다, W3-10).
local function onNotify(kind, key)
	local lib = L()
	if kind == lib.Names.Notify.goal and key == "toast.step_done" then
		celebrate()
		return true
	end
	return false
end
Controller._onNotify = onNotify

-- ── 행동 칩 ────────────────────────────────────────────────────────
local function onActionChip()
	local model = lastModel
	if model == nil then
		return false
	end
	local action = model.action
	theSfx().play("ui_click")
	if action.kind == "shop" then
		local shop = peer("ShopController")
		if shop ~= nil and type(shop.open) == "function" then
			pcall(shop.open, { tab = action.tab, highlight = action.tier })
			return true
		end
	elseif action.kind == "guide" then
		local settings = peer("SettingsController")
		if settings ~= nil and type(settings.requestSet) == "function" then
			local lib = L()
			local value = if UIState.get("guideOn") == true then 0 else 1
			pcall(settings.requestSet, lib.Names.Setting.Guide, value)
			return true
		end
	end
	return false
end
Controller._onActionChip = onActionChip

-- ── 공개 함수 ──────────────────────────────────────────────────────
-- 보조 줄 리졸버를 등록한다. fn(step) -> (문구 키?, 매개변수?). fn 이 nil 이면 해제한다.
function Controller.registerSideResolver(id, fn)
	if type(id) ~= "string" then
		return
	end
	if fn ~= nil and type(fn) ~= "function" then
		return
	end
	resolvers[id] = fn
	Controller.refreshSide()
end

-- 보조 줄과 카드 높이를 다시 그린다(리졸버 등록·해제, 값이 바뀔 때).
function Controller.refreshSide()
	if ui == nil then
		return
	end
	render()
end

-- ── 화면 찾기 ──────────────────────────────────────────────────────
function Controller._bind(playerGui)
	local hud = playerGui:FindFirstChild("Hud") or playerGui:WaitForChild("Hud", WAIT_GUI_SECONDS)
	local canvas = hud and (hud:FindFirstChild("Canvas") or hud:WaitForChild("Canvas", WAIT_GUI_SECONDS))
	local card = canvas and (canvas:FindFirstChild("ObjectiveCard") or canvas:WaitForChild("ObjectiveCard", WAIT_GUI_SECONDS))
	if card == nil then
		warn("[SMT][Objective] ObjectiveCard 를 찾지 못했다")
		return false
	end
	local face = path(card, "Face")
	local header = path(face, "Header")
	local row3 = path(face, "Row3")
	local footer = path(face, "Footer")
	local refs = {
		card = card,
		face = face,
		header = header,
		badge = path(header, "Badge"),
		chevron = path(header, "Chevron"),
		chevronIcon = path(header, "Chevron", "Icon"),
		chevronHit = path(header, "Chevron", "HitArea"),
		stepText = path(face, "StepText"),
		row3 = row3,
		progress = path(row3, "Progress"),
		track = path(row3, "Progress", "Track"),
		fill = path(row3, "Progress", "Track", "Fill"),
		count = path(row3, "Progress", "Count"),
		nextPreview = path(row3, "NextPreview"),
		sideLine = path(face, "SideLine"),
		footer = footer,
		rewardChip = path(footer, "RewardChip"),
		rewardAmount = path(footer, "RewardChip", "Face", "Amount"),
		actionChip = path(footer, "ActionChip"),
		actionFace = path(footer, "ActionChip", "Face"),
		actionLabel = path(footer, "ActionChip", "Face", "Label"),
		actionHit = path(footer, "ActionChip", "HitArea"),
	}
	for _, name in ipairs(REQUIRED_REFS) do
		if refs[name] == nil then
			warn("[SMT][Objective] 카드 요소가 없다 " .. name)
			return false
		end
	end
	ui = refs
	orig = {
		badgeSize = refs.badge.Size,
		headerLeft = refs.header.Position.X.Offset,
		headerPosY = refs.header.Position.Y,
		headerHeight = refs.header.Size.Y.Offset,
		chevronW = refs.chevron.Size.X.Offset,
		stepPos = refs.stepText.Position,
		stepSize = refs.stepText.Size,
		stepTextSize = refs.stepText.TextSize,
		stepWrapped = refs.stepText.TextWrapped,
		stepYAlign = refs.stepText.TextYAlignment,
		footerPos = refs.footer.Position,
		trackSize = refs.track.Size,
		countSize = refs.count.Size,
	}
	if refs.chevronHit ~= nil then
		table.insert(connections, refs.chevronHit.Activated:Connect(onChevron))
	end
	if refs.actionHit ~= nil then
		table.insert(connections, refs.actionHit.Activated:Connect(onActionChip))
	end
	fillLabels()
	return true
end

function Controller._ui()
	return ui
end

function Controller._reset()
	ui = nil
	libs = nil
	collapsed = false
	tempExpand = false
	lastModel = nil
	lastStep = nil
	wasDone = nil
	collapseToken = 0
	table.clear(resolvers)
end

function Controller._state()
	return { collapsed = collapsed, wasDone = wasDone, lastStep = lastStep }
end

-- ── 수명 주기 ──────────────────────────────────────────────────────
function Controller.Init()
	-- goal 알림은 Init 에서 연결한다(NetClient.on 은 Init 이나 Start 의 양보 전에 잇는다, W3-31).
	-- 카드를 아직 못 잡았으면 축하는 건너뛴다(마지막 값이 아니라 사건이라 기억하지 않는다).
	local lib = L()
	NetClient.on(lib.Names.Remote.Notify, function(kind, key)
		onNotify(kind, key)
	end)
end

function Controller.Start()
	local lib = L()
	started = true
	local playerGui = thePlayerGui()
	if not Controller._bind(playerGui) then
		return
	end
	local player = thePlayer()
	local A = lib.Names.Attr
	-- 첫 값을 직접 읽는다(속성 신호는 같은 값이면 오지 않는다): 접속 때 이미 완료면 토스트와 자동 접힘 없이 그린다
	local n = #lib.Config.getObjectives()
	local step = attrNumber(A.TutorialStep, 1)
	wasDone = step > n
	lastStep = step
	if wasDone then
		collapsed = false
		afterSeconds(DONE_COLLAPSE_SECONDS, function()
			setCollapsed(true)
		end)
	end
	render()
	for _, name in ipairs({ A.TutorialProgress, A.TutorialRewardLeft, A.Coins, A.BagKg, A.BagCapacity }) do
		table.insert(
			connections,
			player:GetAttributeChangedSignal(name):Connect(function()
				scheduleRender()
			end)
		)
	end
	table.insert(
		connections,
		player:GetAttributeChangedSignal(A.TutorialStep):Connect(function()
			onStepAttribute()
		end)
	)
	table.insert(
		connections,
		UIState.changed("locale"):Connect(function()
			fillLabels()
			render()
		end)
	)
	table.insert(
		connections,
		UIState.changed("guideOn"):Connect(function()
			if lastModel ~= nil then
				paintActionChip(lastModel)
			end
		end)
	)
	table.insert(
		connections,
		UIState.changed("lowFx"):Connect(function()
			scheduleRender()
		end)
	)
end

return Controller
