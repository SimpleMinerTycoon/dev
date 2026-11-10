--!nonstrict
-- ServerScriptService.QA.Commands.Data  [T03]  (Studio 전용 QA 명령, 계획 4.9)
-- 프로필 조작 명령 7개: saveRoundTrip, readStored, resetProfile, endSession, injectProfile, dualSessionProbe, deadSessionProbe.
-- 규칙
--  * 데이터를 바꾸는 명령은 DataService.getMode()가 Mock 또는 Dev일 때만 한다(라이브 스토어에 연결된 세션은 Denied, SB-QA-06).
--    deadSessionProbe는 Dev에서만 한다. 모든 명령은 Studio가 아니면 Denied다(QABootstrap의 이중 잠금에 더하는 한 겹).
--  * 명령 인자의 userId는 대상 선택에 쓰지 않는다(대상은 QABootstrap이 고른다). readStored는 그 id로 '읽을 키'만 고른다.
--  * Mock·Dev 스토어 객체는 DataService.qaStore()로만 받는다(이 파일에는 Mock 접근도 Dev 스토어 이름도 없다).
--  * 반환은 { ok = boolean, code = string?, ... } 표다. state(player)는 QABootstrap의 state 합성에 profile 칸을 더한다.
local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")

local ServerRoot = script.Parent.Parent.Parent -- ServerScriptService (점검용 사본에서는 그 사본의 루트)
local Server = ServerRoot.Server
local DataService = require(Server.Services.DataService)
local ProfileTemplate = require(Server.Data.ProfileTemplate)
local DataTable = require(Server.Tables.Data)

local Commands = {}

local function denied(code)
	return { ok = false, code = code or "Denied" }
end

-- Studio · Mock/Dev · (필요하면) 활성 프로필. 통과하면 nil, 거절이면 거절 표
local function guard(player, needProfile)
	if not RunService:IsStudio() then
		return denied("Denied")
	end
	local mode = DataService.getMode()
	if mode ~= "Mock" and mode ~= "Dev" then
		return denied("Denied")
	end
	if needProfile and DataService.getProfile(player) == nil then
		return denied("NoProfile")
	end
	return nil
end

local function deepEqual(a, b, path, depth)
	path = path or ""
	depth = depth or 0
	if depth > 16 then
		return false, path .. "/depth"
	end
	if type(a) ~= type(b) then
		return false, path
	end
	if type(a) == "number" then
		if a == b or (a ~= a and b ~= b) then
			return true
		end
		if math.abs(a - b) <= 1e-9 * math.max(1, math.abs(a)) then
			return true -- DataStore를 오가며 생기는 부동소수 오차
		end
		return false, path
	end
	if type(a) ~= "table" then
		if a == b then
			return true
		end
		return false, path
	end
	for k, v in pairs(a) do
		local ok, p = deepEqual(v, b[k], path .. "." .. tostring(k), depth + 1)
		if not ok then
			return false, p
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false, path .. "." .. tostring(k)
		end
	end
	return true
end

local function argOf(args, name)
	if type(args) == "table" then
		return args[name]
	end
	return nil
end

---------------------------------------------------------------- 명령

-- 저장하고(profile:Save) 저장소에서 다시 읽어 메모리와 깊이 비교한다(RT-53, G-18).
function Commands.saveRoundTrip(player, _args)
	local g = guard(player, true)
	if g then
		return g
	end
	local profile = DataService.getProfile(player)
	local st = DataService.qaStore()
	if st == nil then
		return denied("Denied")
	end
	if not profile:IsActive() then
		return { ok = false, code = "Inactive" }
	end
	local saved = false
	local conn = profile.OnAfterSave:Connect(function()
		saved = true
	end)
	profile:Save()
	local t0 = os.clock()
	while not saved and os.clock() - t0 < 20 do
		task.wait()
	end
	conn:Disconnect()
	if not saved then
		return { ok = false, code = "Timeout", mode = DataService.getMode() }
	end
	local view = st:GetAsync(profile.Key)
	local stored = view and view.Data or nil
	local equal, path = deepEqual(profile.Data, stored)
	return {
		ok = equal,
		code = if equal then "OK" else "Mismatch",
		mode = DataService.getMode(),
		diff = path,
		key = profile.Key,
	}
end

-- 저장소에 있는 프로필 데이터를 읽는다(세션을 시작하지 않는다). userId가 있으면 그 키를, 없으면 대상 플레이어의 키를 읽는다.
function Commands.readStored(player, args)
	local g = guard(player, false)
	if g then
		return g
	end
	local st = DataService.qaStore()
	if st == nil then
		return denied("Denied")
	end
	local want = tonumber(argOf(args, "userId"))
	local uid = if want ~= nil then math.floor(want) else player.UserId
	local view = st:GetAsync(DataTable.KEY_PREFIX .. tostring(uid))
	if view == nil then
		return { ok = true, found = false, mode = DataService.getMode() }
	end
	local data = view.Data
	return {
		ok = true,
		found = true,
		mode = DataService.getMode(),
		schemaVersion = type(data) == "table" and data.SchemaVersion or nil,
		data = data,
	}
end

-- 메모리의 프로필을 새 템플릿으로 되돌린다. 서비스가 만든 속성(Coins 등)은 다시 접속하면 갱신된다.
function Commands.resetProfile(player, _args)
	local g = guard(player, true)
	if g then
		return g
	end
	local result = DataService.qaReload(player, function(working)
		for k in pairs(working) do
			working[k] = nil
		end
		for k, v in pairs(ProfileTemplate.get()) do
			working[k] = v
		end
	end)
	if result == nil then
		return denied("Denied")
	end
	return {
		ok = result.ok == true,
		code = if result.ok then "OK" else tostring(result.reason),
		note = "rejoin to refresh player attributes",
	}
end

-- 세션 종료 모사(RT-52, RT-48a). 기본은 실제와 같게 OnSessionEnd에서 킥한다. { kick = false }이면 킥 없이 비활성 프로필만 남긴다.
function Commands.endSession(player, args)
	local g = guard(player, true)
	if g then
		return g
	end
	local profile = DataService.getProfile(player)
	local keepPlayer = argOf(args, "kick") == false
	DataService.qaSuppressKick(player, keepPlayer)
	profile:EndSession()
	return { ok = true, active = profile:IsActive(), kicking = not keepPlayer }
end

-- 오염 값 주입 뒤 로드 파이프라인(Migrations -> Reconcile -> Sanitizer)을 다시 돌린다(RT-51, RT-101).
local INJECT = {
	-- RT-51: NaN · 범위 밖 · 알 수 없는 id
	values = function(w)
		w.Coins = 0 / 0
		w.Gear.PickaxeTier = 999
		w.Gear.BagTier = -5
		w.Zones.MaxUnlocked = 99
		w.Bag.Ore.Unobtanium = 5
		w.Bag.Ore.Stone = 0 / 0
		w.Stats.OreCounts.Unobtanium = 3
		w.Settings.Injected = 1
		w.Settings.Sfx = 9
		w.Tutorial.RewardedCoins = 5000
		w.Tutorial.Rewarded.injected_step = true
	end,
	-- RT-101 (1): 보안 기록 flags 10,000개
	flags = function(w)
		local list = {}
		for i = 1, 10000 do
			list[i] = { t = i, sig = "SIG" .. tostring(i % 7) }
		end
		w.Security.Flags = list
	end,
	-- RT-101 (2): 문자열 칸 5MB
	bigstring = function(w)
		w.Gear.PickaxeSkinId = string.rep("x", 5 * 1024 * 1024)
		w.InjectedBlob = string.rep("y", 5 * 1024 * 1024)
	end,
	-- RT-101 (3): 옛 스키마(번호 0)를 사본에서 마이그레이션
	schema0 = function(w)
		w.SchemaVersion = 0
	end,
	-- Quarantine 상한: 알 수 없는 광석 id 200개
	quarantine = function(w)
		for i = 1, 200 do
			w.Bag.Ore["Unknown" .. tostring(i)] = i
		end
	end,
	-- 서버보다 높은 스키마 번호: 마이그레이션이 거절해 원본이 그대로여야 한다(실제 로드라면 일반 문구 킥)
	future = function(w)
		w.SchemaVersion = 99
	end,
}

function Commands.injectProfile(player, args)
	local g = guard(player, true)
	if g then
		return g
	end
	local kind = if type(args) == "string" then args else argOf(args, "kind")
	if kind == nil then
		kind = "values"
	end
	local mutate = INJECT[kind]
	if mutate == nil then
		return { ok = false, code = "UnknownKind" }
	end
	local result = DataService.qaReload(player, mutate)
	if result == nil then
		return denied("Denied")
	end
	return {
		ok = result.ok == true,
		code = if result.ok then "OK" else tostring(result.reason),
		kind = kind,
		changed = result.changed,
		items = result.items,
		sizeBefore = result.sizeBefore,
		sizeAfter = result.sizeAfter,
		schemaVersion = result.schemaVersion,
		detail = result.detail,
	}
end

-- 같은 키로 세션을 한 번 더 시작해 본다(RT-48a): 두 번째가 오류 또는 nil이어야 하고, 활성 프로필은 정확히 1개여야 한다.
function Commands.dualSessionProbe(player, _args)
	local g = guard(player, true)
	if g then
		return g
	end
	local profile = DataService.getProfile(player)
	local st = DataService.qaStore()
	if st == nil then
		return denied("Denied")
	end
	local firstActive = profile:IsActive()
	local okCall, second = pcall(function()
		return st:StartSessionAsync(profile.Key)
	end)
	local outcome
	if not okCall then
		outcome = "error"
	elseif second == nil then
		outcome = "nil"
	else
		outcome = "profile" -- 있어서는 안 된다: 바로 끝낸다
		pcall(function()
			second:EndSession()
		end)
	end
	local activeCount = (if profile:IsActive() then 1 else 0) + (if outcome == "profile" and second:IsActive() then 1 else 0)
	return {
		ok = firstActive and outcome ~= "profile" and activeCount == 1,
		code = if outcome == "profile" then "DualSession" else "OK",
		second = outcome,
		activeCount = activeCount,
		detail = if okCall then nil else string.sub(tostring(second), 1, 120),
	}
end

-- 다른 서버가 죽은 채 잡고 있는 세션을 StartSessionAsync가 인수하는지와 걸린 초를 잰다(G-18, 90초 제한 안인지).
-- Dev 모드에서만. 테스트 키(Probe_<UserId>)에 가짜 다른 서버 세션 잠금을 쓰고 시작한다. 약 45~55초 걸리므로 기본은 백그라운드로 시작하고
-- 같은 명령을 다시 부르면 진행 상태를 돌려준다. { wait = true }이면 끝날 때까지 기다린다. { restart = true }이면 끝난 결과를 지우고 다시 한다.
local probe = { status = "idle" }

local function probeSnapshot()
	return {
		ok = probe.status ~= "error",
		state = probe.status,
		takenOver = probe.takenOver,
		tookSeconds = probe.took,
		withinLimit = probe.took ~= nil and probe.took < DataTable.LOAD_TIMEOUT_SECONDS and probe.takenOver == true,
		elapsed = if probe.status == "running" then os.clock() - probe.startedAt else nil,
		error = probe.err,
	}
end

function Commands.deadSessionProbe(player, args)
	local g = guard(player, false)
	if g then
		return g
	end
	if DataService.getMode() ~= "Dev" then
		return denied("WrongMode")
	end
	if probe.status == "running" then
		return probeSnapshot()
	end
	if probe.status ~= "idle" and argOf(args, "restart") ~= true then
		return probeSnapshot()
	end
	local st = DataService.qaStore()
	if st == nil then
		return denied("Denied")
	end
	probe = { status = "running", startedAt = os.clock() }
	local mine = probe
	local key = "Probe_" .. tostring(player.UserId)
	local function run()
		local ok, err = pcall(function()
			local options = Instance.new("DataStoreOptions")
			options:SetExperimentalFeatures({ v2 = true }) -- ProfileStore.New와 같은 이름·옵션으로 같은 저장소를 연다
			local ds = DataStoreService:GetDataStore(st.Name, nil, options)
			local stamp = os.time()
			ds:UpdateAsync(key, function()
				return {
					Data = ProfileTemplate.get(),
					MetaData = {
						ProfileCreateTime = stamp,
						SessionLoadCount = 1,
						ActiveSession = { 0, "T03-DEAD-SERVER", "T03-DEAD-SESSION" }, -- 이 서버가 아닌 장소·서버 번호
						LastUpdate = stamp, -- 방금 갱신: 630초 죽은 세션 판정에 걸리지 않게 한다
						MetaTags = {},
					},
					RobloxMetaData = {},
					UserIds = {},
					GlobalUpdates = { 0, {} },
				}
			end)
			local t0 = os.clock()
			local limit = DataTable.LOAD_TIMEOUT_SECONDS
			local profile = st:StartSessionAsync(key, {
				Cancel = function()
					return os.clock() - t0 >= limit
				end,
			})
			mine.took = os.clock() - t0
			mine.takenOver = profile ~= nil
			if profile ~= nil then
				profile:EndSession()
				task.wait(2)
			end
			pcall(function()
				st:RemoveAsync(key)
			end)
		end)
		if ok then
			mine.status = "done"
		else
			mine.status = "error"
			mine.err = string.sub(tostring(err), 1, 160)
		end
	end
	if argOf(args, "wait") == true then
		run()
		return probeSnapshot()
	end
	task.spawn(run)
	return { ok = true, state = "started" }
end

-- QABootstrap의 state 합성에 더하는 칸: profile.active / schemaVersion / mode
function Commands.state(player)
	local data = DataService.getData(player)
	return {
		profile = {
			active = data ~= nil,
			schemaVersion = if data ~= nil then data.SchemaVersion else nil,
			mode = DataService.getMode(),
		},
	}
end

return Commands
