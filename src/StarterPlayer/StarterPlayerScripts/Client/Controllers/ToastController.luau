--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.ToastController  [T16]
-- 토스트 큐와 그리기(UI 스펙 5.5.1·5.10.1·5.10.2, 결정 W3-10). Notify(서버)와 show(클라이언트)는 같은 큐를 쓴다.
--   큐 규칙: 동시에 3개(배너 포함), 같은 키는 1.5초 안에 합친다, 우선순위 error > banner > goal > success > warn > info.
--   꽉 찼을 때 더 높은 것이 오면 가장 오래된 낮은 것을 밀어내고, 못 밀어내면 대기열에서 자리를 기다린다.
--   goal 의 중복 구분값은 key 와 params.id 를 같이 쓴다(단계가 다르면 합치지 않는다). 목표 달성 토스트가 판매 영수증과 겹치면 0.6초 미룬다.
--   goal: ToastGoal 템플릿, 제목 toast.step_done, 보상 칩은 params.n > 0 일 때만 켜고 글자는 toast.reward. banner: ToastBanner, 제목 key..'.title'(없으면 key 하나), 부제 key..'.sub'(있을 때만).
--   그 밖: ToastSmall(아이콘은 종류별). registerRenderer(kind, fn)이 있으면 그것이 먼저이고 fn(key, params)가 nil 을 돌려주면 기본 토스트다.
-- 공개: show(kind, key, params?), registerRenderer(kind, fn?). 표시만 한다(서버로 보내는 것 없음).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local Controller = { Name = "ToastController", Order = 12 }
-- 시험용 이음매(Edit 자체 점검만 쓴다): names, config, strings, format, theme, iconKit, uiState, net, sfx, player, playerGui, peers, now
Controller._deps = nil

-- 화면 연출 상수(UI 스펙 절 번호)
local PRIORITY = { error = 6, banner = 5, goal = 4, success = 3, reward = 3, warn = 2, info = 1 } -- 5.10.1 (그 밖의 종류는 info 와 같다)
local PENDING_MAX, PENDING_STALE = 8, 5 -- 대기열 길이와 낡은 것을 버리는 초(스펙에 없어 가정)
local RECEIPT_DEFER = 0.6 -- 5.10.2
local RECEIPT_TOAST_PARAMS_MAX = 8
local KEY_MAX_BYTES = 64
local STACK_WIDTH = 240 -- 6.2 ToastStack 폭
local GROUP_MARGIN_X, GROUP_MARGIN_Y = 16, 8 -- 토스트 판 바깥으로 그려지는 외곽선(3dp)과 배너 팝(1.08배)이 CanvasGroup 에 잘리지 않게 두는 여백(dp)
local EXIT_SECONDS = 0.2 -- 5.10.1 퇴장
local POP_FROM, POP_OVER = 0.6, 1.08 -- 5.5.1 배너 PopIn: 0.6 -> 1.08 -> 1
local CHIP_MIN, CHIP_MAX = 64, 112 -- 보상 칩 폭 범위(글자에 맞춰 늘린다)
local TEMPLATE_BY_KIND = { banner = "ToastBanner", goal = "ToastGoal" }
local SMALL_STYLE = { -- 5.10.1: 바탕색 이름, 글자 색 이름, 아이콘
	info = { "Navy", "White", "Dot" },
	success = { "Green", "Ink", "Check" },
	warn = { "Gold", "Ink", "Alert" },
	error = { "Red", "White", "Alert" },
	reward = { "Gold", "Ink", "Coin" },
}

local M = {}
local S = { ready = false, renderers = {}, seq = 0 }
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

-- ── 큐(순수 로직) ───────────────────────────────────────────
function Controller._priorityOf(kind)
	return PRIORITY[kind] or PRIORITY.info
end

-- 중복 구분값: goal 은 key 와 params.id 를 같이 쓴다
function Controller._dedupeKey(kind, key, params)
	if kind == "goal" then
		return kind .. "|" .. key .. "|" .. tostring(params ~= nil and params.id or "")
	end
	return kind .. "|" .. key
end

-- cfg = { max, dedupe, pendingMax, pendingStale }. 항목 entry = { kind, key, params, dedupeKey, prio? }
function Controller._newQueue(cfg)
	local q = { active = {}, pending = {}, lastAccepted = {}, nextId = 1 }
	local function accept(entry, t)
		entry.shownAt = t
		entry.id = q.nextId
		q.nextId += 1
		q.active[#q.active + 1] = entry
	end
	-- 돌려주는 값: { status = "show"|"evict"|"pending"|"merged", entry?, evicted? }
	function q.push(entry, t)
		entry.prio = entry.prio or Controller._priorityOf(entry.kind)
		local last = q.lastAccepted[entry.dedupeKey]
		if last ~= nil and t - last < cfg.dedupe then
			return { status = "merged" }
		end
		q.lastAccepted[entry.dedupeKey] = t
		if #q.active < cfg.max then
			accept(entry, t)
			return { status = "show", entry = entry }
		end
		local victim, victimIndex = nil, nil
		for index, a in ipairs(q.active) do -- active 는 오래된 것이 앞이다
			if a.prio < entry.prio and (victim == nil or a.prio < victim.prio) then
				victim, victimIndex = a, index
			end
		end
		if victim ~= nil then
			table.remove(q.active, victimIndex)
			accept(entry, t)
			return { status = "evict", entry = entry, evicted = victim }
		end
		entry.queuedAt = t
		local at = #q.pending + 1
		for index, p in ipairs(q.pending) do
			if p.prio < entry.prio then
				at = index
				break
			end
		end
		table.insert(q.pending, at, entry)
		if #q.pending > cfg.pendingMax then
			table.remove(q.pending, #q.pending)
		end
		return { status = "pending" }
	end
	-- 자리가 비면 대기열에서 다음 항목을 꺼낸다(낡은 것은 버린다). 돌려주는 값: 보일 항목 또는 nil
	function q.release(id, t)
		for index, a in ipairs(q.active) do
			if a.id == id then
				table.remove(q.active, index)
				break
			end
		end
		while #q.pending > 0 and #q.active < cfg.max do
			local nextEntry = table.remove(q.pending, 1)
			if t - nextEntry.queuedAt <= cfg.pendingStale then
				accept(nextEntry, t)
				return nextEntry
			end
		end
		return nil
	end
	return q
end

-- 서버가 보낸 params 를 숫자·문자열만 남겨 복사한다(그리는 코드가 표 안의 낯선 값을 믿지 않게)
function Controller._cleanParams(params)
	if type(params) ~= "table" then
		return nil
	end
	local out, count = {}, 0
	for k, v in pairs(params) do
		if type(k) == "string" and #k <= 24 and (type(v) == "number" or (type(v) == "string" and #v <= KEY_MAX_BYTES)) then
			if v == v then
				out[k] = v
				count += 1
				if count >= RECEIPT_TOAST_PARAMS_MAX then
					break
				end
			end
		end
	end
	return out
end

-- ── 만들기(템플릿 복제) ─────────────────────────────────────
local function fitChip(chip, amountLabel, text)
	local width = 0
	local ok, bounds = pcall(function()
		return amountLabel.TextBounds.X
	end)
	if ok and type(bounds) == "number" and bounds > 0 then
		width = bounds
	else
		width = (utf8.len(text) or #text) * amountLabel.TextSize * 0.62
	end
	local chipWidth = math.clamp(math.ceil(width) + 34, CHIP_MIN, CHIP_MAX)
	chip.Size = UDim2.fromOffset(chipWidth, chip.Size.Y.Offset)
end

local function setIcon(slot, name, size, color)
	if slot == nil then
		return
	end
	for _, c in ipairs(slot:GetChildren()) do
		c:Destroy()
	end
	if name == "Dot" then
		local dot = Instance.new("Frame")
		dot.Name = "Dot"
		dot.AnchorPoint = Vector2.new(0.5, 0.5)
		dot.Position = UDim2.fromScale(0.5, 0.5)
		dot.Size = UDim2.fromOffset(10, 10)
		dot.BackgroundColor3 = M.Theme.Colors.Sky
		dot.BorderSizePixel = 0
		local corner = Instance.new("UICorner")
		corner.Name = "Corner"
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = dot
		local stroke = Instance.new("UIStroke")
		stroke.Name = "Stroke"
		stroke.Color = M.Theme.Colors.Ink
		stroke.Thickness = M.Theme.Shape.ChipStroke
		stroke.Parent = dot
		dot.Parent = slot
		return
	end
	local icon = M.IconKit.build(name, size, color)
	icon.Position = UDim2.fromScale(0, 0)
	icon.Parent = slot
end

-- 종류별 토스트 한 장을 만든다. templates = Toasts.Templates. 돌려주는 값: (GuiObject, 높이dp). 아직 부모가 없다.
function Controller._build(templates, kind, key, params)
	local C = M.Theme.Colors
	local custom = S.renderers[kind]
	if custom ~= nil then
		local ok, made = pcall(custom, key, params)
		if ok and typeof(made) == "Instance" and made:IsA("GuiObject") then
			local height = if made.Size.Y.Offset > 0 then made.Size.Y.Offset else 56
			return made, height
		end
	end
	local name = TEMPLATE_BY_KIND[kind] or "ToastSmall"
	local template = templates:FindFirstChild(name)
	if template == nil then
		return nil, 0
	end
	local clone = template:Clone()
	local face = clone:FindFirstChild("Face")
	local height = template.Size.Y.Offset
	if name == "ToastGoal" then
		local title = face:FindFirstChild("Title")
		title.Text = T(key, params)
		local chip = face:FindFirstChild("RewardChip")
		local n = if params ~= nil and type(params.n) == "number" then params.n else 0
		chip.Visible = n > 0
		if n > 0 then
			local amount = chip.Face.Amount
			local text = T("toast.reward", { n = M.Format.coins(n) })
			amount.Text = text
			fitChip(chip, amount, text)
			title.Size = UDim2.new(1, -(chip.Size.X.Offset + 56 + 10), 1, 0)
		end
	elseif name == "ToastBanner" then
		local red = key == "toast.bag_full"
		local colorName = if red then "Red" else "Gold"
		clone.BackgroundColor3 = C[colorName .. "Deep"]
		face.BackgroundColor3 = C[colorName]
		local title, sub = face:FindFirstChild("Title"), face:FindFirstChild("Sub")
		title.Text = if M.Strings.has(key .. ".title") then T(key .. ".title", params) else T(key, params)
		local hasSub = M.Strings.has(key .. ".sub")
		sub.Visible = hasSub
		if hasSub then
			sub.Text = T(key .. ".sub", params)
		else
			title.Position = UDim2.new(0, 56, 0.5, 0)
			title.AnchorPoint = Vector2.new(0, 0.5)
		end
		if not red then
			title.TextColor3, sub.TextColor3 = C.Ink, C.Ink
			for _, label in ipairs({ title, sub }) do
				local stroke = label:FindFirstChildOfClass("UIStroke")
				if stroke ~= nil then
					stroke.Transparency = 1
				end
			end
			setIcon(face:FindFirstChild("Icon"), "Spark", 36)
			face.Icon.Size = UDim2.fromOffset(36, 36)
		end
	else
		local style = SMALL_STYLE[kind] or SMALL_STYLE.info
		clone.BackgroundColor3 = C[style[1] .. "Deep"]
		face.BackgroundColor3 = C[style[1]]
		local text = face:FindFirstChild("Text")
		text.Text = T(key, params)
		text.TextColor3 = C[style[2]]
		local iconColor = nil
		if style[3] == "Check" then
			iconColor = C.White
		end
		setIcon(face:FindFirstChild("Icon"), style[3], 16, iconColor)
	end
	clone.Visible = true
	return clone, height
end

-- ── 화면 ────────────────────────────────────────────────────
local function sizeFor(entry)
	local ui = M.Config.Play.Ui
	return if entry.kind == "banner" then ui.bannerSeconds else ui.toastSeconds
end

local function layoutRank(kind)
	if kind == "banner" then
		return 1
	elseif kind == "goal" then
		return 2
	end
	return 3
end

local presentNext

local function dismiss(entry)
	if entry.dismissed then
		return
	end
	entry.dismissed = true
	local holder, group = entry.holder, entry.group
	local function finish()
		if holder ~= nil then
			holder:Destroy()
		end
		local nextEntry = S.queue.release(entry.id, now())
		if nextEntry ~= nil then
			presentNext(nextEntry)
		end
	end
	if holder == nil or holder.Parent == nil or group == nil then
		finish()
		return
	end
	local m = M.Theme.Motion.SlideDown.Exit
	local seconds = if lowFx() then M.Theme.Motion.Modal.LowFxFade else EXIT_SECONDS
	local tween = play(group, TweenInfo.new(seconds, m.Style, m.Direction), { GroupTransparency = 1 }, "fade")
	tween.Completed:Connect(finish)
end

function presentNext(entry)
	local content, height = Controller._build(S.templates, entry.kind, entry.key, entry.params)
	if content == nil then
		local nextEntry = S.queue.release(entry.id, now())
		if nextEntry ~= nil then
			presentNext(nextEntry)
		end
		return
	end
	S.seq += 1
	-- holder = 쌓기 칸(투명 Frame, 크기가 목록 배치에 쓰인다). 그 안의 group(CanvasGroup)은 사방으로 여백만큼 더 커서 판의 외곽선과 배너 팝이 잘리지 않는다.
	local holder = Instance.new("Frame")
	holder.Name = "Toast_" .. entry.id
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Size = UDim2.fromOffset(STACK_WIDTH, height)
	holder.LayoutOrder = layoutRank(entry.kind) * 100000 + S.seq
	local group = Instance.new("CanvasGroup")
	group.Name = "Group"
	group.BackgroundTransparency = 1
	group.BorderSizePixel = 0
	group.Position = UDim2.fromOffset(-GROUP_MARGIN_X, -GROUP_MARGIN_Y)
	group.Size = UDim2.new(1, 2 * GROUP_MARGIN_X, 1, 2 * GROUP_MARGIN_Y)
	group.GroupTransparency = 1
	content.AnchorPoint = Vector2.new(0.5, 0.5)
	content.Position = UDim2.fromScale(0.5, 0.5)
	content.Parent = group
	group.Parent = holder
	holder.Parent = S.stack
	entry.holder, entry.group = holder, group
	local low = lowFx()
	local enter = M.Theme.Motion.SlideDown.Enter
	if low then
		play(group, TweenInfo.new(M.Theme.Motion.Modal.LowFxFade), { GroupTransparency = 0 }, "fade")
	elseif entry.kind == "banner" then
		-- 배너는 PopIn: 0.6 -> 1.08 -> 1 (UI 스펙 5.5.1)
		local pop = Instance.new("UIScale")
		pop.Name = "Pop"
		pop.Scale = POP_FROM
		pop.Parent = content
		play(group, TweenInfo.new(0.15), { GroupTransparency = 0 }, "fade")
		local up = play(pop, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = POP_OVER }, "pop")
		up.Completed:Connect(function()
			play(pop, TweenInfo.new(0.1), { Scale = 1 }, "pop")
		end)
	else
		content.Position = UDim2.new(0.5, 0, 0.5, M.Theme.Motion.SlideDown.Offset)
		play(group, TweenInfo.new(enter.Time, enter.Style, enter.Direction), { GroupTransparency = 0 }, "fade")
		play(content, TweenInfo.new(enter.Time, enter.Style, enter.Direction), { Position = UDim2.fromScale(0.5, 0.5) }, "slide")
	end
	if entry.kind == "goal" then
		M.Sfx.play("goal_done")
	elseif entry.kind == "error" then
		M.Sfx.play("ui_deny")
	end
	task.delay(sizeFor(entry), function()
		dismiss(entry)
	end)
end

local function push(entry)
	if not S.ready then
		S.early = S.early or {}
		if #S.early < PENDING_MAX then
			S.early[#S.early + 1] = entry
		end
		return
	end
	local result = S.queue.push(entry, now())
	if result.status == "evict" then
		dismiss(result.evicted)
	end
	if result.status == "show" or result.status == "evict" then
		presentNext(entry)
	end
end

-- 목표 달성 토스트가 같은 순간의 판매 영수증과 겹치면 0.6초 미룬다(UI 스펙 5.10.2)
local function receiptBusy()
	local receipt = peer("SellReceipt")
	if receipt ~= nil and receipt.isShowing ~= nil then
		local ok, busy = pcall(receipt.isShowing)
		return ok and busy == true
	end
	return false
end

function Controller.show(kind, key, params)
	if type(kind) ~= "string" or type(key) ~= "string" or key == "" or #key > KEY_MAX_BYTES then
		return false
	end
	local clean = Controller._cleanParams(params)
	local entry = { kind = kind, key = key, params = clean, dedupeKey = Controller._dedupeKey(kind, key, clean) }
	if kind == "goal" and receiptBusy() then
		task.delay(RECEIPT_DEFER, function()
			push(entry)
		end)
		return true
	end
	push(entry)
	return true
end

function Controller.registerRenderer(kind, fn)
	if type(kind) ~= "string" then
		return
	end
	S.renderers[kind] = if type(fn) == "function" then fn else nil
end

function Controller.Init()
	loadModules()
	M.Sfx.register("goal_done", "rbxasset://sounds/action_jump.mp3", { volume = 0.5, pitch = 1.3 })
	M.Sfx.register("ui_deny", "rbxasset://sounds/action_jump_land.mp3", { volume = 0.4, pitch = 0.7 })
	local ui = M.Config.Play.Ui
	S.queue = Controller._newQueue({ max = ui.toastMax, dedupe = ui.toastDedupe, pendingMax = PENDING_MAX, pendingStale = PENDING_STALE })
	-- Notify(서버)는 show 와 같은 큐다. 연결은 Init 에서 한다(그 전에 온 것은 NetClient 가 쌓아 둔다)
	M.Net.on(M.Names.Remote.Notify, function(kind, key, params)
		Controller.show(kind, key, params)
	end)
end

function Controller.Start()
	local d = Controller._deps
	local player = if d ~= nil and d.player ~= nil then d.player else Players.LocalPlayer
	local playerGui = if d ~= nil and d.playerGui ~= nil then d.playerGui else player:WaitForChild("PlayerGui", 5)
	local gui = playerGui ~= nil and (playerGui:FindFirstChild("Toasts") or playerGui:WaitForChild("Toasts", 5))
	if not gui then
		warn("[SMT][Toast] Toasts 화면을 찾지 못했다")
		return
	end
	S.templates = gui:FindFirstChild("Templates")
	local canvas = gui:FindFirstChild("Canvas")
	S.stack = canvas ~= nil and canvas:FindFirstChild("ToastStack")
	if S.templates == nil or not S.stack then
		warn("[SMT][Toast] Toasts 요소를 찾지 못했다")
		return
	end
	S.ready = true
	local early = S.early
	S.early = nil
	if early ~= nil then
		for _, entry in ipairs(early) do
			push(entry)
		end
	end
end

return Controller
