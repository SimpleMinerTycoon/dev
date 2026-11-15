--!nonstrict
-- ServerScriptService.Server.Services.MovementService  [T11]  Order 50
-- 걷기 속도 · 순간이동 입구 · 1초 표본 · 사망 지점 부활과 끼임 규칙(계획 4.4 '게임 서비스', 4.10, 기준서 SB-MV-01·04·05·12·13, NR-03).
--   refresh(player) / expectedWalkSpeed(player) / teleport(player, cf) / onSample: Signal(player, position, t, ok) / lastSample(player)
-- 규칙(작업 T11 (가) 5~9, 결정 W3-05·W3-06·W3-16·W3-19)
--  * 걷기 속도: expected = Config.Formulas.walkSpeed(스피드 Lv, 근력 Lv, 적재 kg, 용량 kg). 입력은 프로필(Bag.Ore, Gear.BagTier, StatXp)과 Config 공식뿐이다(StatsService·BagService가 읽는다).
--    값이 바뀔 때만 MovementGuard.setWalkSpeed를 부른다(WalkSpeed는 그 입구로만 바꾼다). 캐릭터가 없으면 기대 속도만 저장하고 OnCharacterReady에서 적용한다.
--    refresh는 이 서비스의 OnPlayerReady 전에 불려도 오류 없이 기대 속도만 저장한다(Order 35·40이 50보다 먼저 돈다). 값은 늘 유한하다.
--  * teleport는 MovementGuard.teleport(player, cf) 한 줄 위임이다(인자 둘. 부활 텔레포트에 pending을 쓰지 않는다).
--  * 1초 표본: Start가 task.spawn 루프를 띄운다. 준비되고 살아 있는 플레이어마다 (player, 서버가 읽은 HRP 위치, Core.Clock.now(), MovementGuard.verifyNow(player, true))를
--    onSample로 내보내고 lastSample에 저장한다. ok = false 표본도 그대로 내보내고 쓰는 쪽이 무시한다. 이 루프는 신호를 만들지 않는다
--    (알려진 부작용: verifyNow가 MOVE_DEFERRED 시스템 카운트를 올린다. T18이 숫자를 적는다).
--  * 사망 지점 부활: Humanoid.Died 그 순간에 MovementGuard.lastGoodPosition과 Clock.now()를 보관하고(다음 캐릭터 생성이 기준점을 지운다) Stats.Deaths +1,
--    SessionMetrics resets +1을 센다(캐릭터당 1회). 다음 OnCharacterReady에서 Tables.Play.Respawn.mode가 DeathPoint이고 사망 기록이 있으면 목적지 = 사망 지점 + (0, 3, 0).
--    PlayArea.zoneAt(목적지) == PlayArea.zoneAt(사망 지점)일 때만 teleport로 옮긴다(다르거나 nil이면 스폰). 지면 광선은 걸지 않는다(사망 지점은 HRP 높이라 늘 실패한다).
--  * 끼임 규칙: 직전 사망 지점에서 수평 stuckRadius 안이고 stuckWindowSeconds 안의 두 번째 사망이면, 부팅 때 읽어 둔 ServerStorage.ZoneData.Zone<n>.Rescue 가운데
--    사망 지점에서 수평 stuckSearchRadius 안 가장 가까운 하나만 후보로 본다. 후보는 ① 사망 지점과 같은 존의 PlayArea 안 ② 지면 광선(후보 위 3스터드에서 아래로 6스터드,
--    Core.MapRoots만, 처음 맞은 파트에 태그 Ground) ③ teleport 경유를 모두 지켜야 쓴다. 후보가 없거나 하나라도 어긋나면 아무것도 하지 않는다(= 스폰, 엔진이 SpawnLocation에 놓았다).
--    스폰 폴백은 검증도 텔레포트도 하지 않는다. 판정은 순수 함수(_decideRespawn)다.
--  * 직전 사망 지점·시각은 플레이어별 메모리 값이다(프로필에 쓰지 않는다. 퇴장 때 지운다). 시계는 Core.Clock.now()만 쓴다.
--  * Start가 Players.RespawnTime = RESPAWN_SECONDS(3)를 pcall로 한 번 쓴다(G-12. 코드가 값을 가지면 플레이스를 레포로 다시 만들 수 있다. 실측 초는 T18이 적는다).
-- 시험용 이음매(Edit 자체 점검만 쓴다. 다른 모듈은 쓰지 않는다): MovementService._deps = { log, clock = { now }, movementGuard, playArea, metrics, getParts, isReady,
--   players, services = { isShuttingDown }, playTable, rescue, groundOk }. Edit에서 Start·루프를 돌리지 않는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

local Server = script.Parent.Parent -- ServerScriptService.Server (점검용 사본에서는 그 사본의 루트)
local Names = require(ReplicatedStorage.Shared.Names)
local Config = require(ReplicatedStorage.Shared.Config)

local MovementService = {}
MovementService.Name = "MovementService"
MovementService.Order = 50
MovementService._deps = nil

local RESPAWN_SECONDS = 3 -- G-12: 부활 대기 3초(W3-16). Players.RespawnTime을 코드가 갖는다.
local SAMPLE_SECONDS = 1 -- 1초 표본(계획 4.4)
local RESPAWN_LIFT = 3 -- 부활 높이: 사망 지점·구조 지점 위 3스터드(계획 4.10)
local RAY_UP = 3 -- 지면 광선: 점 위 3스터드에서 아래로 6스터드(계획 3장 규칙 5)
local RAY_DOWN = 6
local WALK_MIN, WALK_MAX = 4, 50 -- MovementGuard.setWalkSpeed와 같은 범위(SB-MV-01)

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = setmetatable({}, { __mode = "k" }) -- [player] = 아래 stateOf
local rescueByZone = {} -- [존 번호] = { { name, pos } } (Start에서 읽는다)
local stopped = false
local loaded = {}

-- Signal: :Connect(fn)이 :Disconnect()를 가진 표를 돌려준다. 핸들러마다 task.spawn(W3-04). 본보기는 Client.Core.UIState의 newSignal.
local function newSignal()
	local handlers = {}
	local signal = {}
	function signal:Connect(fn)
		local entry = { fn = fn }
		local connection = { Connected = true }
		handlers[#handlers + 1] = entry
		function connection:Disconnect()
			if not connection.Connected then
				return
			end
			connection.Connected = false
			local index = table.find(handlers, entry)
			if index then
				table.remove(handlers, index)
			end
		end
		return connection
	end
	local function fire(...)
		for _, entry in ipairs(table.clone(handlers)) do
			task.spawn(entry.fn, ...)
		end
	end
	return signal, fire
end

local onSample, fireSample = newSignal()
MovementService.onSample = onSample

local function dep(key, loader)
	local d = MovementService._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function late(folderName, moduleName)
	local cached = loaded[moduleName]
	if cached ~= nil then
		return cached
	end
	local folder = Server:FindFirstChild(folderName)
	local inst = folder and folder:FindFirstChild(moduleName)
	if inst ~= nil and inst:IsA("ModuleScript") then
		local ok, mod = pcall(require, inst)
		if ok then
			loaded[moduleName] = mod
			return mod
		end
	end
	return nil
end
MovementService._late = late

local function note(level, msg, fields)
	local logger = dep("log", function()
		local Log = late("Core", "Log")
		return if Log ~= nil then Log.get("Move") else nil
	end)
	if logger ~= nil then
		pcall(logger[level], logger, msg, fields)
	end
end

local function uidOf(player)
	local ok, uid = pcall(function()
		return player.UserId
	end)
	return if ok and type(uid) == "number" then uid else 0
end

-- 시계는 Core.Clock.now()만 쓴다(QA advanceTime이 이 시계를 앞당긴다). 시계 모듈이 없으면 0이다.
local function clockNow()
	local clock = dep("clock", function()
		return late("Core", "Clock")
	end)
	if clock ~= nil then
		return clock.now()
	end
	return 0
end

local function movementGuard()
	return dep("movementGuard", function()
		return late("Security", "MovementGuard")
	end)
end

local function playArea()
	return dep("playArea", function()
		return late("Security", "PlayArea")
	end)
end

local function sessionMetrics()
	return dep("metrics", function()
		return late("Core", "SessionMetrics")
	end)
end

local function isShuttingDown()
	local services = dep("services", function()
		return late("Core", "Services")
	end)
	if services ~= nil and type(services.isShuttingDown) == "function" then
		return services.isShuttingDown() == true
	end
	return false
end

local function getData(player)
	local dataService = S and S.DataService
	if dataService == nil then
		return nil
	end
	local ok, data = pcall(dataService.getData, player)
	if ok and type(data) == "table" then
		return data
	end
	return nil
end

-- 서버가 읽은 캐릭터 부품 { character, humanoid, root }. 죽었거나 HRP가 없으면 nil
local function getParts(player)
	local d = MovementService._deps
	if d ~= nil and d.getParts ~= nil then
		return d.getParts(player)
	end
	local playerService = S and S.PlayerService
	if playerService ~= nil then
		return playerService.getParts(player)
	end
	return nil
end

local function isReady(player)
	local d = MovementService._deps
	if d ~= nil and d.isReady ~= nil then
		return d.isReady(player) == true
	end
	local playerService = S and S.PlayerService
	return playerService ~= nil and playerService.isReady(player) == true
end

local function listPlayers()
	local d = MovementService._deps
	if d ~= nil and d.players ~= nil then
		return d.players()
	end
	return Players:GetPlayers()
end

-- 플레이어마다 한 표: 기대 속도, 마지막으로 적용한 값과 캐릭터, 지금 캐릭터, Died 연결, 사망 기록
local function stateOf(player)
	local ms = states[player]
	if ms == nil then
		ms = { expected = nil, applied = nil, appliedChar = nil, character = nil, diedConn = nil, diedFor = nil, lastDeath = nil, respawn = nil, last = nil }
		states[player] = ms
	end
	return ms
end

---------------------------------------------------------------- 걷기 속도

local function finite(x)
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- 기대 걷기 속도(순수에 가깝다: 프로필 -> StatsService·BagService -> Config 공식). 서비스가 없으면 Lv 1·빈 가방으로 본다.
local function computeExpected(player)
	local stats = S and S.StatsService
	local bag = S and S.BagService
	local spdLevel, strLevel, load, capacity = 1, 1, 0, Config.Bags[1].capacityKg
	if stats ~= nil then
		spdLevel = stats.getSpdLevel(player)
		strLevel = stats.getStrLevel(player)
	end
	if bag ~= nil then
		load = bag.getKg(player)
		capacity = bag.getCapacityKg(player)
	end
	local speed = Config.Formulas.walkSpeed(spdLevel, strLevel, load, capacity)
	if not finite(speed) then
		speed = Config.Movement.baseWalkSpeed
	end
	return math.clamp(speed, WALK_MIN, WALK_MAX)
end

-- 살아 있는 캐릭터에만 적용한다. 값이 바뀌었거나 새 캐릭터이거나 force일 때만 MovementGuard.setWalkSpeed를 부른다.
local function applyWalkSpeed(player, ms, force)
	local parts = getParts(player)
	if parts == nil or ms.expected == nil then
		return
	end
	if force or ms.applied ~= ms.expected or ms.appliedChar ~= parts.character then
		local guard = movementGuard()
		if guard == nil then
			return
		end
		ms.applied = ms.expected
		ms.appliedChar = parts.character
		guard.setWalkSpeed(player, ms.expected)
	end
end

function MovementService.expectedWalkSpeed(player)
	return computeExpected(player)
end

function MovementService.refresh(player)
	if player == nil then
		return
	end
	local ms = stateOf(player)
	ms.expected = computeExpected(player)
	applyWalkSpeed(player, ms, false)
end

function MovementService.teleport(player, cf)
	movementGuard().teleport(player, cf)
end

---------------------------------------------------------------- 1초 표본

-- 표본 하나: 준비되고 살아 있는 플레이어만. 죽었거나 HRP가 없으면 nil. ok = verifyNow(player, true)(부작용 없음, 거절해도 점수 0).
local function sampleOf(player)
	if not isReady(player) then
		return nil
	end
	local parts = getParts(player)
	if parts == nil or parts.root == nil then
		return nil
	end
	local guard = movementGuard()
	local ok = guard ~= nil and guard.verifyNow(player, true) == true
	return { pos = parts.root.Position, t = clockNow(), ok = ok }
end

local function takeSample(player)
	local sample = sampleOf(player)
	if sample == nil then
		return nil
	end
	stateOf(player).last = sample
	fireSample(player, sample.pos, sample.t, sample.ok)
	return sample
end

function MovementService.lastSample(player)
	local ms = states[player]
	local sample = if ms ~= nil then ms.last else nil
	if sample == nil then
		return nil, nil, nil
	end
	return sample.pos, sample.t, sample.ok
end

-- 모든 플레이어의 표본을 한 번씩. 플레이어마다 pcall이라 한 사람의 오류가 다른 사람의 표본을 막지 않는다.
local function sampleAll()
	for _, player in ipairs(listPlayers()) do
		local ok, err = pcall(takeSample, player)
		if not ok then
			note("error", "sample failed", { uid = uidOf(player), err = string.sub(tostring(err), 1, 120) })
		end
	end
end

-- 1초마다 sampleAll을 돈다. 종료 중이면 멈춘다. Start가 task.spawn으로 띄운다(Edit에서는 돌리지 않는다).
local function sampleLoop()
	while not stopped do
		task.wait(SAMPLE_SECONDS)
		if stopped or isShuttingDown() then
			return
		end
		sampleAll()
	end
end

---------------------------------------------------------------- 사망 지점 부활과 끼임 규칙

local function flat(a, b)
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

-- 지면 광선: 후보 위 3스터드에서 아래로 6스터드, Core.MapRoots만 대상, 처음 맞은 파트가 태그 Ground면 통과. 광선 실패·다른 태그는 실패.
-- 바닥 재질 속성·Humanoid 상태는 판정에 쓰지 않는다.
local function groundOk(point)
	local d = MovementService._deps
	if d ~= nil and d.groundOk ~= nil then
		return d.groundOk(point) == true
	end
	local mapRoots = late("Core", "MapRoots")
	if mapRoots == nil then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = mapRoots.get()
	local hit = workspace:Raycast(point + Vector3.new(0, RAY_UP, 0), Vector3.new(0, -RAY_DOWN, 0), params)
	return hit ~= nil and CollectionService:HasTag(hit.Instance, Names.Tag.Ground)
end
MovementService._groundOk = groundOk

-- 존 번호 -> 구조 지점 목록 { { name, pos } }. 부팅 때 읽은 표(Start). 시험에서는 이음매로 바꾼다.
local function rescueList(zone)
	local d = MovementService._deps
	local source = if d ~= nil and d.rescue ~= nil then d.rescue else rescueByZone
	return source[zone] or {}
end

-- 부활 위치를 정하는 순수 판정. in:
--   mode("DeathPoint" | "Spawn"), death = { pos, t }, prev = { pos, t }?(직전 사망), radius, window, search(Tables.Play.Respawn 값), lift,
--   zoneAt(pos) -> 존 번호?, candidates(zone) -> { { name, pos } }, groundOk(pos) -> boolean
-- out: kind("DeathPoint" | "Rescue" | "Spawn"), destination(Vector3?), why(서버가 정한 이름)
-- Spawn이면 아무것도 하지 않는다(엔진이 SpawnLocation에 놓았다. 검증도 텔레포트도 없다).
local function decideRespawn(input)
	if input.mode ~= "DeathPoint" then
		return "Spawn", nil, "mode"
	end
	local death = input.death
	if death == nil or death.pos == nil then
		return "Spawn", nil, "nodeath"
	end
	local zone = input.zoneAt(death.pos)
	if zone == nil then
		return "Spawn", nil, "zone"
	end
	local prev = input.prev
	local stuck = prev ~= nil
		and prev.pos ~= nil
		and death.t - prev.t <= input.window
		and flat(death.pos, prev.pos) <= input.radius
	if stuck then
		local best, bestDistance = nil, nil
		for _, candidate in ipairs(input.candidates(zone)) do
			local distance = flat(death.pos, candidate.pos)
			if distance <= input.search and (bestDistance == nil or distance < bestDistance) then
				best, bestDistance = candidate, distance
			end
		end
		if best == nil then
			return "Spawn", nil, "norescue"
		end
		local destination = best.pos + Vector3.new(0, input.lift, 0)
		if input.zoneAt(destination) ~= zone then
			return "Spawn", nil, "rescuezone"
		end
		if not input.groundOk(best.pos) then
			return "Spawn", nil, "rescueray"
		end
		return "Rescue", destination, "stuck"
	end
	local destination = death.pos + Vector3.new(0, input.lift, 0)
	if input.zoneAt(destination) ~= zone then
		return "Spawn", nil, "outside"
	end
	return "DeathPoint", destination, "first"
end
MovementService._decideRespawn = decideRespawn

-- Tables.Play.Respawn(값은 쓸 때마다 읽는다). 읽지 못하면 Spawn(아무것도 하지 않는다)
local function respawnTuning()
	local play = dep("playTable", function()
		return late("Tables", "Play")
	end)
	local r = if type(play) == "table" then play.Respawn else nil
	if type(r) ~= "table" then
		return { mode = "Spawn", radius = 0, window = 0, search = 0 }
	end
	return { mode = r.mode, radius = r.stuckRadius, window = r.stuckWindowSeconds, search = r.stuckSearchRadius }
end

-- Humanoid.Died 그 순간: 사망 지점·시각을 보관하고 Stats.Deaths +1, resets +1(캐릭터당 1회)
local function onDied(player, ms, character)
	if ms.diedFor == character then
		return
	end
	ms.diedFor = character
	local pos = nil
	local guard = movementGuard()
	if guard ~= nil then
		local ok, value = pcall(guard.lastGoodPosition, player)
		if ok and typeof(value) == "Vector3" then
			pos = value
		end
	end
	local record = { pos = pos, t = clockNow() }
	ms.respawn = { death = record, prev = ms.lastDeath }
	ms.lastDeath = record
	local data = getData(player)
	if data ~= nil and type(data.Stats) == "table" and type(data.Stats.Deaths) == "number" then
		data.Stats.Deaths += 1
	end
	local metrics = sessionMetrics()
	if metrics ~= nil then
		metrics.add(player, "resets", 1)
	end
end

-- 새 캐릭터를 사망 기록대로 옮긴다(Spawn이면 아무것도 하지 않는다)
local function respawnTo(player, pending)
	local tuning = respawnTuning()
	local area = playArea()
	local kind, destination, why = decideRespawn({
		mode = tuning.mode,
		death = pending.death,
		prev = pending.prev,
		radius = tuning.radius,
		window = tuning.window,
		search = tuning.search,
		lift = RESPAWN_LIFT,
		zoneAt = function(pos)
			return if area ~= nil then area.zoneAt(pos) else nil
		end,
		candidates = rescueList,
		groundOk = groundOk,
	})
	if kind ~= "Spawn" and destination ~= nil then
		MovementService.teleport(player, CFrame.new(destination))
	end
	-- 종류를 msg에 넣는다: Log의 (범주, msg) 5초 억제가 서로 다른 부활 종류를 가리지 않게(T18이 종류별로 줄을 센다)
	note("info", "respawn " .. kind, { uid = uidOf(player), why = why })
end

---------------------------------------------------------------- 서비스 틀

function MovementService.Init(registry)
	S = registry
end

-- 부팅 때 구조 지점을 읽는다: ServerStorage.ZoneData.Zone<n>.Rescue의 파트 위치(이름순). 양보하지 않는다.
local function loadRescue()
	local out = {}
	local zoneData = ServerStorage:FindFirstChild("ZoneData")
	if zoneData ~= nil then
		for _, zoneFolder in ipairs(zoneData:GetChildren()) do
			local number = tonumber(string.match(zoneFolder.Name, "^Zone(%d+)$"))
			local rescue = zoneFolder:FindFirstChild("Rescue")
			if number ~= nil and rescue ~= nil then
				local list = {}
				for _, slot in ipairs(rescue:GetChildren()) do
					if slot:IsA("BasePart") then
						list[#list + 1] = { name = slot.Name, pos = slot.Position }
					end
				end
				table.sort(list, function(a, b)
					return a.name < b.name
				end)
				out[number] = list
			end
		end
	end
	rescueByZone = out
end

function MovementService.Start()
	for _, name in ipairs({ "DataService", "PlayerService", "StatsService", "BagService" }) do
		if S == nil or S[name] == nil then
			error("MovementService: required service missing: " .. name)
		end
	end
	pcall(function()
		Players.RespawnTime = RESPAWN_SECONDS
	end)
	loadRescue()
	task.spawn(sampleLoop)
end

-- 이 서비스의 첫 기대 속도를 저장한다(캐릭터가 있으면 적용도 한다)
function MovementService.OnPlayerReady(player, data)
	MovementService.refresh(player)
end

-- 새 캐릭터: 기대 속도를 이 캐릭터에 적용하고, 지난 사망이 있으면 사망 지점(또는 구조 지점)으로 옮기고, Died를 연결한다.
function MovementService.OnCharacterReady(player, character, humanoid)
	local ms = stateOf(player)
	if ms.diedConn ~= nil then
		ms.diedConn:Disconnect()
		ms.diedConn = nil
	end
	ms.character = character
	ms.last = nil
	local pending = ms.respawn -- 지난 사망 기록(이 캐릭터를 옮길 곳)
	ms.respawn = nil
	-- Died는 다른 일보다 먼저 연결한다(뒤 단계가 실패해도 이 캐릭터의 사망은 센다)
	ms.diedConn = humanoid.Died:Connect(function()
		onDied(player, ms, character)
	end)
	local alive = humanoid.Health > 0
	if not alive then -- 훅이 늦게 돌아 Died를 놓친 경우
		onDied(player, ms, character)
	end
	ms.expected = computeExpected(player)
	applyWalkSpeed(player, ms, true)
	if pending ~= nil and alive then
		respawnTo(player, pending)
	end
end

function MovementService.OnCharacterRemoving(player, character)
	local ms = states[player]
	if ms == nil then
		return
	end
	if ms.diedConn ~= nil then
		ms.diedConn:Disconnect()
		ms.diedConn = nil
	end
	ms.character = nil
	ms.last = nil
end

function MovementService.OnPlayerLeaving(player)
	local ms = states[player]
	if ms ~= nil and ms.diedConn ~= nil then
		ms.diedConn:Disconnect()
	end
	states[player] = nil
end

function MovementService.OnShutdown()
	stopped = true
end

-- 시험용 이음매(Edit 자체 점검만 쓴다): 표본 하나·전체, 기대 속도, Tables.Play 값, 구조 지점 읽기
MovementService._takeSample = takeSample
MovementService._sampleAll = sampleAll
MovementService._computeExpected = computeExpected
MovementService._respawnTuning = respawnTuning
MovementService._loadRescue = loadRescue
MovementService._rescueList = rescueList

return MovementService
