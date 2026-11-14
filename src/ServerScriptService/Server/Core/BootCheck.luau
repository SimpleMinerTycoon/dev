--!nonstrict
-- ServerScriptService.Server.Core.BootCheck  [T04]
-- 부팅 점검표(계획 4.4). run()은 점검마다 한 줄을 로그로 내고 { ok, rows }를 돌려준다. 행은 { check, ok, detail, level }이고
-- level은 "pass" | "warn" | "skip" | "fail"이다(ok = level이 fail이 아님). 경고(warn)는 MaxPlayers 불일치·집 부지 수 미정뿐이다.
-- 다른 작업의 모듈은 늦게 require한다. 없으면 그 행이 fail(목표 문구 모듈만 없을 때 skip: T10은 허용, T18부터는 실패).
-- 점검: MapRoot, RemoteDefs = Names.Remote, 만든 리모트, Strings 중복·목표 문구 키, CanQuery 계약, 광선 격자(SB-MV-15 3),
--       Workspace 스트리밍 값(런타임에서는 StreamingEnabled 만 읽힌다. 나머지 세 값은 Edit 점검 몫, W2-46), 집 부지 미정, MaxPlayers,
--       ENV·ROUND·TESTLOG 일관성, 템플릿 시작 값 = Config.StartingState,
--       서비스 Init·Start, 충돌 그룹, qa=present|absent.

local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local Log = require(script.Parent.Log)
local ServerNames = require(script.Parent.ServerNames)

local BootCheck = {}

-- 시험용 이음매(Edit 자체 점검만 쓴다): Names, Config, Strings, StringsInstance, ProfileTemplate, DataTables, RemoteDefs, Remotes,
-- Services, MapRoots, PlayerService, workspace, volumes, maxPlayers, isStudio
BootCheck._deps = nil

local SERVER = script.Parent.Parent

-- Workspace 스트리밍 값(계획 2장 '스트리밍'). T05가 설정한다. 런타임(Play·라이브)에서 게임 스크립트가 읽을 수 있는 것은 StreamingEnabled 뿐이라
-- 아래 두 반지름은 읽힐 때만 대조한다(W2-46). 네 값 전체의 대조는 Edit 점검(design 99_validate, 이 모듈의 Edit 자체 점검)이 맡는다.
local STREAMING_MIN_RADIUS = 64
local STREAMING_TARGET_RADIUS = 1024

local GRID_STEP = 2 -- 광선 격자 간격(스터드)
local YIELD_EVERY = 4000

-- 활성 목표 표 id -> 그 표의 문구 모듈(Shared.Strings 자식). 설치되지 않은 패키지의 Strings.Pkg_*는 보지 않는다.
local OBJECTIVE_STRINGS = { Base9 = "Objective", Ladder14 = "Pkg_ObjectiveLadder" }

local LOADERS = {
	Names = function()
		return require(ReplicatedStorage.Shared.Names)
	end,
	Config = function()
		return require(ReplicatedStorage.Shared.Config)
	end,
	Strings = function()
		return require(ReplicatedStorage.Shared.Strings)
	end,
	StringsInstance = function()
		return ReplicatedStorage.Shared.Strings
	end,
	ProfileTemplate = function()
		return require(SERVER.Data.ProfileTemplate)
	end,
	DataTables = function()
		return require(SERVER.Tables.Data)
	end,
	RemoteDefs = function()
		return require(SERVER.Net.RemoteDefs)
	end,
	Remotes = function()
		return require(SERVER.Net.Remotes)
	end,
	Services = function()
		return require(script.Parent.Services)
	end,
	MapRoots = function()
		return require(script.Parent.MapRoots)
	end,
	PlayerService = function()
		return require(SERVER.Services.PlayerService)
	end,
}

local function get(key)
	local d = BootCheck._deps
	if d and d[key] ~= nil then
		return d[key]
	end
	local loader = LOADERS[key]
	if loader == nil then
		return nil, "알 수 없는 의존 " .. key
	end
	local ok, result = pcall(loader)
	if ok then
		return result
	end
	return nil, string.sub(tostring(result), 1, 120)
end

local function isStudio()
	local d = BootCheck._deps
	if d and d.isStudio ~= nil then
		return d.isStudio
	end
	return RunService:IsStudio()
end

local function workspaceRef()
	local d = BootCheck._deps
	return d and d.workspace or workspace
end

local function joinList(list, maxItems)
	local shown = {}
	for i = 1, math.min(#list, maxItems or 5) do
		shown[i] = tostring(list[i])
	end
	local text = table.concat(shown, ", ")
	if #list > #shown then
		text ..= " 외 " .. (#list - #shown) .. "개"
	end
	return text
end

-- qa=present|absent 판정: Studio 전용 폴더나 브리지가 하나라도 있으면 present. Server.Main도 이 함수를 쓴다(ServerNames.Qa 상수만 사용).
function BootCheck.isQaPresent()
	local folder = ServerScriptService:FindFirstChild(ServerNames.Qa.Folder)
	local bridge = ServerStorage:FindFirstChild(ServerNames.Qa.Bridge)
	return folder ~= nil or bridge ~= nil
end

-- 순수 함수들(Edit에서 따로 시험한다) ------------------------------------------------

-- 정의에만 있는 이름(missing)과 Names에만 있는 이름(extra)
function BootCheck.diffNames(defNames, namesRemote)
	local defSet, missing, extra = {}, {}, {}
	for _, name in ipairs(defNames) do
		defSet[name] = true
		if namesRemote[name] == nil then
			missing[#missing + 1] = name
		end
	end
	for name in pairs(namesRemote) do
		if not defSet[name] then
			extra[#extra + 1] = name
		end
	end
	table.sort(missing)
	table.sort(extra)
	return missing, extra
end

-- CanCollide = true 이고 CanQuery = false 인데 BarrierOnly가 아닌 파트 수(SB-MV-15 3)
function BootCheck.canQueryViolations(roots, barrierTag)
	local count, samples = 0, {}
	local function inspect(instance)
		if instance:IsA("BasePart") and instance.CanCollide and not instance.CanQuery and not CollectionService:HasTag(instance, barrierTag) then
			count += 1
			if #samples < 5 then
				samples[#samples + 1] = instance:GetFullName()
			end
		end
	end
	for _, root in ipairs(roots) do
		inspect(root)
		for _, descendant in ipairs(root:GetDescendants()) do
			inspect(descendant)
		end
	end
	return count, samples
end

-- PlayArea마다 x·z 2스터드 격자의 각 점에서 상자 윗면부터 아래로 상자 높이만큼 mapRoots만 대상으로 쏜다.
-- 격자는 볼륨의 최소 모서리(-크기/2)에서 시작해 2스터드마다 양 끝 가장자리까지 쏜다(한 방향 칸 수 floor(크기/간격) + 1).
-- T05 lib/00_common rayGrid()와 같은 규칙이다(212 x 374면 107 x 188 = 20,116지점). 맞은 것이 없는 지점이 실패다(0이어야 한다).
-- 4000번마다 한 프레임 양보한다.
function BootCheck.rayGrid(volumes, roots, step)
	step = step or GRID_STEP
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = roots
	local ws = workspaceRef()
	local checked, failed, samples, sinceYield = 0, 0, {}, 0
	for _, volume in ipairs(volumes) do
		local size, cf = volume.Size, volume.CFrame
		local down = Vector3.new(0, -size.Y, 0)
		local nx, nz = math.floor(size.X / step), math.floor(size.Z / step)
		for ix = 0, nx do
			local x = -size.X / 2 + ix * step
			for iz = 0, nz do
				local z = -size.Z / 2 + iz * step
				local origin = cf:PointToWorldSpace(Vector3.new(x, size.Y / 2, z))
				checked += 1
				if ws:Raycast(origin, down, params) == nil then
					failed += 1
					if #samples < 5 then
						samples[#samples + 1] = string.format("(%.0f,%.0f,%.0f)", origin.X, origin.Y, origin.Z)
					end
				end
				sinceYield += 1
				if sinceYield >= YIELD_EVERY then
					sinceYield = 0
					task.wait()
				end
			end
		end
	end
	return { checked = checked, failed = failed, samples = samples }
end

-- 템플릿 시작 값 = Config.StartingState (계획 4.5 대응표). 어긋난 항목 설명 목록을 돌려준다.
function BootCheck.compareStart(template, cfg)
	local problems = {}
	local s = cfg.StartingState
	local function expect(label, actual, expected)
		if actual ~= expected then
			problems[#problems + 1] = string.format("%s 템플릿 %s / Config %s", label, tostring(actual), tostring(expected))
		end
	end
	local gear, zones, statXp, machines = template.Gear or {}, template.Zones or {}, template.StatXp or {}, template.Machines or {}
	local levels = s.machineLevels or {}
	expect("Coins", template.Coins, s.coins)
	expect("Gear.PickaxeTier", gear.PickaxeTier, s.pickaxeTier)
	expect("Gear.BagTier", gear.BagTier, s.bagTier)
	expect("Zones.MaxUnlocked", zones.MaxUnlocked, s.unlockedZone)
	expect("HouseLevel", template.HouseLevel, s.houseLevel)
	expect("StatXp.Str", statXp.Str, s.strXp)
	expect("StatXp.Spd", statXp.Spd, s.spdXp)
	expect("Machines.BenchPress", machines.BenchPress, levels.BenchPress)
	expect("Machines.Treadmill", machines.Treadmill, levels.Treadmill)
	local formulas = cfg.Formulas
	if formulas and formulas.levelFromTotalXp then
		expect("STR 레벨", formulas.levelFromTotalXp(statXp.Str or 0), s.strLevel)
		expect("SPD 레벨", formulas.levelFromTotalXp(statXp.Spd or 0), s.spdLevel)
	end
	return problems
end

-- 활성 목표 표의 문구 키 점검. 활성 표의 문구 모듈이 없을 때만 skip. level, detail을 돌려준다.
function BootCheck.objectiveRow(Config, Strings, stringsInstance)
	local id = Config.getObjectivesId()
	local moduleName = OBJECTIVE_STRINGS[id]
	if moduleName == nil then
		return "fail", "알 수 없는 목표 표 id " .. tostring(id)
	end
	if stringsInstance == nil or stringsInstance:FindFirstChild(moduleName) == nil then
		return "skip", string.format("SKIP %s: Strings.%s 모듈이 아직 없다", id, moduleName)
	end
	local missing, total = {}, 0
	local function need(key)
		if type(key) == "string" then
			total += 1
			if not Strings.has(key) then
				missing[#missing + 1] = key
			end
		end
	end
	for _, step in ipairs(Config.getObjectives()) do
		local text = step.text or {}
		need(text.key)
		-- 대체 문구는 altWhenOff 패키지가 꺼져 있을 때 보인다. 켜져 있으면 쓰지 않으니 보지 않는다.
		if text.altKey ~= nil and (text.altWhenOff == nil or not Config.isPackageEnabled(text.altWhenOff)) then
			need(text.altKey)
		end
		local side = step.side
		if side and side.key ~= nil and (side.requires == nil or Config.isPackageEnabled(side.requires)) then
			need(side.key)
		end
	end
	if #missing > 0 then
		return "fail", string.format("%s 문구 키 %d개 없음: %s", id, #missing, joinList(missing, 4))
	end
	return "pass", string.format("%s 문구 키 %d개 모두 있음", id, total)
end

-- 점검 -----------------------------------------------------------------------------

local function checkMapRoot(add)
	local MapRoots, err = get("MapRoots")
	if MapRoots == nil then
		return add("MapRoot", "fail", "MapRoots 모듈 오류 " .. tostring(err))
	end
	local tagged = MapRoots.tagged()
	if #tagged >= 1 then
		local names = {}
		for i, instance in ipairs(tagged) do
			names[i] = instance.Name
		end
		add("MapRoot", "pass", string.format("%d개: %s", #tagged, joinList(names, 4)))
	else
		add("MapRoot", "fail", "태그 MapRoot가 붙은 Workspace 폴더가 없다")
	end
end

local function checkRemotes(add)
	local Names, namesErr = get("Names")
	local RemoteDefs = get("RemoteDefs")
	if Names == nil or RemoteDefs == nil then
		add("RemoteDefs", "fail", "Names 또는 RemoteDefs를 읽지 못했다 " .. tostring(namesErr))
		return
	end
	local ok, defs = pcall(RemoteDefs.build, Names)
	if not ok then
		add("RemoteDefs", "fail", "정의 오류 " .. string.sub(tostring(defs), 1, 100))
		return
	end
	local missing, extra = BootCheck.diffNames(defs.names, Names.Remote)
	if #missing > 0 or #extra > 0 then
		add("RemoteDefs", "fail", string.format("Names.Remote와 다르다: 정의에만 %s / Names에만 %s", joinList(missing), joinList(extra)))
	else
		add("RemoteDefs", "pass", string.format("리모트 %d개 = Names.Remote (C2S %d, S2C %d)", #defs.names, #defs.C2S, #defs.S2C))
	end

	local Remotes = get("Remotes")
	local snapshot = Remotes and Remotes.snapshot()
	if snapshot == nil then
		add("Remotes", "fail", "Net.Remotes.init이 아직 돌지 않았다")
		return
	end
	local problems = {}
	local folder = snapshot.folder
	if folder == nil or folder.Parent == nil then
		problems[#problems + 1] = "Remotes 폴더가 복제 컨테이너에 없다"
	else
		for name, def in pairs(defs.byName) do
			local child = folder:FindFirstChild(name)
			if child == nil then
				problems[#problems + 1] = "없음 " .. name
			elseif child.ClassName ~= def.class then
				problems[#problems + 1] = string.format("%s는 %s여야 한다", name, def.class)
			end
		end
		for _, child in ipairs(folder:GetChildren()) do
			if defs.byName[child.Name] == nil then
				problems[#problems + 1] = "정의에 없음 " .. child.Name
			end
		end
	end
	if #problems > 0 then
		add("Remotes", "fail", joinList(problems, 4))
	else
		add("Remotes", "pass", "정의대로 생성됨")
	end
end

local function checkStrings(add)
	local Strings, err = get("Strings")
	if Strings == nil then
		add("Strings", "fail", "Strings 모듈 오류 " .. tostring(err))
		return
	end
	local duplicates = Strings.duplicates()
	if #duplicates > 0 then
		add("Strings", "fail", string.format("겹친 키 %d개: %s", #duplicates, joinList(duplicates, 4)))
	else
		add("Strings", "pass", "겹친 키 0")
	end
	local Config = get("Config")
	if Config == nil then
		add("ObjectiveText", "fail", "Config 모듈을 읽지 못했다")
		return
	end
	local level, detail = BootCheck.objectiveRow(Config, Strings, get("StringsInstance"))
	add("ObjectiveText", level, detail)
end

local function checkContract(add)
	local MapRoots = get("MapRoots")
	local Names = get("Names")
	if MapRoots == nil or Names == nil then
		add("CanQuery", "fail", "MapRoots 또는 Names를 읽지 못했다")
		return
	end
	local roots = MapRoots.get()
	local count, samples = BootCheck.canQueryViolations(roots, Names.Tag.BarrierOnly)
	if count > 0 then
		add("CanQuery", "fail", string.format("CanCollide인데 CanQuery가 꺼진 파트 %d개: %s", count, joinList(samples, 3)))
	else
		add("CanQuery", "pass", "계약 위반 파트 0")
	end

	local d = BootCheck._deps
	local volumes = d and d.volumes
	if volumes == nil then
		volumes = {}
		-- PlayArea.init(ServerStorage.ZoneData)와 같은 기준: ZoneData 아래 볼륨만 본다(ServerStorage의 다른 곳, 예: 시험용 복사본은 뺀다)
		local zoneData = ServerStorage:FindFirstChild("ZoneData")
		for _, instance in ipairs(CollectionService:GetTagged(ServerNames.Tag.PlayArea)) do
			if instance:IsA("BasePart") and zoneData ~= nil and instance:IsDescendantOf(zoneData) then
				volumes[#volumes + 1] = instance
			end
		end
	end
	if #volumes == 0 then
		add("RayGrid", "fail", "PlayArea 볼륨이 없다")
		return
	end
	local result = BootCheck.rayGrid(volumes, roots)
	if result.failed > 0 then
		add("RayGrid", "fail", string.format("맞은 것이 없는 지점 %d / %d: %s", result.failed, result.checked, joinList(result.samples, 3)))
	else
		add("RayGrid", "pass", string.format("볼륨 %d개 %d지점 모두 맞음", #volumes, result.checked))
	end
end

-- Streaming 행(W2-46). 런타임에서 게임 스크립트가 읽을 수 있는 값은 StreamingEnabled 하나뿐이다. StreamingIntegrityMode·StreamingMinRadius·
-- StreamingTargetRadius 는 읽으면 권한 오류('lacking capability PluginOrOpenCloud')라서 값마다 따로 pcall 로 읽고,
-- 못 읽은 값은 문제로 치지 않고 개수만 센다(읽힌 값은 2장 값과 대조한다). 네 값 전체의 대조는 Edit 점검이 맡는다(플러그인 권한이라 네 값이 읽힌다).
-- StreamingEnabled 는 필수 값이다: 못 읽거나 true 가 아니면 FAIL 이다(못 읽은 것을 넘기지 않는다).
-- 행 문구와 로그에는 오류 원문을 싣지 않는다(값 이름과 개수만). 읽기만 한다.
local function checkStreaming(add)
	local ws = workspaceRef()
	local okEnabled, enabled = pcall(function()
		return ws.StreamingEnabled
	end)
	if not okEnabled then
		add("Streaming", "fail", "StreamingEnabled를 읽지 못했다")
		return
	end
	local problems = {}
	if enabled ~= true then
		problems[#problems + 1] = "StreamingEnabled"
	end
	local unreadable = 0
	local function compare(name, expected)
		local ok, value = pcall(function()
			return ws[name]
		end)
		if not ok then
			unreadable += 1
		elseif value ~= expected then
			problems[#problems + 1] = name
		end
	end
	compare("StreamingIntegrityMode", Enum.StreamingIntegrityMode.MinimumRadiusPause)
	compare("StreamingMinRadius", STREAMING_MIN_RADIUS)
	compare("StreamingTargetRadius", STREAMING_TARGET_RADIUS)
	if #problems > 0 then
		add("Streaming", "fail", "2장 값과 다르다: " .. table.concat(problems, ", "))
	elseif unreadable > 0 then
		add("Streaming", "pass", string.format("StreamingEnabled true, 런타임에서 못 읽는 값 %d개(Edit 점검이 본다)", unreadable))
	else
		add("Streaming", "pass", "MinimumRadiusPause 64 / 1024")
	end
end

local function checkConfigNotes(add)
	local Config, err = get("Config")
	if Config == nil then
		add("HomePlots", "fail", "Config 모듈을 읽지 못했다 " .. tostring(err))
		return
	end
	if Config.Server.homePlotsDecided == false then
		add("HomePlots", "warn", "WARN 집 부지 수 미정(1주 차 사용처 없음)")
	else
		add("HomePlots", "pass", "집 부지 수 확정")
	end
	local d = BootCheck._deps
	local maxPlayers = if d and d.maxPlayers ~= nil then d.maxPlayers else Players.MaxPlayers
	if maxPlayers ~= Config.Server.maxPlayers then
		add("MaxPlayers", "warn", string.format("WARN Players.MaxPlayers %s / Config.Server.maxPlayers %s (진실 원본은 Open Cloud serverSize)", tostring(maxPlayers), tostring(Config.Server.maxPlayers)))
	else
		add("MaxPlayers", "pass", "Config.Server.maxPlayers와 같음")
	end
end

local function checkEnv(add)
	local data, err = get("DataTables")
	if data == nil then
		add("TestLogEnv", "fail", "Tables.Data를 읽지 못했다 " .. tostring(err))
		return
	end
	local problems = {}
	if data.ENV ~= "Test" and data.ENV ~= "Prod" then
		problems[#problems + 1] = "ENV는 Test 또는 Prod"
	end
	if data.ENV == "Prod" and data.TESTLOG_ENABLED ~= false then
		problems[#problems + 1] = "ENV = Prod이면 TESTLOG_ENABLED = false"
	end
	if data.ENV == "Test" and (type(data.ROUND) ~= "number" or data.ROUND < 0 or data.ROUND ~= math.floor(data.ROUND)) then
		problems[#problems + 1] = "ROUND는 0 이상 정수"
	end
	if #problems > 0 then
		add("TestLogEnv", "fail", table.concat(problems, " / "))
	else
		add("TestLogEnv", "pass", string.format("ENV %s ROUND %s TESTLOG %s", tostring(data.ENV), tostring(data.ROUND), tostring(data.TESTLOG_ENABLED)))
	end
end

local function checkStart(add)
	local template, templateErr = get("ProfileTemplate")
	local Config = get("Config")
	if template == nil or Config == nil then
		add("StartingState", "fail", "ProfileTemplate 또는 Config를 읽지 못했다 " .. tostring(templateErr))
		return
	end
	local problems = BootCheck.compareStart(template.get(), Config)
	if #problems > 0 then
		add("StartingState", "fail", joinList(problems, 3))
	else
		add("StartingState", "pass", "템플릿 시작 값 = Config.StartingState")
	end
end

local function checkServices(add)
	local Services = get("Services")
	local list = Services and Services.status() or {}
	local names, bad = {}, {}
	for _, entry in ipairs(list) do
		names[#names + 1] = entry.name
		if not (entry.inited and entry.started) then
			bad[#bad + 1] = entry.name
		end
	end
	if #list == 0 then
		add("Services", "fail", "발견된 서비스가 없다")
	elseif #bad > 0 then
		add("Services", "fail", "Init·Start가 끝나지 않음: " .. joinList(bad))
	else
		add("Services", "pass", string.format("%d개 Init·Start: %s", #list, joinList(names, 8)))
	end
end

local function checkCollision(add)
	local PlayerService = get("PlayerService")
	local group = PlayerService and PlayerService.COLLISION_GROUP
	if group == nil then
		add("CollisionGroup", "fail", "PlayerService를 읽지 못했다")
		return
	end
	local ok, collidable = pcall(function()
		if not PhysicsService:IsCollisionGroupRegistered(group) then
			return "unregistered"
		end
		return PhysicsService:CollisionGroupsAreCollidable(group, group)
	end)
	if ok and collidable == false then
		add("CollisionGroup", "pass", group .. " 그룹끼리 통과")
	else
		add("CollisionGroup", "fail", group .. " 그룹이 없거나 서로 충돌한다")
	end
end

local function checkQa(add)
	task.wait() -- QA 스크립트가 처음 한 번 돌고 난 뒤에 본다(라이브에서는 이때 이미 QA 폴더가 지워졌다)
	local present = BootCheck.isQaPresent()
	if present and not isStudio() then
		add("Qa", "fail", "qa=present: 라이브인데 QA가 남아 있다")
	else
		add("Qa", "pass", if present then "qa=present (Studio)" else "qa=absent")
	end
end

local CHECKS = {
	{ "MapRoot", checkMapRoot },
	{ "RemoteDefs", checkRemotes },
	{ "Strings", checkStrings },
	{ "CanQuery", checkContract },
	{ "Streaming", checkStreaming },
	{ "HomePlots", checkConfigNotes },
	{ "TestLogEnv", checkEnv },
	{ "StartingState", checkStart },
	{ "Services", checkServices },
	{ "CollisionGroup", checkCollision },
	{ "Qa", checkQa },
}

local LEVEL_LETTER = { pass = "I", skip = "I", warn = "W", fail = "E" }

function BootCheck.run()
	local rows = {}
	local counts = { pass = 0, warn = 0, skip = 0, fail = 0 }
	local function add(check, level, detail)
		rows[#rows + 1] = { check = check, ok = level ~= "fail", detail = detail, level = level }
		counts[level] += 1
	end
	for _, entry in ipairs(CHECKS) do
		local ok, err = pcall(entry[2], add)
		if not ok then
			add(entry[1], "fail", "점검 중 오류 " .. string.sub(tostring(err), 1, 100))
		end
	end
	for _, row in ipairs(rows) do
		Log.system("BootCheck", LEVEL_LETTER[row.level], row.check, { result = string.upper(row.level), detail = row.detail })
	end
	local allOk = counts.fail == 0
	Log.system("BootCheck", if allOk then "I" else "E", "summary", { pass = counts.pass, warn = counts.warn, skip = counts.skip, fail = counts.fail })
	return { ok = allOk, rows = rows }
end

return BootCheck
