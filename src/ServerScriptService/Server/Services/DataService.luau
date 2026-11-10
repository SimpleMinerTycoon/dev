--!nonstrict
-- ServerScriptService.Server.Services.DataService  [T03]  Order 10
-- ProfileStore 세션 · 로드 · 종료 · 저장 요청(계획 4.4 '데이터 [T03]', 4.10 접속·퇴장·종료, 보안 기준 §6, SB-DT-01~13).
--
-- 이 모듈이 지키는 것
--  * IsStudio()가 거짓이면 Live 스토어만 쓴다. Mock·Dev 스토어를 만드는 코드는 openStudioStore 한 함수 안에만 있고,
--    그 함수는 Init의 `if isStudio then` 분기에서만 부른다(함수 첫 줄에서도 한 번 더 막는다). QA 플래그 속성은 Studio일 때만 읽는다.
--  * 라이브의 접근 실패 · nil · 90초 초과는 모두 일반 문구 킥이다. 빈 데이터로 진행하지 않고 Mock으로 물러서지도 않는다(PR-03).
--  * ProfileStore는 Init에서만 require한다. 소스는 바꾸지 않고, 상수는 AUTO_SAVE_PERIOD 하나만 Init에서 한 번 맞춘다(SB-DT-12).
--    세션 인수 시점을 정하는 나머지 상수는 ProfileStore 기본값 그대로다. 세션을 강제로 가져오는 옵션은 쓰지 않는다.
--  * 핸들러 안에서 DataStore를 부르지 않는다. 저장 요청은 task.spawn(profile.Save, profile)로 양보 없이 띄운다(SB-DT-11).
--  * finalize는 양보 없이 플레이어당 1회다. release와 profile.OnLastSave 어느 쪽이 먼저 불러도 한 번만 돈다.
--    단계마다 pcall로 격리하고 오류는 Log.error로 남긴다. release는 finalize 성패와 무관하게 EndSession을 부른다(NR-02).
--  * 프로필 크기(1MB 경보)는 Sanitizer.sizeOf로 직접 센다. 부팅 줄(Log.boot)은 부르지 않는다(Main이 getMode와 Tables.Data로 채운다).
--  * 퇴장 처리(release)는 PlayerService와 Main의 onClose가 부른다. 이 모듈은 PlayerRemoving을 직접 듣지 않는다
--    (OnPlayerLeaving 훅들이 끝나기 전에 finalize가 돌지 않게).
--
-- 시험용 이음매(Edit 자체 점검만 쓴다, 3장 규칙 7): DataService._deps = { 모듈 이름 = 가짜 모듈, isStudio = false, getAttr = fn,
--   setGlobalAttr = fn, clock = fn, delay = fn, sizeAlert = 숫자, isShuttingDown = fn }.
--   isStudio는 조이기만 한다(false로 라이브를 흉내 낼 수 있고, 라이브에서 true로 바꿔도 소용없다).
--
-- 다른 모듈(Log · Enforcement · JoinLimit · SecLog · SessionMetrics · TestLog · Clock · Services)은 함수 안에서 늦게 찾는다
-- (웨이브 1 병렬 작업이라 아직 없을 수 있고, 최상위 require 순서 의존을 만들지 않는다). 없으면 그 단계만 건너뛴다.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Server = script.Parent.Parent -- ServerScriptService.Server
local ProfileTemplate = require(Server.Data.ProfileTemplate)
local Migrations = require(Server.Data.Migrations)
local Sanitizer = require(Server.Data.Sanitizer)
local DataTable = require(Server.Tables.Data)

local DataService = {}
DataService.Name = "DataService"
DataService.Order = 10
DataService._deps = {}

local KICK_KEY = "kick.generic" -- 모든 킥은 사유를 밝히지 않는 일반 문구다(SB-EF-05)
local ATTR_MODE = "DataMode" -- 값은 Shared.Names.Attr.DataMode와 같다(T10에서 대조)
local ATTR_CRITICAL = "DataCritical" -- 값은 Shared.Names.Attr.DataCritical과 같다
local LOG_CATEGORY = "Data"

local registry = nil
local inited = false
local mode = nil -- "Live" | "Mock" | "Dev" (Init에서 정한다)
local store = nil -- 이 모드의 스토어 객체
local PS = nil -- ProfileStore 모듈(Init에서 require)
local devResolved = true -- Dev 모드만 false로 시작한다(Studio API 접근 확인 전)
local records = {} -- [player] = { profile, userId, finalized, releasing, ended, noKick, lastSaveAt, pending, saveTimer }
local loading = {} -- [player] = true (loadAsync 진행 중)
local lazyCache = {}

---------------------------------------------------------------- 도우미

local function trunc(v, n)
	return string.sub(tostring(v), 1, n)
end

local function deepCopy(v, depth)
	if type(v) ~= "table" then
		return v
	end
	depth = depth or 0
	if depth > 32 then
		error("deepCopy: table nested too deep")
	end
	local c = {}
	for k, x in pairs(v) do
		c[k] = deepCopy(x, depth + 1)
	end
	return c
end

-- 다른 작업의 모듈을 늦게 찾는다. 이음매(_deps)가 먼저다. 찾았다가 require가 실패하면 한 번만 경고하고 이후엔 없는 것으로 본다.
local function lazy(folderName, moduleName)
	local injected = DataService._deps[moduleName]
	if injected ~= nil then
		return injected
	end
	local cached = lazyCache[moduleName]
	if cached ~= nil then
		return cached or nil
	end
	local folder = Server:FindFirstChild(folderName)
	local inst = folder and folder:FindFirstChild(moduleName)
	if inst ~= nil and inst:IsA("ModuleScript") then
		local ok, res = pcall(require, inst)
		if ok then
			lazyCache[moduleName] = res
			return res
		end
		lazyCache[moduleName] = false
		warn("[SMT][Data][W] module require failed name=" .. moduleName .. " err=" .. trunc(res, 160))
	end
	return nil
end

local function service(name)
	if type(registry) ~= "table" then
		return nil
	end
	local s = registry[name]
	if s ~= nil then
		return s
	end
	if type(registry.get) == "function" then
		local ok, v = pcall(registry.get, name)
		if ok then
			return v
		end
	end
	return nil
end

local function fieldText(fields)
	if type(fields) ~= "table" then
		return ""
	end
	local keys = {}
	for k in pairs(fields) do
		keys[#keys + 1] = tostring(k)
	end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		parts[#parts + 1] = k .. "=" .. tostring(fields[k])
	end
	return " " .. table.concat(parts, " ")
end

-- Core.Log가 없을 때(점검용)의 대체 로거. 경고·오류만 낸다.
local fallbackLogger = {}
function fallbackLogger:debug() end
function fallbackLogger:info() end
function fallbackLogger:warn(msg, fields)
	warn("[SMT][" .. LOG_CATEGORY .. "][W] " .. msg .. fieldText(fields))
end
function fallbackLogger:error(msg, fields)
	warn("[SMT][" .. LOG_CATEGORY .. "][E] " .. msg .. fieldText(fields))
end

local function log()
	local Log = lazy("Core", "Log")
	if Log ~= nil and type(Log.get) == "function" then
		local ok, logger = pcall(Log.get, LOG_CATEGORY)
		if ok and logger ~= nil then
			return logger
		end
	end
	return fallbackLogger
end

-- 이음매는 조이기만 한다: false로 라이브를 흉내 낼 수 있지만, 라이브에서 true로 바꿔도 Studio가 되지 않는다.
local function envIsStudio()
	if DataService._deps.isStudio == false then
		return false
	end
	return RunService:IsStudio()
end

local function readServerAttr(name) -- Studio 분기에서만 부른다
	local f = DataService._deps.getAttr
	if f ~= nil then
		return f(name)
	end
	return ServerStorage:GetAttribute(name)
end

local function setGlobalAttr(name, value)
	local f = DataService._deps.setGlobalAttr
	if f ~= nil then
		f(name, value)
		return
	end
	if ReplicatedStorage:GetAttribute(name) ~= value then
		ReplicatedStorage:SetAttribute(name, value)
	end
end

local function now()
	local f = DataService._deps.clock
	if f ~= nil then
		return f()
	end
	return os.clock()
end

local function gameClock() -- 게임 시계(QA 시간 이동 반영). JoinLimit이 쓴다
	local Clock = lazy("Core", "Clock")
	if Clock ~= nil and type(Clock.now) == "function" then
		local ok, v = pcall(Clock.now)
		if ok and type(v) == "number" then
			return v
		end
	end
	return os.clock()
end

local function isShuttingDown()
	local custom = DataService._deps.isShuttingDown
	if custom ~= nil then
		return custom() == true
	end
	local Services = lazy("Core", "Services")
	if Services ~= nil and type(Services.isShuttingDown) == "function" then
		local ok, v = pcall(Services.isShuttingDown)
		if ok and v == true then
			return true
		end
	end
	return PS ~= nil and PS.IsClosing == true
end

local function setDelay(seconds, fn)
	local f = DataService._deps.delay
	if f ~= nil then
		return f(seconds, fn)
	end
	return task.delay(seconds, fn)
end

local function kick(player, key)
	local ps = service("PlayerService")
	if ps ~= nil and type(ps.kick) == "function" then
		local ok = pcall(ps.kick, player, key)
		if ok then
			return
		end
	end
	pcall(function() -- PlayerService가 없을 때(점검용) 대체
		player:Kick("Please rejoin.")
	end)
end

---------------------------------------------------------------- 모드 · 스토어 이름

-- 모드 결정 순수 함수. isStudio가 참이 아니면 항상 Live: QA 플래그나 DEV 허용 값은 보지도 않는다(SB-DT-07, PR-03).
local function decideMode(isStudio, persistFlag, devAllowed)
	if isStudio ~= true then
		return "Live"
	end
	if persistFlag == true and devAllowed == true then
		return "Dev"
	end
	return "Mock"
end
DataService._decideMode = decideMode

local function liveStoreName()
	local round = DataTable.ROUND
	if type(round) ~= "number" or round ~= math.floor(round) or round < 0 then
		error("Tables.Data.ROUND must be a non-negative integer")
	end
	if DataTable.ENV == "Prod" then
		return DataTable.STORE_BASE .. "_Prod"
	elseif DataTable.ENV == "Test" then
		return DataTable.STORE_BASE .. "_Test_R" .. tostring(round)
	end
	error("Tables.Data.ENV must be Test or Prod")
end
DataService._liveStoreName = liveStoreName

-- 세션 인수에 걸리는 시간(초): 첫 재시도 + 재시도 간격 x 인수까지의 재시도 횟수. 로드 제한(90초)은 이보다 길어야 한다.
local function takeoverSeconds(firstLoadRepeat, loadRepeatPeriod, takeoverAfter)
	return firstLoadRepeat + loadRepeatPeriod * math.ceil(takeoverAfter / loadRepeatPeriod)
end
DataService._takeoverSeconds = takeoverSeconds

-- [STUDIO-ONLY BEGIN] 스토어의 Mock 쪽 접근과 Dev 스토어 이름은 이 함수 안에만 있다(정적 점검 c).
-- Init의 `if isStudio then` 분기와 Dev 접근 확인(resolveDevAccess, Studio 전용)에서만 부른다.
local function openStudioStore(ProfileStoreModule, template, wantDev, isStudio)
	if isStudio ~= true then
		error("openStudioStore is Studio-only") -- 안전망: 라이브에서는 어떤 경로로도 Mock·Dev 스토어를 만들지 않는다
	end
	if wantDev then
		return ProfileStoreModule.New("SMT_Profiles_Dev", template), "Dev"
	end
	return ProfileStoreModule.New(DataTable.STORE_BASE .. "_Mock", template).Mock, "Mock"
end
-- [STUDIO-ONLY END]

---------------------------------------------------------------- 로드 파이프라인

-- 사본에서 Migrations -> 사본을 Data로 바꿔 넣음 -> Reconcile -> Sanitizer.
-- 실패하면 profile.Data를 원본 그대로 돌려놓는다(원본 표는 마지막까지 건드리지 않는다).
-- 반환: (true, changed, items) 또는 (false, 사유 코드, 자세한 내용)
local function processLoaded(profile)
	local original = profile.Data
	if type(original) ~= "table" then
		return false, "data_not_table", type(original)
	end
	local okCopy, copy = pcall(deepCopy, original)
	if not okCopy then
		return false, "copy_failed", trunc(copy, 120)
	end
	local okM, success, detail = pcall(Migrations.run, copy, ProfileTemplate.SCHEMA_VERSION)
	if not okM then
		return false, "migration_error", trunc(success, 120)
	end
	if success ~= true then
		return false, "migration_failed", tostring(detail)
	end
	profile.Data = copy -- 사본을 Data로 바꿔 넣음
	local okS, changed, items = pcall(function()
		profile:Reconcile()
		return Sanitizer.run(profile.Data)
	end)
	if not okS then
		profile.Data = original
		return false, "sanitize_error", trunc(changed, 120)
	end
	return true, changed, items
end

local function reportSanitized(uid, changed, items)
	if changed ~= true then
		return
	end
	local SecLog = lazy("Security", "SecLog")
	if SecLog ~= nil and type(SecLog.system) == "function" then
		pcall(SecLog.system, "DATA_SANITIZED", uid)
	end
	log():warn("data sanitized", { uid = uid, count = #items, first = items[1] })
end

---------------------------------------------------------------- 종료 처리

local function runStep(rec, name, fn)
	local ok, err = pcall(fn)
	if not ok then
		log():error("finalize step failed", { uid = rec.userId, step = name, err = trunc(err, 160) })
	end
end

-- 양보 없음. 플레이어당 1회(진입 때 표식을 먼저 세운다): Enforcement.persist -> SessionMetrics.finish -> TestLog.capture
local function finalizeRecord(player, rec)
	if rec.finalized then
		return
	end
	rec.finalized = true
	local Enforcement = lazy("Security", "Enforcement")
	if Enforcement ~= nil and type(Enforcement.persist) == "function" then
		runStep(rec, "persist", function()
			Enforcement.persist(player)
		end)
	end
	local SessionMetrics = lazy("Core", "SessionMetrics")
	if SessionMetrics ~= nil and type(SessionMetrics.finish) == "function" then
		runStep(rec, "finish", function()
			SessionMetrics.finish(player, rec.profile.Data)
		end)
	end
	local TestLog = lazy("Core", "TestLog")
	if TestLog ~= nil and type(TestLog.capture) == "function" then
		runStep(rec, "capture", function()
			TestLog.capture(player)
		end)
	end
end

local function onSessionEnd(player, rec)
	if records[player] ~= rec or rec.releasing then
		return -- 우리가 끝낸 세션이거나 이미 정리된 기록
	end
	rec.ended = true
	log():warn("session ended", { uid = rec.userId })
	if rec.noKick or isShuttingDown() then
		return
	end
	if player.Parent == Players then
		kick(player, KICK_KEY) -- 다른 서버가 세션을 가져갔거나 세션이 끝났다: 이 서버에서는 더 진행하지 않는다(SB-DT-03)
	end
end

---------------------------------------------------------------- 서비스 틀

function DataService.Init(reg)
	if inited then
		return
	end
	inited = true
	registry = reg
	local isStudio = envIsStudio()
	local persistFlag = false
	if isStudio then
		persistFlag = readServerAttr("QA_PERSIST") == true -- Studio일 때만 읽는다
	end
	mode = decideMode(isStudio, persistFlag, DataTable.DEV_STORE_ALLOWED == true)
	-- ProfileStore는 여기서만 require한다. 바로 뒤에 상수 하나만 바꾼다(소스는 그대로).
	PS = require(Server.Vendor.ProfileStore)
	PS.SetConstant("AUTO_SAVE_PERIOD", DataTable.AUTO_SAVE_SECONDS)
	local template = ProfileTemplate.get()
	if isStudio then
		store, mode = openStudioStore(PS, template, mode == "Dev", isStudio)
		devResolved = mode ~= "Dev"
	else
		store = PS.New(liveStoreName(), template)
		devResolved = true
	end
	setGlobalAttr(ATTR_MODE, mode)
	setGlobalAttr(ATTR_CRITICAL, PS.IsCriticalState == true)
	PS.OnCriticalToggle:Connect(function(isCritical)
		setGlobalAttr(ATTR_CRITICAL, isCritical == true)
	end)
end

function DataService.Start()
	if PS == nil then
		return
	end
	-- 나중에 훅 안에서 처음 require하다 양보가 생기지 않게 미리 찾아 둔다(없으면 건너뛴다)
	for _, entry in ipairs({
		{ "Core", "Log" },
		{ "Core", "Clock" },
		{ "Core", "Services" },
		{ "Core", "SessionMetrics" },
		{ "Core", "TestLog" },
		{ "Security", "Enforcement" },
		{ "Security", "JoinLimit" },
		{ "Security", "SecLog" },
	}) do
		lazy(entry[1], entry[2])
	end
	PS.OnError:Connect(function(message, storeName, profileKey)
		log():warn("profilestore error", { store = storeName, key = profileKey, err = trunc(message, 160) })
	end)
	PS.OnOverwrite:Connect(function(storeName, profileKey)
		log():warn("profile overwritten", { store = storeName, key = profileKey })
	end)
end

---------------------------------------------------------------- 로드

-- Dev 모드는 Studio API 접근이 확인된 뒤에만 쓴다. 접근이 안 되면 Mock으로 바꾸고 경고한다(Studio 전용 경로).
local function resolveDevAccess()
	if devResolved then
		return
	end
	if not envIsStudio() then
		return -- 라이브에서는 이 함수가 아무것도 하지 않는다(devResolved는 Studio의 Dev 모드에서만 false다)
	end
	local deadline = now() + 30
	while PS.DataStoreState == "NotReady" and now() < deadline do
		task.wait()
	end
	if devResolved then
		return -- 다른 로드가 먼저 정했다
	end
	devResolved = true
	if PS.DataStoreState ~= "Access" then
		store, mode = openStudioStore(PS, ProfileTemplate.get(), false, envIsStudio())
		setGlobalAttr(ATTR_MODE, mode)
		log():warn("dev store unavailable, using mock", { state = tostring(PS.DataStoreState) })
	end
end

local function failLoad(player, uid, reason, detail)
	log():warn("load failed", { uid = uid, reason = reason, detail = detail })
	if player.Parent == Players then
		kick(player, KICK_KEY)
	end
	return false
end

local function loadImpl(player)
	local uid = player.UserId
	if store == nil then
		return failLoad(player, uid, "no_store") -- Init이 안 됐으면 빈 데이터로 진행하지 않는다
	end
	resolveDevAccess()

	-- 입장 속도 제한은 StartSessionAsync 전에(SB-DT-13)
	local JoinLimit = lazy("Security", "JoinLimit")
	if JoinLimit ~= nil and type(JoinLimit.allow) == "function" and not JoinLimit.allow(uid, gameClock()) then
		local SecLog = lazy("Security", "SecLog")
		if SecLog ~= nil and type(SecLog.system) == "function" then
			pcall(SecLog.system, "JOIN_THROTTLED", uid)
		end
		return failLoad(player, uid, "join_throttled")
	end

	local startedAt = now()
	local timeout = DataTable.LOAD_TIMEOUT_SECONDS
	local key = DataTable.KEY_PREFIX .. tostring(uid)
	local function cancel()
		return player.Parent ~= Players or now() - startedAt >= timeout
	end
	local okStart, profile = pcall(function()
		return store:StartSessionAsync(key, { Cancel = cancel })
	end)
	if not okStart then
		return failLoad(player, uid, "start_error", trunc(profile, 120))
	end
	if profile == nil then
		if player.Parent ~= Players then
			return false -- 로드 중에 나갔다: 킥할 사람이 없다
		end
		return failLoad(player, uid, if now() - startedAt >= timeout then "timeout" else "no_profile")
	end
	if player.Parent ~= Players then
		pcall(function()
			profile:EndSession()
		end)
		return false
	end
	profile:AddUserId(uid) -- 삭제 요청 대응(GDPR)

	local ok, a, b = processLoaded(profile)
	if not ok then
		pcall(function()
			profile:EndSession() -- 원본 그대로 저장하고 끝낸다
		end)
		log():error("load pipeline failed", { uid = uid, reason = a, detail = b })
		return failLoad(player, uid, a)
	end

	local rec = {
		profile = profile,
		userId = uid,
		finalized = false,
		releasing = false,
		ended = false,
		noKick = false,
		lastSaveAt = -math.huge,
		pending = false,
		saveTimer = nil,
	}
	records[player] = rec
	profile.OnSessionEnd:Connect(function()
		onSessionEnd(player, rec)
	end)
	profile.OnLastSave:Connect(function()
		finalizeRecord(player, rec) -- 누가 마지막 저장을 일으키든(EndSession, 종료 처리, 다른 서버) 기록이 빠지지 않게
	end)
	profile.OnSave:Connect(function()
		rec.lastSaveAt = now()
	end)

	reportSanitized(uid, a, b)
	local bytes = Sanitizer.sizeOf(profile.Data)
	if bytes > (DataService._deps.sizeAlert or Sanitizer.SIZE_ALERT_BYTES) then
		log():warn("profile size alert", { uid = uid, bytes = bytes })
	end

	local Enforcement = lazy("Security", "Enforcement")
	if Enforcement ~= nil and type(Enforcement.restore) == "function" then
		local okR, errR = pcall(Enforcement.restore, player)
		if not okR then
			log():error("enforcement restore failed", { uid = uid, err = trunc(errR, 160) })
		end
	end
	log():info("profile loaded", { uid = uid, mode = mode, bytes = bytes, sanitized = a == true })
	return true
end

-- 계획 4.4: JoinLimit -> StartSessionAsync(Cancel = 퇴장 또는 90초) -> AddUserId -> Migrations(사본) -> 사본을 Data로 -> Reconcile
--           -> Sanitizer -> OnSessionEnd 킥 연결 -> OnLastSave에 finalize 연결 -> Enforcement.restore
-- 실패하면 플레이어가 남아 있을 때 일반 문구로 킥하고 false를 돌려준다(빈 데이터로 진행하지 않는다).
function DataService.loadAsync(player)
	if records[player] ~= nil then
		return true
	end
	if loading[player] then
		while loading[player] do
			task.wait()
		end
		return records[player] ~= nil
	end
	loading[player] = true
	local ok, result = pcall(loadImpl, player)
	loading[player] = nil
	if not ok then
		log():error("load crashed", { uid = player.UserId, err = trunc(result, 160) })
		if player.Parent == Players then
			kick(player, KICK_KEY)
		end
		return false
	end
	return result == true
end

---------------------------------------------------------------- 조회 · 저장 · 해제

-- 활성 세션이고 종료 중이 아닐 때만 Data를 돌려준다(SB-DT-03)
function DataService.getData(player)
	local rec = records[player]
	if rec == nil or rec.ended or rec.releasing then
		return nil
	end
	if isShuttingDown() then
		return nil
	end
	if not rec.profile:IsActive() then
		return nil
	end
	return rec.profile.Data
end

function DataService.isReady(player)
	return DataService.getData(player) ~= nil
end

function DataService.waitForReady(player, timeoutSec)
	local deadline = now() + (timeoutSec or 10)
	while true do
		local data = DataService.getData(player)
		if data ~= nil then
			return data
		end
		if player.Parent ~= Players or isShuttingDown() or now() >= deadline then
			return nil
		end
		task.wait()
	end
end

function DataService.getMode()
	if mode ~= nil then
		return mode
	end
	return if envIsStudio() then "Mock" else "Live"
end

-- QA·내부용(Enforcement.getRecord도 이것으로 읽는다). 종료 중에도 동작한다(NR-02).
function DataService.getProfile(player)
	local rec = records[player]
	return rec and rec.profile or nil
end

function DataService.finalize(player)
	local rec = records[player]
	if rec ~= nil then
		finalizeRecord(player, rec)
	end
end

local function doSave(rec)
	if rec.releasing or rec.finalized or rec.ended then
		return
	end
	local profile = rec.profile
	if not profile:IsActive() then
		return
	end
	rec.lastSaveAt = now()
	task.spawn(profile.Save, profile)
end

-- 플레이어당 SAVE_MIN_INTERVAL_SECONDS에 1회로 합친다. 간격 안에 온 요청은 간격이 끝나는 때 한 번만 저장한다. 양보 없음.
function DataService.requestSave(player, _reason)
	local rec = records[player]
	if rec == nil or rec.releasing or rec.finalized or rec.ended then
		return
	end
	if rec.saveTimer ~= nil then
		rec.pending = true -- 이미 예약된 저장이 있다: 합친다
		return
	end
	local remaining = rec.lastSaveAt + DataTable.SAVE_MIN_INTERVAL_SECONDS - now()
	if remaining <= 0 then
		doSave(rec)
		return
	end
	rec.pending = true
	rec.saveTimer = setDelay(remaining, function()
		rec.saveTimer = nil
		if rec.pending then
			rec.pending = false
			doSave(rec)
		end
	end)
end

-- finalize(성패와 무관하게) -> profile:EndSession(). 양보 없음. 두 번째 호출은 아무것도 하지 않는다.
function DataService.release(player)
	local rec = records[player]
	if rec == nil then
		return
	end
	rec.releasing = true
	local okF, errF = pcall(finalizeRecord, player, rec)
	if not okF then
		log():error("finalize crashed", { uid = rec.userId, err = trunc(errF, 160) })
	end
	local okE, errE = pcall(function()
		rec.profile:EndSession()
	end)
	if not okE then
		log():error("end session failed", { uid = rec.userId, err = trunc(errE, 160) })
	end
	if rec.saveTimer ~= nil then
		pcall(task.cancel, rec.saveTimer)
		rec.saveTimer = nil
	end
	records[player] = nil
end

---------------------------------------------------------------- QA 전용(첫 줄에서 IsStudio()가 거짓이면 아무것도 하지 않는다, PR-08)

-- Mock·Dev 스토어 객체. Live에서는 돌려주지 않는다(SB-QA-06).
function DataService.qaStore()
	if not envIsStudio() then
		return nil
	end
	if mode ~= "Mock" and mode ~= "Dev" then
		return nil
	end
	return store
end

-- true이면 OnSessionEnd에서 킥하지 않는다(세션이 끝난 뒤 리모트가 무시되는지 보는 RT-52용)
function DataService.qaSuppressKick(player, suppress)
	if not envIsStudio() then
		return
	end
	local rec = records[player]
	if rec ~= nil then
		rec.noKick = suppress == true
	end
end

-- 오염된 사본을 만들어 로드 파이프라인(Migrations -> Reconcile -> Sanitizer)을 다시 돌린다. mutate(working)가 사본을 오염시킨다.
-- 성공하면 원래 루트 표의 내용을 갈아 끼운다(루트 표는 그대로라 서비스가 들고 있어도 안전). 실패하면 원본 그대로다.
function DataService.qaReload(player, mutate)
	if not envIsStudio() then
		return nil
	end
	if mode ~= "Mock" and mode ~= "Dev" then
		return { ok = false, reason = "wrong_mode" }
	end
	local rec = records[player]
	if rec == nil then
		return { ok = false, reason = "no_profile" }
	end
	local profile = rec.profile
	if not profile:IsActive() then
		return { ok = false, reason = "inactive" }
	end
	local root = profile.Data
	local working = deepCopy(root)
	if mutate ~= nil then
		mutate(working)
	end
	local sizeBefore = Sanitizer.sizeOf(working) -- 주입한 뒤, 정리하기 전의 크기
	profile.Data = working
	local ok, a, b = processLoaded(profile)
	if not ok then
		profile.Data = root
		return { ok = false, reason = a, detail = b, sizeBefore = sizeBefore }
	end
	local processed = profile.Data
	for k in pairs(root) do
		root[k] = nil
	end
	for k, v in pairs(processed) do
		root[k] = v
	end
	profile.Data = root
	reportSanitized(rec.userId, a, b)
	return {
		ok = true,
		changed = a,
		items = b,
		sizeBefore = sizeBefore,
		sizeAfter = Sanitizer.sizeOf(root),
		schemaVersion = root.SchemaVersion,
	}
end

return DataService
