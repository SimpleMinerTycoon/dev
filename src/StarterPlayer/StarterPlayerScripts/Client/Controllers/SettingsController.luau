--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.SettingsController  [T17]
-- 설정 화면(UI 스펙 5.9)과 설정 값 반영. Order 5(다른 컨트롤러의 Init 보다 먼저 UIState 네 값을 맞춘다).
--   UIState 의 lowFx·guideOn·userScale·locale 을 쓰는 곳은 이 컨트롤러 하나뿐이다(W3-33). 다른 컨트롤러는 UIState 로만 읽는다.
--   표시 값 = 사용자가 방금 누른 값(대기 값) > 보냈는데 서버 속성이 아직 안 바뀐 값 > 서버 속성 > Config.Play.Settings 기본값.
--   서버 속성은 로컬에서 쓰지 않는다(계획 4.3 '서버만 쓴다'). 효과음과 채굴 버튼 크기는 서버 속성이 돌아온 뒤(약 1초) 반영된다(W3-33).
--   전송(W3-45·W3-67, 조건 T17-1): SettingsSet(key, 정수)는 그 키의 min~max 정수만 보낸다. 같은 키는 1초 디바운스, 모든 키를 합쳐
--   0.2초 이상 간격, 서버 버킷(5 / 초당 1)을 같은 식으로 세는 로컬 버킷(용량 4)이 비면 찰 때까지 기다린다. 마지막으로 보낸(또는 처음 받은)
--   값과 같으면 보내지 않는다. 접속 때와 패널을 열 때는 보내지 않는다. 판정 로직은 시계를 받는 순수 큐로 뺐다(Controller._newQueue).
--   SideMenu 는 건드리지 않는다(상점·설정 버튼은 T16 HudController 소유). 열기와 닫기는 ModalManager 가 한다. open 함수는 만들지 않는다.
--   requestSet(key, 정수) 는 같은 작업(T17)의 ObjectiveController 가 길 안내 칩에서 쓴다(같은 키를 보내는 길은 이 큐 하나다).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LocalizationService = game:GetService("LocalizationService")
local TweenService = game:GetService("TweenService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)
local NetClient = require(Core.NetClient)
local Sfx = require(Core.Sfx)

local Controller = {}
Controller.Name = "SettingsController"
Controller.Order = 5

-- 시험용 이음매(Edit 자체 점검만 쓴다): player, playerGui, sharedRoot, lib, net, sfx, clock, noTween, noSchedule
Controller._deps = nil

-- UiScale 값 -> UIState.userScale (UI 스펙 5.9: 0 작게 0.9, 1 보통 1.0, 2 크게 1.15). Config 에 없는 표시 배율이라 여기 둔다.
local USER_SCALE = { [0] = 0.9, [1] = 1.0, [2] = 1.15 }

-- 전송 큐 상수. 디바운스는 Config.Play.Ui.settingsDebounceSeconds, 나머지는 W3-45·W3-67(서버 버킷 5 / 초당 1, 로컬 용량은 여유 1을 둔다).
local SEND_GAP_SECONDS = 0.2
local BUCKET_CAPACITY = 4
local BUCKET_REFILL_PER_SECOND = 1
local FALLBACK_DEBOUNCE_SECONDS = 1

local WAIT_GUI_SECONDS = 20
local VERSION_ID_LENGTH = 6 -- game.JobId 앞 6자(W3-43)
local TOGGLE_TWEEN_SECONDS = 0.12 -- UI 스펙 5.9: 탭하면 손잡이가 0.12초 이동한다

-- ── 상태 ───────────────────────────────────────────────────────────
local libs = nil
local queue = nil
local server = {} -- 키 -> 서버 속성 값(숫자)
local awaiting = {} -- 키 -> 보냈지만 속성이 아직 안 바뀐 값
local rows = {} -- 키 -> { key, kind, row, toggle, knob, opts }
local gui = nil -- Settings ScreenGui
local connections = {}
local flushToken = 0
local flushAt = nil
local started = false
local knobTweens = {}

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
		Theme = sharedModule("UI.Theme"),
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

local function locale()
	local value = UIState.get("locale")
	if value == "ko" or value == "en" then
		return value
	end
	return "ko"
end

local function isInt(value)
	return type(value) == "number" and value == value and value % 1 == 0
end

local function settingDefs()
	return L().Config.Play.Settings.keys
end

local function attrName(key)
	local lib = L()
	return lib.Names.Attr.SettingPrefix .. lib.Names.Setting[key]
end

local function readAttr(key)
	local ok, value = pcall(function()
		return thePlayer():GetAttribute(attrName(key))
	end)
	if ok then
		return value
	end
	return nil
end

local function inRange(key, value)
	local def = settingDefs()[key]
	return def ~= nil and isInt(value) and value >= def.min and value <= def.max
end

local function robloxLocale()
	local ok, id = pcall(function()
		return LocalizationService.RobloxLocaleId
	end)
	if ok and type(id) == "string" then
		return id
	end
	return nil
end

-- ── 순수 로직: 보내기 큐(시계를 인자로 받는다) ─────────────────────────
-- cfg = { debounce, gap, capacity, refill, ranges = { [키] = { min, max } } }
-- request(키, 값, 지금)  대기 값을 키별 최신 하나만 둔다. 범위 밖·정수 아님·모르는 키는 거절한다.
-- poll(지금)             보낼 것이 있으면 (키, 값)을 한 번에 하나만 돌려준다. 마지막으로 보낸(또는 처음 받은) 값과 같으면 지운다.
-- nextTime(지금)         다음에 poll 이 무엇을 돌려줄 수 있는 가장 이른 시각(할 일이 없으면 nil)
function Controller._newQueue(cfg)
	local q = {
		pending = {},
		sent = {},
		tokens = cfg.capacity,
		tokenAt = nil,
		lastSendAt = nil,
		sendCount = 0,
	}

	local function refillTo(now)
		if q.tokenAt == nil then
			q.tokenAt = now
			return
		end
		local dt = now - q.tokenAt
		if dt > 0 then
			q.tokens = math.min(cfg.capacity, q.tokens + dt * cfg.refill)
			q.tokenAt = now
		end
	end

	function q:baseline(key, value)
		self.sent[key] = value
	end

	function q:request(key, value, now)
		local range = cfg.ranges[key]
		if range == nil then
			return false, "key"
		end
		if not isInt(value) or value < range.min or value > range.max then
			return false, "range"
		end
		self.pending[key] = { value = value, due = now + cfg.debounce }
		return true
	end

	function q:pendingValue(key)
		local p = self.pending[key]
		if p == nil then
			return nil
		end
		return p.value
	end

	function q:poll(now)
		local bestKey, best = nil, nil
		for key, p in pairs(self.pending) do
			if p.due <= now then
				if self.sent[key] == p.value then
					self.pending[key] = nil
				elseif best == nil or p.due < best.due or (p.due == best.due and key < bestKey) then
					bestKey, best = key, p
				end
			end
		end
		if best == nil then
			return nil
		end
		if self.lastSendAt ~= nil and now - self.lastSendAt < cfg.gap - 1e-9 then
			return nil
		end
		refillTo(now)
		if self.tokens < 1 - 1e-9 then
			return nil
		end
		self.tokens -= 1
		self.lastSendAt = now
		self.sendCount += 1
		self.pending[bestKey] = nil
		self.sent[bestKey] = best.value
		return bestKey, best.value
	end

	function q:nextTime(now)
		local due = nil
		for _, p in pairs(self.pending) do
			if due == nil or p.due < due then
				due = p.due
			end
		end
		if due == nil then
			return nil
		end
		local t = math.max(due, now)
		if self.lastSendAt ~= nil then
			t = math.max(t, self.lastSendAt + cfg.gap)
		end
		local have = self.tokens
		if self.tokenAt ~= nil then
			have = math.min(cfg.capacity, self.tokens + math.max(0, t - self.tokenAt) * cfg.refill)
		end
		if have < 1 then
			t += (1 - have) / cfg.refill
		end
		return t
	end

	return q
end

-- ── 순수 로직: 설정 값 -> UIState 네 값 ───────────────────────────────
-- values = { LowFx, Guide, UiScale, Language } 정수 코드(없으면 기본값), rbxLocale = LocalizationService.RobloxLocaleId
function Controller._derive(values, rbxLocale)
	local Strings = L().Strings
	local scale = USER_SCALE[values.UiScale]
	if scale == nil then
		scale = USER_SCALE[1]
	end
	return {
		lowFx = values.LowFx == 1,
		guideOn = values.Guide == 1,
		userScale = scale,
		locale = Strings.resolveLang(rbxLocale, values.Language),
	}
end

-- 행 하나가 보여 줄 값: 대기 값 > 보냈지만 서버가 아직 안 바꾼 값 > 서버 속성 > 기본값
local function shown(key)
	local value = queue ~= nil and queue:pendingValue(key) or nil
	if value == nil then
		value = awaiting[key]
	end
	if value == nil then
		value = server[key]
	end
	if value == nil then
		local def = settingDefs()[key]
		value = def and def.default or 0
	end
	return value
end
Controller._shown = shown

local function applyDerived()
	local derived = Controller._derive({
		LowFx = shown("LowFx"),
		Guide = shown("Guide"),
		UiScale = shown("UiScale"),
		Language = shown("Language"),
	}, robloxLocale())
	UIState.set("lowFx", derived.lowFx)
	UIState.set("guideOn", derived.guideOn)
	UIState.set("userScale", derived.userScale)
	UIState.set("locale", derived.locale)
end

-- ── 화면 ───────────────────────────────────────────────────────────
local function tweenTo(instance, seconds, props)
	-- 돌고 있던 트윈이 있으면 먼저 멈춘다(바로 쓰는 경우에도 옛 트윈이 값을 되돌리지 않게)
	local old = knobTweens[instance]
	if old ~= nil then
		old:Cancel()
		knobTweens[instance] = nil
	end
	local d = deps()
	if (d and d.noTween) or UIState.get("lowFx") == true or seconds <= 0 then
		for name, value in pairs(props) do
			instance[name] = value
		end
		return
	end
	local tween = TweenService:Create(instance, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	knobTweens[instance] = tween
	tween:Play()
end

local function fillLabels(root, special)
	local Strings = L().Strings
	local lang = locale()
	for _, inst in ipairs(root:GetDescendants()) do
		if inst:IsA("TextLabel") or inst:IsA("TextButton") then
			local key = inst:GetAttribute("StringKey")
			if type(key) == "string" and key ~= "" then
				local args = special and special[key]
				if args ~= false then
					inst.Text = Strings.get(key, args, lang)
				end
			end
		end
	end
end

local function versionArgs()
	local okVersion, version = pcall(function()
		return game.PlaceVersion
	end)
	local okJob, jobId = pcall(function()
		return game.JobId
	end)
	-- JobId 에 0 이 아닌 16진 글자가 없으면(빈 문자열 포함, Studio Play 의 Client) 'studio'. 로딩 화면(LoadingController._versionParts)과 같은 판정이다(W4-41·W4-73)
	local id = if okJob and type(jobId) == "string" and string.find(jobId, "[1-9a-fA-F]") ~= nil then string.sub(jobId, 1, VERSION_ID_LENGTH) else "studio"
	return { ver = tostring(if okVersion then version else 0), id = id }
end

local function refillAll()
	if gui == nil then
		return
	end
	fillLabels(gui, { ["settings.version"] = versionArgs() })
end

local function renderRow(key)
	local row = rows[key]
	if row == nil then
		return
	end
	local Colors = L().Theme.Colors
	local value = shown(key)
	if row.kind == "toggle" then
		local on = value == 1
		row.toggle.BackgroundColor3 = if on then Colors.GreenDeep else Colors.GrayDeep
		row.toggleFace.BackgroundColor3 = if on then Colors.Green else Colors.Gray
		local target = if on then row.knobOn else row.knobOff
		tweenTo(row.knob, TOGGLE_TWEEN_SECONDS, { Position = target })
	else
		for optValue, opt in pairs(row.opts) do
			local face = opt:FindFirstChild("Face")
			if face ~= nil then
				if optValue == value then
					face.BackgroundTransparency = 0
					face.BackgroundColor3 = Colors.Gold
				else
					face.BackgroundTransparency = 1
				end
			end
		end
	end
end

local function renderAllRows()
	for key in pairs(rows) do
		renderRow(key)
	end
end

local function applyRowVisibility()
	local buttonScale = rows.ButtonScale
	if buttonScale ~= nil then
		buttonScale.row.Visible = UIState.get("inputMode") == "Touch"
	end
	local music = rows.Music
	if music ~= nil then
		music.row.Visible = false -- 음악이 생길 때까지 계속 숨긴다(UI 스펙 5.9)
	end
end

-- ── 보내기 ─────────────────────────────────────────────────────────
local function flush()
	local now = clock()
	local key, value = queue:poll(now)
	if key ~= nil then
		awaiting[key] = value
		theNet().fire("SettingsSet", key, value)
	else
		-- 대기 값이 서버 값과 같아 조용히 버려졌을 수 있다: 표시와 UIState 를 서버 값에 맞춘다(그리기만 한다. 전송은 없다, VT17-1)
		applyDerived()
		renderAllRows()
	end
end
Controller._flush = flush

local function scheduleFlush()
	local d = deps()
	if d and d.noSchedule then
		return
	end
	local t = queue:nextTime(clock())
	if t == nil then
		return
	end
	if flushAt ~= nil and flushAt <= t + 1e-3 then
		return
	end
	flushAt = t
	flushToken += 1
	local token = flushToken
	task.delay(math.max(0, t - clock()), function()
		if token ~= flushToken then
			return
		end
		flushAt = nil
		local ok, err = pcall(flush)
		if not ok then
			warn("[SMT][Settings] 전송 오류 " .. tostring(err))
		end
		scheduleFlush()
	end)
end

-- 사용자가 값을 바꿨다: 바로 표시와 UIState 에 반영하고 큐에 넣는다.
--   awaiting 은 여기서 지우지 않는다(앞서 보낸 값의 메아리를 아직 기다리는 중일 수 있다. 같은 값의 메아리가 오면 onAttribute 가 지운다, VFB-2).
local function userChange(key, value)
	if queue == nil then
		return false
	end
	local ok = queue:request(key, value, clock())
	if not ok then
		return false
	end
	applyDerived()
	renderRow(key)
	scheduleFlush()
	return true
end
Controller._userChange = userChange

-- 같은 작업의 ObjectiveController(길 안내 칩)가 쓴다. 키별 범위 안의 정수만 받는다.
function Controller.requestSet(key, value)
	if not started then
		return false
	end
	return userChange(key, value)
end

-- ── 서버 속성이 바뀜 ───────────────────────────────────────────────
local function onAttribute(key)
	local value = readAttr(key)
	if not inRange(key, value) then
		return
	end
	server[key] = value
	-- 보낸 값이 없거나(awaiting 이 nil) 보낸 값이 돌아왔을 때만 맞춘다. 다른 값이면 앞서 보낸 값의 늦은 메아리이고 더 새 값이
	-- 아직 가는 중이다: sent 와 awaiting 을 그대로 두어 다시 누른 값이 버려지거나 표시가 옛 값으로 튀지 않게 한다(VFB-2)
	if awaiting[key] == nil or awaiting[key] == value then
		awaiting[key] = nil
		if queue ~= nil then
			queue:baseline(key, value) -- 서버가 알려 준 값을 '이미 보낸 값'으로 맞춘다(전송은 예약하지 않는다. Init 뒤 늦게 온 속성이 처음 값을 옛 기본값으로 남기지 않게, VT17-1)
		end
	end
	applyDerived()
	renderRow(key)
end
Controller._onAttribute = onAttribute

-- ── 행 만들기와 입력 ───────────────────────────────────────────────
local function bindRows(rowsFolder)
	local lib = L()
	local defs = settingDefs()
	for key in pairs(lib.Names.Setting) do
		local def = defs[key]
		local row = rowsFolder:FindFirstChild("Row_" .. key)
		if row ~= nil and def ~= nil then
			local face = row:FindFirstChild("Face")
			local seg = face and face:FindFirstChild("Seg")
			local toggle = face and face:FindFirstChild("Toggle")
			if seg ~= nil then
				local opts = {}
				for value = def.min, def.max do
					local opt = seg:FindFirstChild("Opt_" .. value)
					if opt ~= nil then
						opts[value] = opt
					end
				end
				rows[key] = { key = key, kind = "seg", row = row, opts = opts }
				for value, opt in pairs(opts) do
					table.insert(
						connections,
						opt.Activated:Connect(function()
							theSfx().play("ui_click")
							userChange(key, value)
						end)
					)
				end
			elseif toggle ~= nil and def.max == 1 and def.min == 0 then
				local toggleFace = toggle:FindFirstChild("Face")
				local knob = toggleFace and toggleFace:FindFirstChild("Knob")
				if toggleFace ~= nil and knob ~= nil then
					local off = knob.Position
					local on = UDim2.new(1, -(knob.Size.X.Offset + off.X.Offset), off.Y.Scale, off.Y.Offset)
					rows[key] = {
						key = key,
						kind = "toggle",
						row = row,
						toggle = toggle,
						toggleFace = toggleFace,
						knob = knob,
						knobOff = off,
						knobOn = on,
					}
					if row:IsA("GuiButton") then
						table.insert(
							connections,
							row.Activated:Connect(function()
								theSfx().play("ui_click")
								userChange(key, if shown(key) == 1 then 0 else 1)
							end)
						)
					end
				end
			end
		end
	end
end
Controller._bindRows = bindRows

-- ── 수명 주기 ──────────────────────────────────────────────────────
local function makeQueue()
	local lib = L()
	local ranges = {}
	for key, def in pairs(settingDefs()) do
		ranges[key] = { min = def.min, max = def.max }
	end
	local debounce = lib.Config.Play.Ui.settingsDebounceSeconds
	if type(debounce) ~= "number" or debounce < 0 then
		debounce = FALLBACK_DEBOUNCE_SECONDS
	end
	return Controller._newQueue({
		debounce = debounce,
		gap = SEND_GAP_SECONDS,
		capacity = BUCKET_CAPACITY,
		refill = BUCKET_REFILL_PER_SECOND,
		ranges = ranges,
	})
end

-- 접속 때 첫 값을 맞춘다. 전송은 일으키지 않는다(Init 이 부른다).
function Controller._initValues()
	queue = makeQueue()
	table.clear(server)
	table.clear(awaiting)
	for key, def in pairs(settingDefs()) do
		local value = readAttr(key)
		if not inRange(key, value) then
			value = def.default
		end
		server[key] = value
		queue:baseline(key, value) -- 처음 받은 값: 같은 값은 보내지 않는다
	end
	applyDerived()
end

function Controller.Init()
	Controller._initValues()
end

-- 화면 참조를 잡고 행을 묶는다(Start 가 부른다. 시험은 사본 PlayerGui 로 부른다).
function Controller._bind(playerGui)
	gui = playerGui:FindFirstChild("Settings") or playerGui:WaitForChild("Settings", WAIT_GUI_SECONDS)
	if gui == nil then
		warn("[SMT][Settings] Settings 화면을 찾지 못했다")
		return false
	end
	local canvas = gui:FindFirstChild("Canvas")
	local panel = canvas and canvas:FindFirstChild("Panel")
	local face = panel and panel:FindFirstChild("Face")
	local rowsFolder = face and face:FindFirstChild("Rows")
	if rowsFolder == nil then
		warn("[SMT][Settings] Rows 를 찾지 못했다")
		return false
	end
	bindRows(rowsFolder)
	applyRowVisibility()
	refillAll()
	renderAllRows()
	return true
end

Controller._applyRowVisibility = applyRowVisibility
Controller._refillAll = refillAll

function Controller._rows()
	return rows
end

function Controller.Start()
	local lib = L()
	if queue == nil then
		queue = makeQueue()
	end
	started = true
	local player = thePlayer()
	-- 속성은 첫 값을 직접 읽은 뒤 변경 신호를 잇는다
	for key in pairs(lib.Names.Setting) do
		onAttribute(key)
		table.insert(
			connections,
			player:GetAttributeChangedSignal(attrName(key)):Connect(function()
				onAttribute(key)
			end)
		)
	end
	table.insert(
		connections,
		UIState.changed("inputMode"):Connect(function()
			applyRowVisibility()
		end)
	)
	table.insert(
		connections,
		UIState.changed("locale"):Connect(function()
			refillAll()
		end)
	)
	table.insert(
		connections,
		UIState.changed("modal"):Connect(function(new)
			if new == "Settings" then
				renderAllRows() -- 열 때 다시 그린다(전송은 없다)
			end
		end)
	)

	Controller._bind(thePlayerGui())
end

return Controller
