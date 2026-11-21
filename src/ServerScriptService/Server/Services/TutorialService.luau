--!nonstrict
-- ServerScriptService.Server.Services.TutorialService  [T14]  Order 90
-- 목표(튜토리얼) 진행·보상·건너뛰기·표 전환과 길 안내(F4)를 서버가 맡는다. 근거: 계획 4.4·4.10·6.1·6.2, 웨이브 3 결정 W3-10·11·14·19·20, T14 절.
--   판정: 프로필 경로(check.path >= atLeast)만 본다. 경로 해석기는 '.'으로 쪼개 표를 인덱싱할 뿐이고 없는 키는 0이다.
--         속성·Humanoid·Tool·클라이언트 값은 읽지 않는다. notify(player, event)의 event 값은 재평가 신호일 뿐이라 판정에 쓰지 않는다.
--   연쇄: 한 번의 동기 호출 안에서 StepIndex가 단계 수 + 1이 되거나 미완료 단계를 만날 때까지 돈다(상한 단계 수 + 2). 단계마다 TX이고 경로를 다시 읽는다.
--   완료 TX: Rewarded[단계 id] = true -> pay = min(reward, 누계 상한 - RewardedCoins) -> RewardedCoins += pay -> pay > 0이면 EconomyService.add(pay, "Tutorial").
--            add가 실패하면 같은 블록에서 원래 값으로 되돌리고(단계도 그대로) 다음 평가에서 다시 시도한다. 이미 Rewarded인 단계는 지급 0으로 넘긴다(id별 1회).
--   건너뛰기: 미완료 단계의 skip 조건이 맞으면 보상 없이 Rewarded만 쓰고 다음 단계로 넘긴다.
--   표 전환: 접속 때와 활성 표 id가 바뀔 때 같은 코드를 쓴다. 저장된 Ladder가 활성 표 id와 다르면 StepIndex를 새 표에서 Rewarded에 없는 첫 단계로 다시 잡는다.
--            Ladder가 빈 문자열이면 새 프로필의 첫 기록이다(전환이 아니다). 전환 뒤 이어지는 연쇄는 조용히 처리한다(알림 없음, 완료는 비트 catchup).
--   알림과 비트는 모두 쓰기 블록이 끝난 뒤에 한다: 정상 완료 = Notify('goal', 'toast.step_done', { n, id, i, total }) + 비트 goal,
--            건너뛰기 = Notify('info', 'goal.skip') + 비트 skip, 조용한 연쇄 = 알림 없이 비트만(완료 catchup, 건너뛰기 skip). 완료·건너뛰기·전환 뒤 requestSave.
--   속성 5개(TutorialStep, TutorialProgress, TutorialRewardLeft, GuideKind, GuideTarget)는 이 서비스만 쓰고 값이 바뀔 때만 쓴다.
--   안내(F4): 서버가 HRP 위치·노드 표·ZoneService 표로 계산한다. 2초마다(task.spawn 루프)와 NodeService.onBroken(그 플레이어의 대상이 깨졌을 때)에 고친다.
--   훅은 양보하지 않는다. 프로필은 사건이 난 자리에서 바로 쓰고 OnPlayerLeaving·OnShutdown에서 쓰지 않는다. 이 모듈은 시계를 쓰지 않는다.
--   단계 id는 코드에 없다: 9단계·14단계 모두 Config의 데이터만으로 돈다.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TutorialService = {}
TutorialService.Name = "TutorialService"
TutorialService.Order = 90

-- 시험용 이음매(Edit 자체 점검만 쓴다. 다른 모듈은 쓰지 않는다): names, config, tablesPlay, log, fire, enforcement
TutorialService._deps = nil

-- 지역 상수. 1주 차는 존 1뿐이다(T14 절 (가) 8). 아래 셋은 원본(Server.Tables.Play.Tutorial, Config.Tutorial)을 못 읽을 때만 쓰는 대비 값이다.
local GUIDE_ZONE = 1
local DEFAULT_REFRESH_SECONDS = 2
local DEFAULT_MOVE_EPSILON = 3
local DEFAULT_REWARD_CAP = 100
local ZERO = Vector3.zero

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = setmetatable({}, { __mode = "k" }) -- player -> { busy, published, guideKind, guideTarget, guideNodeId }
local running = true -- 안내 루프가 도는 동안 true. OnShutdown에서 끈다
local override = nil -- QA(tutorialSwitch)만 정한다: nil | "Base9" | "Ladder14"

-- 이음매와 늦은 require ----------------------------------------------------------------

local function dep(depName, loader)
	local d = TutorialService._deps
	if d and d[depName] ~= nil then
		return d[depName]
	end
	return loader()
end

-- 같은 서버의 서비스가 아닌 모듈(늦은 require). 없거나 불러오기에 실패하면 nil. 사본 폴더에서 불러와도 오류가 나지 않는다.
local function late(folderName, moduleName)
	local server = script.Parent.Parent
	local folder = server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
	end
	return nil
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

local function tablesPlay()
	return dep("tablesPlay", function()
		return late("Tables", "Play")
	end)
end

-- 남의 서비스는 Init으로 받은 레지스트리로만 부른다(최상위에서 require하지 않는다)
local function service(serviceName)
	if S == nil then
		return nil
	end
	return S[serviceName]
end

local function logModule()
	return dep("log", function()
		return late("Core", "Log")
	end)
end

local function logError(message, fields)
	local Log = logModule()
	if Log == nil then
		return
	end
	pcall(function()
		Log.get("Tutorial"):error(message, fields)
	end)
end

local function logWarn(message, fields)
	local Log = logModule()
	if Log == nil then
		return
	end
	pcall(function()
		Log.get("Tutorial"):warn(message, fields)
	end)
end

-- F5 비트. Log.beat가 TestLog.beat를 부른다(TestLog를 따로 부르지 않는다).
local function beat(player, beatName, id)
	local Log = logModule()
	if Log ~= nil then
		pcall(Log.beat, player, beatName, id)
	end
end

-- 클라이언트에 Notify를 보낸다. 서버가 정한 문자열 키와 숫자만 싣는다.
local function notifyClient(player, notifyType, textKey, params)
	local send = dep("fire", function()
		local remotes = late("Net", "Remotes")
		return remotes and remotes.fire or nil
	end)
	if send == nil then
		return
	end
	local remote = names().Remote.Notify
	if params ~= nil then
		pcall(send, player, remote, notifyType, textKey, params)
	else
		pcall(send, player, remote, notifyType, textKey)
	end
end

local function signalGuardError(player)
	local enforcement = dep("enforcement", function()
		return late("Security", "Enforcement")
	end)
	if enforcement ~= nil then
		pcall(enforcement.signal, player, "GUARD_ERROR", "TutorialGuide")
	end
end

-- 프로필 ------------------------------------------------------------------------------

-- 활성 프로필 데이터. 없거나 종료 중이면 nil이고, 호출한 쪽은 아무것도 바꾸지 않고 오류·신호 없이 끝낸다.
local function dataOf(player)
	local dataService = service("DataService")
	if dataService == nil then
		return nil
	end
	local ok, data = pcall(dataService.getData, player)
	if ok and type(data) == "table" then
		return data
	end
	return nil
end

local function requestSave(player)
	local dataService = service("DataService")
	if dataService ~= nil then
		pcall(dataService.requestSave, player, "Tutorial")
	end
end

-- 튜토리얼 지급 누계 상한(Config.Tutorial.rewardCoins, 100)
local function rewardCap()
	local ok, value = pcall(function()
		return config().Tutorial.rewardCoins
	end)
	if ok and type(value) == "number" and value == value and value >= 0 then
		return math.floor(value)
	end
	return DEFAULT_REWARD_CAP
end

-- 안내 갱신 주기(초)와 좌표를 다시 쓰는 최소 이동(스터드). 값은 쓸 때마다 Server.Tables.Play.Tutorial에서 읽는다.
local function guideTuning()
	local seconds, epsilon = DEFAULT_REFRESH_SECONDS, DEFAULT_MOVE_EPSILON
	local ok, tutorial = pcall(function()
		return tablesPlay().Tutorial
	end)
	if ok and type(tutorial) == "table" then
		if type(tutorial.guideRefreshSeconds) == "number" and tutorial.guideRefreshSeconds > 0 then
			seconds = tutorial.guideRefreshSeconds
		end
		if type(tutorial.guideMoveEpsilon) == "number" and tutorial.guideMoveEpsilon >= 0 then
			epsilon = tutorial.guideMoveEpsilon
		end
	end
	return seconds, epsilon
end

-- 지금 쓰는 목표 표와 그 표의 id("Base9" | "Ladder14"). QA가 덮어쓴 값이 있으면 그것을 쓴다.
local function activeSteps()
	local cfg = config()
	if override == "Base9" then
		return cfg.Play.Objectives, "Base9"
	end
	if override == "Ladder14" then
		local package = cfg.Package
		local ladder = if type(package) == "table" then package.ObjectiveLadder else nil
		if type(ladder) == "table" and type(ladder.steps) == "table" then
			return ladder.steps, "Ladder14"
		end
	end
	return cfg.getObjectives(), cfg.getObjectivesId()
end

-- 평가 ---------------------------------------------------------------------------------

-- 프로필 경로의 값. '.'으로 쪼개 표를 인덱싱할 뿐이다(loadstring·전역 표·환경 함수 없음). 없는 키나 숫자가 아닌 값은 0이다.
local function readPath(data, path)
	if type(path) ~= "string" then
		return 0
	end
	local node = data
	for part in string.gmatch(path, "[^%.]+") do
		if type(node) ~= "table" then
			return 0
		end
		node = node[part]
	end
	if type(node) == "number" and node == node and node ~= math.huge and node ~= -math.huge then
		return node
	end
	return 0
end

local function reachedAtLeast(rule, data)
	if type(rule) ~= "table" or type(rule.atLeast) ~= "number" then
		return false
	end
	return readPath(data, rule.path) >= rule.atLeast
end

-- 프로필 Tutorial 표를 읽을 수 있는 모양으로 맞춘다(새니타이저가 이미 보장한다. 이 서비스가 쓰는 칸이라 여기서도 방어한다)
local function tutorialOf(data)
	local t = data.Tutorial
	if type(t) ~= "table" then
		t = {}
		data.Tutorial = t
	end
	if type(t.Rewarded) ~= "table" then
		t.Rewarded = {}
	end
	if type(t.StepIndex) ~= "number" or t.StepIndex ~= t.StepIndex then
		t.StepIndex = 1
	end
	if type(t.RewardedCoins) ~= "number" or t.RewardedCoins ~= t.RewardedCoins then
		t.RewardedCoins = 0
	end
	if type(t.Ladder) ~= "string" then
		t.Ladder = ""
	end
	if type(t.Completed) ~= "boolean" then
		t.Completed = false
	end
	return t
end

local function clampIndex(t, total)
	local index = math.clamp(math.floor(t.StepIndex), 1, total + 1)
	t.StepIndex = index
	t.Completed = index > total
end

-- 접속 때와 활성 표 id가 바뀔 때 같은 코드를 쓴다. 돌려주는 값: "first"(새 프로필의 첫 기록), "switched"(표 전환), "same".
local function applyLadder(data, steps, ladderId)
	local t = tutorialOf(data)
	local total = #steps
	if t.Ladder == "" then
		t.Ladder = ladderId
		clampIndex(t, total)
		return "first"
	end
	if t.Ladder == ladderId then
		clampIndex(t, total)
		return "same"
	end
	local first = total + 1
	for i = 1, total do
		if t.Rewarded[steps[i].id] ~= true then
			first = i
			break
		end
	end
	t.StepIndex = first
	t.Completed = first > total
	t.Ladder = ladderId
	return "switched"
end

-- 지급액 = min(단계 보상, 누계 상한 - 지금까지 받은 누계). 정수이고 0 이상이다.
local function rewardFor(step, paid, cap)
	local reward = step.reward
	if type(reward) ~= "number" or reward ~= reward then
		return 0
	end
	local pay = math.min(math.floor(reward), math.floor(cap - paid))
	if pay < 0 then
		return 0
	end
	return pay
end

-- 연쇄 평가. add(amount)는 코인 지급을 맡은 함수이고 { ok = true, ... } 표를 돌려줘야 지급으로 센다.
-- 돌려주는 값: events = { { kind = "goal" | "skip", id, i, pay } }(처리한 순서), addFailed(지급 실패로 멈췄나)
local function cascade(data, steps, cap, add)
	local t = tutorialOf(data)
	local total = #steps
	local events = {}
	local addFailed = false
	for _ = 1, total + 2 do
		local index = t.StepIndex
		local step = steps[index]
		if step == nil then
			break
		end
		local id = step.id
		if reachedAtLeast(step.check, data) then
			local pay = 0
			local failed = false
			-- ===== TX BEGIN (yield 금지) =====
			if t.Rewarded[id] ~= true then
				local paidBefore = t.RewardedCoins
				t.Rewarded[id] = true
				pay = rewardFor(step, paidBefore, cap)
				t.RewardedCoins = paidBefore + pay
				if pay > 0 then
					local ok, result = pcall(add, pay)
					if not ok or type(result) ~= "table" or result.ok ~= true then
						t.Rewarded[id] = nil
						t.RewardedCoins = paidBefore
						pay = 0
						failed = true
					end
				end
			end
			if not failed then
				t.StepIndex = index + 1
				t.Completed = index + 1 > total
			end
			-- ===== TX END =====
			if failed then
				addFailed = true
				break
			end
			events[#events + 1] = { kind = "goal", id = id, i = index, pay = pay }
		elseif step.skip ~= nil and reachedAtLeast(step.skip, data) then
			-- ===== TX BEGIN (yield 금지) =====
			t.Rewarded[id] = true
			t.StepIndex = index + 1
			t.Completed = index + 1 > total
			-- ===== TX END =====
			events[#events + 1] = { kind = "skip", id = id, i = index, pay = 0 }
		else
			break
		end
	end
	return events, addFailed
end

-- 알림과 비트(쓰기 블록이 끝난 뒤). quiet(표 전환 뒤의 조용한 연쇄)이면 알림 없이 비트만 남긴다.
local function flush(player, steps, events, quiet)
	local N = names()
	local total = #steps
	for _, event in ipairs(events) do
		if event.kind == "goal" then
			if quiet then
				beat(player, "catchup", event.id)
			else
				notifyClient(player, N.Notify.goal, "toast.step_done", { n = event.pay, id = event.id, i = event.i, total = total })
				beat(player, "goal", event.id)
			end
		else
			if not quiet then
				notifyClient(player, N.Notify.info, "goal.skip", nil)
			end
			beat(player, "skip", event.id)
		end
	end
end

-- 속성 ---------------------------------------------------------------------------------

-- 값이 바뀔 때만 쓴다(마지막으로 쓴 값을 st.published에 둔다)
local function setAttr(player, st, attributeName, value)
	if st.published[attributeName] ~= value then
		st.published[attributeName] = value
		player:SetAttribute(attributeName, value)
	end
end

-- TutorialStep, TutorialProgress(현재 단계 경로의 값, 다 끝났으면 0), TutorialRewardLeft(누계 상한 - 받은 누계)
local function publish(player, st, data, steps)
	local A = names().Attr
	local t = tutorialOf(data)
	local step = steps[t.StepIndex]
	local progress = 0
	if step ~= nil and type(step.check) == "table" then
		progress = readPath(data, step.check.path)
	end
	setAttr(player, st, A.TutorialStep, t.StepIndex)
	setAttr(player, st, A.TutorialProgress, progress)
	setAttr(player, st, A.TutorialRewardLeft, math.max(0, rewardCap() - t.RewardedCoins))
end

-- 안내 ---------------------------------------------------------------------------------

-- 안내 한 번의 선택(순수 함수). guide = 단계의 guide 표(모든 단계를 마친 뒤에는 마지막 단계의 after 표),
-- position = 서버가 읽은 HRP 위치, maxUnlocked = 프로필 Zones.MaxUnlocked, svc = { findNearest, getMerchantPosition, getPortalPosition, getMarker }.
-- 돌려주는 값: 안내 종류, 좌표(Vector3), 대상 노드 id(node이고 노드를 찾았을 때만). shop·none·point는 Vector3.zero이고
-- 좌표를 구하지 못하면 none과 Vector3.zero다(포탈 좌표가 없을 때 포함).
local function pickGuide(guide, position, maxUnlocked, svc)
	local GK = names().GuideKind
	local guideType = if type(guide) == "table" then guide.kind else nil
	if guideType == GK.node then
		local record = nil
		if svc.findNearest ~= nil then
			record = svc.findNearest(position, { zone = GUIDE_ZONE, band = guide.band, oreId = guide.ore, aliveOnly = true })
		end
		if record ~= nil and record.cframe ~= nil then
			return GK.node, record.cframe.Position, record.id
		end
		local marker = nil
		if guide.fallbackKey ~= nil and svc.getMarker ~= nil then
			marker = svc.getMarker(GUIDE_ZONE, guide.fallbackKey)
		end
		if marker ~= nil then
			return GK.node, marker, nil
		end
	elseif guideType == GK.merchant then
		local where = if svc.getMerchantPosition ~= nil then svc.getMerchantPosition(GUIDE_ZONE) else nil
		if where ~= nil then
			return GK.merchant, where, nil
		end
	elseif guideType == GK.portal then
		local where = if svc.getPortalPosition ~= nil then svc.getPortalPosition(maxUnlocked + 1) else nil
		if where ~= nil then
			return GK.portal, where, nil
		end
	elseif guideType == GK.shop then
		return GK.shop, ZERO, nil
	end
	return GK.none, ZERO, nil
end

-- 지금 안내해야 할 guide 표: 현재 단계의 guide, 모든 단계를 마쳤으면 마지막 단계의 after
local function guideFor(data, steps)
	local step = steps[tutorialOf(data).StepIndex]
	if step ~= nil then
		return step.guide
	end
	local last = steps[#steps]
	if last ~= nil then
		return last.after
	end
	return nil
end

-- GuideKind와 GuideTarget을 쓴다. 종류가 바뀌거나 좌표가 지난번 쓴 값에서 guideMoveEpsilon 이상 움직였을 때만 쓴다.
-- 쓰려는 좌표가 지난번 쓴 값과 같으면(예: shop에서 none으로, 둘 다 Vector3.zero) 종류만 바뀌어도 GuideTarget은 다시 쓰지 않는다.
local function writeGuide(player, st, guideType, target, guideNodeId)
	local A = names().Attr
	local _, epsilon = guideTuning()
	local typeChanged = st.guideKind ~= guideType
	local moved = st.guideTarget == nil or (target - st.guideTarget).Magnitude >= epsilon
	if (typeChanged or moved) and target ~= st.guideTarget then
		st.guideTarget = target
		player:SetAttribute(A.GuideTarget, target)
	end
	if typeChanged then
		st.guideKind = guideType
		player:SetAttribute(A.GuideKind, guideType)
	end
	st.guideNodeId = guideNodeId
end

-- 한 플레이어의 안내를 다시 계산한다. 기준은 서버가 읽은 그 플레이어의 HRP 위치이고, 없으면 건너뛴다.
local function refreshGuide(player, st, dataArg)
	local data = dataArg or dataOf(player)
	local playerService = service("PlayerService")
	if data == nil or playerService == nil then
		return
	end
	local parts = playerService.getParts(player)
	if parts == nil or parts.root == nil then
		return
	end
	local steps = activeSteps()
	local maxUnlocked = 1
	if type(data.Zones) == "table" and type(data.Zones.MaxUnlocked) == "number" then
		maxUnlocked = data.Zones.MaxUnlocked
	end
	local nodes = service("NodeService")
	local zones = service("ZoneService")
	local svc = {
		findNearest = nodes and nodes.findNearest,
		getMerchantPosition = zones and zones.getMerchantPosition,
		getPortalPosition = zones and zones.getPortalPosition,
		getMarker = zones and zones.getMarker,
	}
	local guideType, target, guideNodeId = pickGuide(guideFor(data, steps), parts.root.Position, maxUnlocked, svc)
	writeGuide(player, st, guideType, target, guideNodeId)
end

local function safeRefresh(player, st, data)
	local ok, err = pcall(refreshGuide, player, st, data)
	if not ok then
		logError("guide refresh failed", { uid = player.UserId, err = string.sub(tostring(err), 1, 200) })
	end
end

-- 한 번의 안내 갱신 틱(양보 없음). 플레이어마다 pcall로 격리하고 실패하면 GUARD_ERROR 신호와 로그를 남긴다.
local function refreshAll()
	local list = {}
	for player in pairs(states) do
		list[#list + 1] = player
	end
	for _, player in ipairs(list) do
		local st = states[player]
		if st ~= nil then
			local ok, err = pcall(refreshGuide, player, st, nil)
			if not ok then
				logError("guide loop failed", { uid = player.UserId, err = string.sub(tostring(err), 1, 200) })
				signalGuardError(player)
			end
		end
	end
end

-- 안내 루프(Start가 task.spawn으로 띄운다). 훅 본문이 아니라서 여기서만 task.wait를 쓴다.
local function guideLoop()
	while running do
		local seconds = guideTuning()
		task.wait(seconds)
		if not running then
			break
		end
		pcall(refreshAll)
	end
end

-- 그 플레이어의 대상 노드가 깨졌으면 바로 다시 계산한다(NodeService.onBroken 핸들러. 양보 없음)
local function onNodeBroken(node)
	local brokenId = if type(node) == "table" then node.id else nil
	if brokenId == nil then
		return
	end
	for player, st in pairs(states) do
		if st.guideNodeId == brokenId then
			safeRefresh(player, st, nil)
		end
	end
end

local function connectBroken(nodes)
	local signal = if type(nodes) == "table" then nodes.onBroken else nil
	if type(signal) ~= "table" or type(signal.Connect) ~= "function" then
		return false
	end
	signal:Connect(onNodeBroken)
	return true
end

-- 한 번의 동기 처리 ------------------------------------------------------------------------

-- (표 전환) -> 연쇄 -> 쓰기 블록이 끝난 뒤의 알림·비트·속성·저장. 접속(OnPlayerReady), 사건(notify), QA 표 전환이 모두 이 길을 지난다.
local function runLocked(player, st, data, withLadder)
	local steps, ladderId = activeSteps()
	local mode = "same"
	if withLadder then
		mode = applyLadder(data, steps, ladderId)
	end
	local quiet = mode == "switched"
	local events, addFailed = cascade(data, steps, rewardCap(), function(amount)
		local economy = service("EconomyService")
		if economy == nil then
			return nil
		end
		return economy.add(player, amount, "Tutorial")
	end)
	-- 여기부터는 모두 쓰기 블록이 끝난 뒤다
	flush(player, steps, events, quiet)
	publish(player, st, data, steps)
	if #events > 0 or quiet then
		requestSave(player)
		safeRefresh(player, st, data)
	end
	if addFailed then
		logError("reward add failed", { uid = player.UserId })
	end
	return { mode = mode, events = events, addFailed = addFailed, quiet = quiet }
end

-- 플레이어마다 재진입 가드를 둔다. 프로필이 없으면(종료 중 포함) 아무것도 바꾸지 않고 nil을 돌려준다.
local function run(player, withLadder, dataArg)
	local st = states[player]
	if st == nil or st.busy then
		return nil
	end
	local data = dataArg or dataOf(player)
	if data == nil then
		return nil
	end
	st.busy = true
	local ok, result = pcall(runLocked, player, st, data, withLadder)
	st.busy = false
	if not ok then
		logError("evaluate failed", { uid = player.UserId, err = string.sub(tostring(result), 1, 200) })
		return nil
	end
	return result
end

-- QA(Studio 전용) -----------------------------------------------------------------------

-- IsStudio 판정을 값으로 받는 순수 형태라 Edit 점검이 비 Studio를 흉내 낼 수 있다
local function setStepCore(isStudio, player, stepIndex)
	if not isStudio then
		return { ok = false, code = "Denied" }
	end
	local st = states[player]
	local data = dataOf(player)
	if st == nil or data == nil then
		return { ok = false, code = "NotLoaded" }
	end
	local steps = activeSteps()
	if type(stepIndex) ~= "number" or stepIndex ~= math.floor(stepIndex) or stepIndex < 1 or stepIndex > #steps + 1 then
		return { ok = false, code = "BadArgs" }
	end
	-- StepIndex와 Completed만 옮긴다. Rewarded·RewardedCoins는 건드리지 않는다(같은 보상을 두 번 받지 않는지 보려고)
	local t = tutorialOf(data)
	t.StepIndex = stepIndex
	t.Completed = stepIndex > #steps
	publish(player, st, data, steps)
	safeRefresh(player, st, data)
	return { ok = true, stepIndex = stepIndex }
end

local function switchLadderCore(isStudio, player, ladderId)
	if not isStudio then
		return { ok = false, code = "Denied" }
	end
	if ladderId ~= "Base9" and ladderId ~= "Ladder14" then
		return { ok = false, code = "BadArgs" }
	end
	if ladderId == "Ladder14" then
		local package = config().Package
		local ladder = if type(package) == "table" then package.ObjectiveLadder else nil
		if type(ladder) ~= "table" or type(ladder.steps) ~= "table" or #ladder.steps == 0 then
			return { ok = false, code = "Unavailable" }
		end
	end
	local data = dataOf(player)
	if states[player] == nil or data == nil then
		return { ok = false, code = "NotLoaded" }
	end
	override = ladderId
	-- 활성 표 id가 바뀌었으므로 서버의 모든 플레이어에게 접속 때와 같은 전환 코드를 돈다
	local everyone = {}
	for other in pairs(states) do
		everyone[#everyone + 1] = other
	end
	local mine = nil
	for _, other in ipairs(everyone) do
		local result = run(other, true, nil)
		if other == player then
			mine = result
		end
	end
	local t = tutorialOf(data)
	return {
		ok = true,
		ladder = ladderId,
		switched = mine ~= nil and mine.mode == "switched",
		stepIndex = t.StepIndex,
	}
end

-- 서비스 틀 ----------------------------------------------------------------------------------

function TutorialService.Init(registry)
	S = registry
end

function TutorialService.Start()
	local economy = service("EconomyService")
	if economy == nil or type(economy.add) ~= "function" then
		error("TutorialService: EconomyService.add를 찾지 못했다")
	end
	if not connectBroken(service("NodeService")) then
		logWarn("NodeService.onBroken missing", {})
	end
	running = true
	task.spawn(guideLoop)
end

function TutorialService.OnPlayerReady(player, data)
	if type(data) ~= "table" then
		return
	end
	local A = names().Attr
	local GK = names().GuideKind
	local st = { busy = false, published = {}, guideKind = GK.none, guideTarget = ZERO, guideNodeId = nil }
	states[player] = st
	-- 안내 속성의 첫 값. HRP를 읽을 수 있으면 아래 safeRefresh가 바로 고친다. 나머지 셋은 run이 첫 값을 발행한다.
	player:SetAttribute(A.GuideKind, st.guideKind)
	player:SetAttribute(A.GuideTarget, st.guideTarget)
	run(player, true, data)
	safeRefresh(player, st, data)
end

function TutorialService.OnCharacterReady(player)
	local st = states[player]
	if st ~= nil then
		safeRefresh(player, st, nil)
	end
end

function TutorialService.OnPlayerLeaving(player)
	states[player] = nil
end

function TutorialService.OnShutdown()
	running = false
end

-- 공개 함수 ----------------------------------------------------------------------------------

-- 재평가 신호. event(mine, sell, buy, coins)는 판정에 쓰지 않고 어떤 값이 와도 프로필 경로를 다시 본다.
function TutorialService.notify(player, event)
	run(player, false, nil)
end

-- 지금 쓰는 목표 표(읽기 전용)
function TutorialService.getObjectives()
	local steps = activeSteps()
	return steps
end

function TutorialService.currentStep(player)
	local data = dataOf(player)
	if data == nil then
		return nil
	end
	local steps = activeSteps()
	return steps[tutorialOf(data).StepIndex]
end

-- Studio 전용(QA.Commands.Tutorial이 부른다). 첫 줄에서 IsStudio가 거짓이면 아무것도 하지 않는다.
function TutorialService.qaSetStep(player, stepIndex)
	if not RunService:IsStudio() then
		return { ok = false, code = "Denied" }
	end
	return setStepCore(true, player, stepIndex)
end

function TutorialService.qaSwitchLadder(player, ladderId)
	if not RunService:IsStudio() then
		return { ok = false, code = "Denied" }
	end
	return switchLadderCore(true, player, ladderId)
end

-- 시험용 이음매(Edit 자체 점검만 쓴다): 순수 함수와 한 틱
TutorialService._readPath = readPath
TutorialService._applyLadder = applyLadder
TutorialService._cascade = cascade
TutorialService._pickGuide = pickGuide
TutorialService._refreshAll = refreshAll
TutorialService._connectBroken = connectBroken
TutorialService._setStepCore = setStepCore
TutorialService._switchLadderCore = switchLadderCore

return TutorialService
