--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.LoadingController  [T16]
-- 로딩 화면(UI 스펙 5.10.3, 결정 W3-38·W3-68). Early = true 라 Client.Main 이 가장 먼저 시작한다. 서버로 아무것도 보내지 않고 남의 컨트롤러를 부르지 않는다.
--   닫힘 조건 = 속성 DataLoaded true + 캐릭터에 HumanoidRootPart + 시작 뒤 최소 1초(Config.Play.Ui.loadingMinSeconds). 0.4초 페이드 뒤 Loading.Enabled = false.
--   안전망 둘: 닫는 연출이 오류여도 pcall 밖에서 Enabled = false 로 끝난다. DataLoaded 를 본 뒤 5초가 지나면 강제로 닫는다(연출 없이 닫는 독립 타이머가 하나 더 있다).
--   10초(loadingSlowSeconds)가 넘으면 SlowLabel 을 켠다. 팁 loading.tip.1~4 를 3초마다 돌린다. 버전 글자는 settings.version 틀(키 정의는 T17).
-- '로딩 중' 판정은 PlayerGui.Loading.Enabled == true 다. 채굴 입력 억제는 T15 의 입력 컨트롤러가 이 값을 직접 읽는다(이 컨트롤러는 그것을 부르지 않는다).
-- 맨 위에서는 서비스만 얻는다. Init 은 양보하지 않고, Start 는 곧 돌아온다(기다리는 일은 task.spawn 안에서 한다).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Controller = { Name = "LoadingController", Order = 1, Early = true }
-- 시험용 이음매(Edit 자체 점검만 쓴다): now, player, playerGui, names, config, strings, uiState, scaler, wait
Controller._deps = nil

-- 화면 연출 상수(UI 스펙 5.10.3). Config.Play.Ui 에 없는 값은 여기 둔다.
local FADE_SECONDS = 0.4
local FORCE_AFTER_DATA = 5 -- 결정 W3-38
local TIP_SECONDS = 3
local TIP_COUNT = 4
local POLL_SECONDS = 0.1
local WAIT_MODULE_SECONDS = 10
local WAIT_GUI_SECONDS = 30
local LATE_POLL_SECONDS = 0.5 -- Loading 화면이 WAIT_GUI_SECONDS 넘게 늦을 때 다시 찾는 간격
local SPIN_SECONDS = 0.6 -- 동전이 한 번 납작해지는 시간(왕복 1.2초)
local FALLBACK_MIN_SECONDS = 1 -- Config 를 못 읽을 때만
local FALLBACK_SLOW_SECONDS = 10

local state = { closed = false, armed = false }
local started = false

local function now()
	local d = Controller._deps
	if d ~= nil and d.now ~= nil then
		return d.now()
	end
	return os.clock()
end

-- ── 순수 판정(Edit 자체 점검이 직접 부른다) ──────────────────
-- s = { startAt, dataAt(DataLoaded 를 처음 본 시각 또는 nil), hasRoot }. 돌려주는 값: "wait" | "close" | "force"
function Controller._decide(s, t, minSeconds, forceAfter)
	if s.dataAt == nil then
		return "wait"
	end
	if s.hasRoot and t - s.startAt >= minSeconds then
		return "close"
	end
	if t - s.dataAt >= forceAfter then
		return "force"
	end
	return "wait"
end

function Controller._tipIndex(elapsed)
	return math.floor(math.max(elapsed, 0) / TIP_SECONDS) % TIP_COUNT + 1
end

function Controller._slowVisible(elapsed, slowSeconds)
	return elapsed >= slowSeconds
end

-- 닫기: 연출(fadeFn)이 오류여도 pcall 밖에서 Enabled = false 로 끝난다
function Controller._closeGui(gui, fadeFn)
	if fadeFn ~= nil then
		local ok, err = pcall(fadeFn, gui)
		if not ok then
			warn("[SMT][Loading] 닫는 연출 오류: " .. tostring(err))
		end
	end
	gui.Enabled = false
end

-- Loading 화면을 찾는다. WAIT_GUI_SECONDS 안에 없으면 경고를 남기고 생길 때까지 0.5초마다 다시 찾는다(첫 스폰이 늦는 드문 경우에도 닫는 주체가 남게 한다).
-- PlayerGui 가 없어지면 nil. waitFn 은 시험용 이음매(기본 task.wait).
function Controller._findGui(playerGui, waitFn)
	local gui = playerGui:FindFirstChild("Loading") or playerGui:WaitForChild("Loading", WAIT_GUI_SECONDS)
	if gui ~= nil then
		return gui
	end
	warn("[SMT][Loading] Loading 화면이 아직 없다. 생길 때까지 기다린다")
	waitFn = waitFn or task.wait
	while playerGui.Parent ~= nil do
		waitFn(LATE_POLL_SECONDS)
		gui = playerGui:FindFirstChild("Loading")
		if gui ~= nil then
			return gui
		end
	end
	return nil
end

-- id = JobId 앞 6자. JobId 에 0 이 아닌 16진 글자가 하나도 없으면(빈 문자열 포함) 'studio'(W3-43, W4-73: Studio Play 의 Client JobId 는 0 으로만 된 GUID 다). 앞 6자가 아니라 JobId 전체로 본다.
-- 설정 꼬리(SettingsController.versionArgs, 짝 행 C4-11b)도 같은 규칙이다.
function Controller._versionParts(placeVersion, jobId)
	local id = string.sub(tostring(jobId or ""), 1, 6)
	if string.find(tostring(jobId or ""), "[1-9a-fA-F]") == nil then
		id = "studio"
	end
	return tostring(placeVersion), id
end

-- ── 화면 ────────────────────────────────────────────────────
local function collectFade(root)
	local list = {}
	local function add(inst, prop)
		list[#list + 1] = { inst = inst, prop = prop, from = inst[prop] }
	end
	if root.BackgroundTransparency < 1 then
		add(root, "BackgroundTransparency")
	end
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("GuiObject") then
			if d.BackgroundTransparency < 1 then
				add(d, "BackgroundTransparency")
			end
			if d:IsA("TextLabel") or d:IsA("TextButton") then
				add(d, "TextTransparency")
			end
		elseif d:IsA("UIStroke") then
			add(d, "Transparency")
		end
	end
	return list
end

local function fadeOut(gui)
	local backdrop = gui:FindFirstChild("Canvas") and gui.Canvas:FindFirstChild("Backdrop")
	if backdrop == nil then
		return
	end
	local list = collectFade(backdrop)
	local t0 = os.clock()
	while true do
		local a = math.clamp((os.clock() - t0) / FADE_SECONDS, 0, 1)
		for _, item in ipairs(list) do
			item.inst[item.prop] = item.from + (1 - item.from) * a
		end
		if a >= 1 then
			break
		end
		RunService.Heartbeat:Wait()
	end
end

local function fill(gui, ctx)
	local backdrop = gui:FindFirstChild("Canvas") and gui.Canvas:FindFirstChild("Backdrop")
	if backdrop == nil then
		return
	end
	local Strings, locale = ctx.Strings, ctx.locale()
	local wordmark = backdrop:FindFirstChild("Wordmark")
	local sub = wordmark and wordmark:FindFirstChild("SubLabel")
	if sub ~= nil then
		sub.Text = Strings.get("loading.brand", nil, locale)
	end
	local slow = backdrop:FindFirstChild("SlowLabel")
	if slow ~= nil then
		slow.Text = Strings.get("loading.slow", nil, locale)
	end
	local version = backdrop:FindFirstChild("VersionLabel")
	if version ~= nil then
		local ver, id = Controller._versionParts(game.PlaceVersion, game.JobId)
		if Strings.has("settings.version") then
			version.Text = Strings.get("settings.version", { ver = ver, id = id }, locale)
		else
			version.Text = "v" .. ver .. " · " .. id
		end
	end
end

local function startSpinner(backdrop)
	local spinner = backdrop:FindFirstChild("Spinner")
	local ratio = spinner and spinner:FindFirstChildOfClass("UIAspectRatioConstraint")
	if ratio == nil then
		return nil
	end
	local info = TweenInfo.new(SPIN_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
	local tween = TweenService:Create(ratio, info, { AspectRatio = 0.1 })
	tween:Play()
	return tween
end

local function loadContext(player)
	local d = Controller._deps
	local ctx = {}
	local shared = nil
	local function get(key, finder)
		if d ~= nil and d[key] ~= nil then
			return d[key]
		end
		if shared == nil then
			shared = ReplicatedStorage:WaitForChild("Shared", WAIT_MODULE_SECONDS)
		end
		if shared == nil then
			return nil
		end
		local module = finder(shared)
		if module == nil then
			return nil
		end
		local ok, value = pcall(require, module)
		return if ok then value else nil
	end
	ctx.Names = get("names", function(s)
		return s:WaitForChild("Names", WAIT_MODULE_SECONDS)
	end)
	ctx.Config = get("config", function(s)
		return s:WaitForChild("Config", WAIT_MODULE_SECONDS)
	end)
	ctx.Strings = get("strings", function(s)
		return s:WaitForChild("Strings", WAIT_MODULE_SECONDS)
	end)
	ctx.scaler = get("scaler", function(s)
		local ui = s:WaitForChild("UI", WAIT_MODULE_SECONDS)
		return ui and ui:WaitForChild("UIScaler", WAIT_MODULE_SECONDS)
	end)
	if d ~= nil and d.uiState ~= nil then
		ctx.UIState = d.uiState
	else
		local core = script.Parent.Parent:FindFirstChild("Core")
		local module = core and core:FindFirstChild("UIState")
		local ok, value = pcall(require, module)
		ctx.UIState = if module ~= nil and ok then value else nil
	end
	ctx.locale = function()
		local ok, value = pcall(function()
			return ctx.UIState.get("locale")
		end)
		return if ok and (value == "ko" or value == "en") then value else "ko"
	end
	ctx.player = player
	return ctx
end

local function run()
	local d = Controller._deps
	local player = if d ~= nil and d.player ~= nil then d.player else Players.LocalPlayer
	local startAt = now()
	local ctx = loadContext(player)
	local dataAttr = if ctx.Names ~= nil then ctx.Names.Attr.DataLoaded else "DataLoaded"
	local minSeconds, slowSeconds = FALLBACK_MIN_SECONDS, FALLBACK_SLOW_SECONDS
	if ctx.Config ~= nil then
		minSeconds = ctx.Config.Play.Ui.loadingMinSeconds
		slowSeconds = ctx.Config.Play.Ui.loadingSlowSeconds
	end
	local playerGui = if d ~= nil and d.playerGui ~= nil then d.playerGui else player:WaitForChild("PlayerGui", WAIT_GUI_SECONDS)
	local gui = if playerGui ~= nil then Controller._findGui(playerGui, if d ~= nil then d.wait else nil) else nil
	if gui == nil then
		warn("[SMT][Loading] Loading 화면을 찾지 못했다")
		return
	end
	local backdrop = gui:FindFirstChild("Canvas") and gui.Canvas:FindFirstChild("Backdrop")

	-- 로딩 화면의 배율부터 맞춘다(UIScaler 는 UIState 만 읽고 클라이언트 모듈을 요구하지 않는다)
	if ctx.scaler ~= nil and ctx.UIState ~= nil then
		pcall(ctx.scaler.bind, ctx.UIState, { playerGui = playerGui })
	end
	if ctx.Strings ~= nil then
		pcall(fill, gui, ctx)
		if ctx.UIState ~= nil then
			ctx.UIState.changed("locale"):Connect(function()
				pcall(fill, gui, ctx)
			end)
		end
	end
	local spinner = if backdrop ~= nil then startSpinner(backdrop) else nil

	local s = { startAt = startAt, dataAt = nil, hasRoot = false }
	local lastTip = 0
	while not state.closed and gui.Parent ~= nil do
		local ok, err = pcall(function()
			local t = now()
			if s.dataAt == nil and player:GetAttribute(dataAttr) == true then
				s.dataAt = t
				-- 독립 타이머: 위 루프가 멈춰도 DataLoaded 뒤 (5초 + 페이드) 안에는 화면이 꺼진다
				if not state.armed then
					state.armed = true
					task.delay(FORCE_AFTER_DATA + FADE_SECONDS + 1, function()
						if gui.Parent ~= nil and gui.Enabled then
							gui.Enabled = false
						end
						state.closed = true
					end)
				end
			end
			local character = player.Character
			s.hasRoot = character ~= nil and character:FindFirstChild("HumanoidRootPart") ~= nil
			local elapsed = t - startAt
			if ctx.Strings ~= nil and backdrop ~= nil then
				local tipLabel = backdrop:FindFirstChild("TipLabel")
				local index = Controller._tipIndex(elapsed)
				if tipLabel ~= nil and index ~= lastTip then
					lastTip = index
					tipLabel.Text = ctx.Strings.get("loading.tip." .. index, nil, ctx.locale())
				end
				local slow = backdrop:FindFirstChild("SlowLabel")
				if slow ~= nil then
					slow.Visible = Controller._slowVisible(elapsed, slowSeconds)
				end
			end
			local verdict = Controller._decide(s, t, minSeconds, FORCE_AFTER_DATA)
			if verdict ~= "wait" then
				state.closed = true
				if spinner ~= nil then
					spinner:Cancel()
				end
				Controller._closeGui(gui, fadeOut)
			end
		end)
		if not ok then
			warn("[SMT][Loading] 반복 오류: " .. tostring(err))
		end
		if not state.closed then
			task.wait(POLL_SECONDS)
		end
	end
	if gui.Parent ~= nil and gui.Enabled and state.closed then
		gui.Enabled = false
	end
end

function Controller.Init()
	state.closed = false
	state.armed = false
end

function Controller.Start()
	if started then
		return
	end
	started = true
	task.spawn(function()
		local ok, err = pcall(run)
		if not ok then
			warn("[SMT][Loading] 오류, 안전망으로 닫는다: " .. tostring(err))
			-- 오류 뒤에도 갇히지 않게: DataLoaded 를 기다렸다가 닫는다(모듈 없이 속성 이름만 쓴다)
			local player = Players.LocalPlayer
			local deadline = os.clock() + 120
			while os.clock() < deadline and player:GetAttribute("DataLoaded") ~= true do
				task.wait(0.25)
			end
			task.wait(1)
			local gui = player:FindFirstChildOfClass("PlayerGui") and player.PlayerGui:FindFirstChild("Loading")
			if gui ~= nil then
				gui.Enabled = false
			end
		end
	end)
end

return Controller
