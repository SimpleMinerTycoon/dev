--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.TargetSelector  [T15]
-- 조준: 어떤 광석 노드를 캘지 고른다(계획 4.4, UI 스펙 5.3.4). 누르고 있는 동안에만 8Hz(Config.Play.Mining.targetHz)로 다시 평가한다.
--   pick(ctx): number?          순수 함수. 후보 → 마우스 광선 → 유지(히스테리시스) → 자동 조준(정면 반각 안, 비었는데 서 있으면 사거리 안 전체) 순서로 고른다. 둘째 반환값 info = { source, heavyId }.
--   current(): number?          지금 고른 대상(NodeId). 누르지 않으면 nil. targetChanged: Signal(id, prevId)
--   heavy(): number?            겨눴지만 가방에 안 들어가는 노드(F1 '자리 부족' 칩). heavyChanged: Signal(id)
--   getRecord(id)·isLive(id)    노드 기록(모델, 경계 상자)과 전송 직전 살아 있는지 확인(MiningController 가 쓴다)
--   evaluateNow()               8Hz 를 기다리지 않고 지금 다시 고른다
--   exclude(id, seconds)·excludeUntilBagChange(id)·markDead(id)·clearCurrent()   서버 사유에 따른 후보 제외(MiningController 가 부른다)
-- 후보: Broken ~= true, Hp > 0, 노드 경계 상자까지 거리 ≤ Config.Mining.rangeStuds(10), Weight ≤ BagCapacity − BagKg + epsilon(F1).
-- 점수 = 거리 + 각도 × assistAngleWeight + (남이 3초 안에 깎은 노드면 +6). 시야는 캐릭터 정면 ±75°이고, 그 안이 비었는데 캐릭터가 서 있으면(이동 입력 없음, 몸이 멈춤, 땅 위, 카메라 고정 아님)
--   같은 점수로 사거리 안 전체에서 고른다('자리 부족' 칩 후보도 같다, W4-76). 현재 대상은 사거리 + 2 안이면 유지한다.
-- 뺀 노드(ctx.excluded)와 무게 판정은 따로 본다: 시간으로 잠깐 뺀 노드('time', OutOfRange·NodeGone 뒤)는 후보에도 '자리 부족' 칩 후보(heavy)에도 넣지 않고,
--   가방이 바뀔 때까지 뺀 노드('bag', 서버 TooHeavy 뒤)와 무게가 안 맞는 노드만 칩 후보다(VT15-4).
-- 거리는 서버와 같은 식이다(W3-69): HRP 위치와 노드 Model:GetBoundingBox() 상자 사이의 최단 거리. 상자는 노드를 처음 볼 때 한 번 계산해 캐시한다.
-- 서버에는 아무것도 보내지 않는다(표시만). 시험용 이음매(Edit 자체 점검만 쓴다):
--   TargetSelector._deps = { names, config, net, player, now }, _readCfg, _track, _untrack, _buildContext, _step, _reset

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)
local MiningInput = require(script.Parent.MiningInput)

local TargetSelector = {}
TargetSelector.Name = "TargetSelector"
TargetSelector.Order = 32
TargetSelector._deps = nil

local EMPTY = table.freeze({})
local NEAR_MARGIN = 8 -- 거친 거름: 사거리 + 유지 여유에 노드 크기를 더한 거리 밖은 계산하지 않는다
local DEAD_KEEP_SECONDS = 30
local OTHER_KEEP_SECONDS = 10
local PRUNE_ABOVE = 64
local STAND_SPEED = 4 -- '서 있다'(W4-76)의 수평 속도 상한(스터드/초). 가장 느린 걷기(가득 찬 가방)의 절반쯤이다. MoveTo 이동은 MoveDirection 이 0이라 속도로 가린다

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

local targetSignal, fireTarget = newSignal()
local heavySignal, fireHeavy = newSignal()
TargetSelector.targetChanged = targetSignal
TargetSelector.heavyChanged = heavySignal

local function dep(key, loader)
	local d = TargetSelector._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function namesModule()
	return dep("names", function()
		return require(ReplicatedStorage.Shared.Names)
	end)
end

local function configModule()
	return dep("config", function()
		return require(ReplicatedStorage.Shared.Config)
	end)
end

local function netClient()
	return dep("net", function()
		return require(Core.NetClient)
	end)
end

local function localPlayer()
	return dep("player", function()
		return Players.LocalPlayer
	end)
end

local function nowSeconds()
	local d = TargetSelector._deps
	if d ~= nil and d.now ~= nil then
		return d.now()
	end
	return os.clock()
end

-- ── 순수 함수 ──────────────────────────────────────────────────────────────────────────────

local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

-- 점에서 노드 경계 상자까지 최단 거리. 서버 NodeService.distanceTo 와 같은 식이다(상자 안쪽 성분을 뺀 길이).
local function boxDistance(point, cframe, half)
	local p = cframe:PointToObjectSpace(point)
	local dx = math.max(math.abs(p.X) - half.X, 0)
	local dy = math.max(math.abs(p.Y) - half.Y, 0)
	local dz = math.max(math.abs(p.Z) - half.Z, 0)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end
TargetSelector.boxDistance = boxDistance

-- 두 방향의 수평 각도 차(도). 한쪽이 거의 0이면 0.
local function angleBetween(a, b)
	local fa, fb = flat(a), flat(b)
	if fa.Magnitude < 1e-4 or fb.Magnitude < 1e-4 then
		return 0
	end
	return math.deg(math.acos(math.clamp(fa.Unit:Dot(fb.Unit), -1, 1)))
end
TargetSelector.angleBetween = angleBetween

-- 마우스 광선과 노드 사이 간격 = 광선에서 노드 중심까지 거리 − 노드 반경. 음수이면 광선이 노드를 지난다.
local function rayGap(node, pointer)
	local dir = pointer.direction
	if dir.Magnitude < 1e-6 then
		return math.huge
	end
	local unit = dir.Unit
	local center = node.cframe.Position
	local along = math.max(0, (center - pointer.origin):Dot(unit))
	local dist = (center - (pointer.origin + unit * along)).Magnitude
	local radius = math.max(node.half.X, node.half.Z)
	return dist - radius
end

local function isAlive(node)
	return node.broken ~= true and type(node.hp) == "number" and node.hp > 0
end

local function penaltyOf(node, now, cfg)
	local at = node.otherHitAt
	if at ~= nil then
		local age = now - at
		if age >= 0 and age <= cfg.othersSeconds then
			return cfg.othersPenalty
		end
	end
	return 0
end

-- 자동 조준: 정면 ±반각 안에서 점수(거리 + 각도 × 가중치 + 벌점)가 가장 낮은 것. 같으면 가까운 것, 그래도 같으면 작은 id.
-- 반각 안이 비었고 캐릭터가 서 있으면(ctx.standing == true) 같은 점수식으로 사거리 안 전체에서 한 번 더 고른다(W4-76, C-01). anyAngle = 반각을 보지 않는다.
local function bestAssist(entries, ctx, anyAngle)
	local cfg = ctx.cfg
	local facing = ctx.facing
	local aim = ctx.aim or facing
	local best, bestScore
	for _, e in ipairs(entries) do
		local toNode = e.node.cframe.Position - ctx.position
		local inCone = true
		if not anyAngle and facing ~= nil and angleBetween(facing, toNode) > cfg.halfAngleDeg then
			inCone = false
		end
		if inCone then
			local angle = 0
			if aim ~= nil then
				angle = angleBetween(aim, toNode)
			end
			local score = e.dist + angle * cfg.angleWeight + e.penalty
			local better = false
			if best == nil or score < bestScore - 1e-9 then
				better = true
			elseif math.abs(score - bestScore) <= 1e-9 then
				if e.dist < best.dist - 1e-9 or (math.abs(e.dist - best.dist) <= 1e-9 and e.node.id < best.node.id) then
					better = true
				end
			end
			if better then
				best, bestScore = e, score
			end
		end
	end
	if best ~= nil then
		return best.node.id
	end
	if not anyAngle and facing ~= nil and ctx.standing == true then
		return bestAssist(entries, ctx, true) -- 반각 안이 비었고 서 있다: 사거리 안 전체(걷는 중에는 넓히지 않는다)
	end
	return nil
end

-- ctx = {
--   position: Vector3            HRP 위치
--   facing: Vector3?             캐릭터 정면(시야 반각 판정). 없으면 방향 제한 없음
--   aim: Vector3?                카메라 시선(각도 점수). 없으면 facing
--   standing: boolean?           캐릭터가 서 있다(readEnv: 이동 입력 없음, 몸이 멈춤, 땅 위, 카메라 고정 아님). true 이고 반각 안이 비면 사거리 안 전체를 본다(W4-76). 그 밖에는 지금처럼 반각 안만
--   pointer: { origin, direction }?   마우스 광선(PC 에서만)
--   freeKg: number               BagCapacity − BagKg
--   now: number                  시각(초)
--   current: number?             지금 잡은 대상
--   excluded: { [id] = 'bag' | 'time' | true }?   서버 사유로 뺀 노드. 'bag' = 가방이 바뀔 때까지(TooHeavy), 'time'·true = 잠깐(칩 후보가 아니다)
--   nodes: { { id, cframe, half, weight, hp, broken, otherHitAt? } }
--   cfg: { range, hysteresis, forgiveness, halfAngleDeg, angleWeight, assistForMouse, othersPenalty, othersSeconds, epsilon }
-- }
function TargetSelector.pick(ctx)
	local cfg = ctx.cfg
	local excluded = ctx.excluded or EMPTY
	local now = ctx.now or 0
	local candidates = {} -- 사거리 안 + 가방에 들어가는 노드
	local heavy = {} -- 사거리 안 + 안 들어가는 노드(F1 '자리 부족')
	local keep = nil
	for _, node in ipairs(ctx.nodes) do
		if isAlive(node) then
			local dist = boxDistance(ctx.position, node.cframe, node.half)
			local kind = excluded[node.id] -- nil | 'bag' | 'time' | true
			if kind == false then
				kind = nil
			end
			local fits = (node.weight or 0) <= ctx.freeKg + cfg.epsilon and kind == nil
			if node.id == ctx.current and fits and dist <= cfg.range + cfg.hysteresis then
				keep = node
			end
			if dist <= cfg.range then
				local entry = { node = node, dist = dist, penalty = penaltyOf(node, now, cfg) }
				if fits then
					candidates[#candidates + 1] = entry
				elseif kind == nil or kind == "bag" then
					heavy[#heavy + 1] = entry -- 무게가 안 맞거나 서버가 TooHeavy 로 끝낸 노드(가방이 바뀌면 다시 판정)
				end
			end
		end
	end
	local heavyId = bestAssist(heavy, ctx)
	-- 1) 마우스 광선: 광선이 노드를 반경 + 관용 안에서 지나가면 그 노드가 우선(벌점은 순위에만 더한다)
	if ctx.pointer ~= nil then
		local bestNode, bestKey
		for _, e in ipairs(candidates) do
			local gap = rayGap(e.node, ctx.pointer)
			if gap <= cfg.forgiveness then
				local key = gap + e.penalty
				if bestKey == nil or key < bestKey then
					bestNode, bestKey = e.node, key
				end
			end
		end
		if bestNode ~= nil then
			return bestNode.id, { source = "pointer", heavyId = heavyId }
		end
	end
	-- 2) 유지: 살아 있고 들어가고 사거리 + 히스테리시스 안이면 그대로 둔다(깜빡임 방지)
	if keep ~= nil then
		return keep.id, { source = "keep", heavyId = heavyId }
	end
	-- 3) 자동 조준(마우스는 assistForMouse 가 켜져 있을 때만)
	if ctx.pointer == nil or cfg.assistForMouse then
		local id = bestAssist(candidates, ctx)
		if id ~= nil then
			return id, { source = "assist", heavyId = heavyId }
		end
	end
	return nil, { source = "none", heavyId = heavyId }
end

-- ── 노드 기록(CollectionService 태그 OreNode) ───────────────────────────────────────────────

local records = {} -- [Model] = record { model, id, cframe, half, basePivot, idConn }
local byId = {} -- [NodeId] = record
local otherHitAt = {} -- [NodeId] = 시각(남이 친 마지막 타격)
local deadIds = {} -- [NodeId] = 시각(NodeBroken 을 받은 노드. 속성이 늦어도 바로 죽은 것으로 본다)
local excludedIds = {} -- [NodeId] = { untilTime = number? , untilBag = boolean? }
local currentId = nil
local heavyId = nil
local cfgCache = nil
local started = false
local connections = {}
local loopToken = 0
local warnedStep = false

local function isPositiveInteger(v)
	return type(v) == "number" and v == v and v >= 1 and v % 1 == 0 and v < math.huge
end

local function attrName(key)
	return namesModule().Attr[key]
end

local function pruneTimes(map, now, keepSeconds)
	local n = 0
	for _ in pairs(map) do
		n += 1
	end
	if n <= PRUNE_ABOVE then
		return
	end
	for id, at in pairs(map) do
		if now - at > keepSeconds then
			map[id] = nil
		end
	end
end

local function track(model)
	if records[model] ~= nil or not model:IsA("Model") then
		return nil
	end
	local record = { model = model, id = nil, cframe = nil, half = nil, basePivot = nil }
	records[model] = record
	local nodeIdName = attrName("NodeId")
	local function adopt()
		local id = model:GetAttribute(nodeIdName)
		if isPositiveInteger(id) and record.id ~= id then
			if record.id ~= nil and byId[record.id] == record then
				byId[record.id] = nil
			end
			record.id = id
			byId[id] = record
		end
	end
	adopt()
	record.idConn = model:GetAttributeChangedSignal(nodeIdName):Connect(adopt)
	return record
end

local function untrack(model)
	local record = records[model]
	if record == nil then
		return
	end
	records[model] = nil
	if record.idConn ~= nil then
		record.idConn:Disconnect()
	end
	if record.id ~= nil then
		if byId[record.id] == record then
			byId[record.id] = nil
		end
		deadIds[record.id] = nil
		otherHitAt[record.id] = nil
		excludedIds[record.id] = nil
	end
end

-- 경계 상자를 처음 볼 때 한 번 계산해 캐시한다(W3-69). 기준 피벗도 이때 한 번 기억한다(MiningFeedback 의 흔들림이 되돌아갈 자리).
local function ensureBox(record)
	if record.cframe ~= nil then
		return true
	end
	local ok, cf, size = pcall(function()
		return record.model:GetBoundingBox()
	end)
	if not ok or cf == nil or size == nil or size.Magnitude < 1e-3 then
		return false
	end
	record.cframe = cf
	record.half = size * 0.5
	local okPivot, pivot = pcall(function()
		return record.model:GetPivot()
	end)
	if okPivot then
		record.basePivot = pivot
	end
	return true
end

function TargetSelector.getRecord(id)
	local record = byId[id]
	if record == nil then
		return nil
	end
	ensureBox(record)
	return record
end

-- 전송 직전 확인(조건 T15-1): 모델이 아직 있고, NodeId 속성이 같은 1 이상의 정수이고, Broken ~= true 이고, Hp > 0.
function TargetSelector.isLive(id)
	if not isPositiveInteger(id) then
		return false
	end
	local record = byId[id]
	if record == nil then
		return false
	end
	local model = record.model
	if model.Parent == nil then
		return false
	end
	local A = namesModule().Attr
	local nid = model:GetAttribute(A.NodeId)
	if not isPositiveInteger(nid) or nid ~= id then
		return false
	end
	if model:GetAttribute(A.Broken) == true or deadIds[id] ~= nil then
		return false
	end
	local hp = model:GetAttribute(A.Hp)
	return type(hp) == "number" and hp > 0
end

-- ── 평가 ─────────────────────────────────────────────────────────────────────────────────

function TargetSelector._readCfg()
	local Config = configModule()
	local m = Config.Play.Mining
	return {
		range = Config.Mining.rangeStuds,
		hysteresis = m.hysteresisStuds,
		forgiveness = m.aimForgivenessStuds,
		halfAngleDeg = m.assistHalfAngleDeg,
		angleWeight = m.assistAngleWeight,
		assistForMouse = m.assistForMouse,
		othersPenalty = m.othersPenaltyStuds,
		othersSeconds = m.othersPenaltySeconds,
		epsilon = Config.Play.Bag.epsilon,
		hz = m.targetHz,
	}
end

-- 지금 유효한 제외 표: 가방이 바뀔 때까지 뺀 것은 'bag', 시간으로 뺀 것은 'time'(만료된 것은 여기서 지운다).
local function excludedSnapshot(now)
	local set = {}
	for id, entry in pairs(excludedIds) do
		if entry.untilBag == true then
			set[id] = "bag"
		elseif entry.untilTime ~= nil and entry.untilTime > now then
			set[id] = "time"
		else
			excludedIds[id] = nil
		end
	end
	return set
end

-- env = { position, facing?, aim?, pointer?, standing?, bagKg, bagCapacity }. 가까운 노드만 모아 pick 에 넘길 ctx 를 만든다.
function TargetSelector._buildContext(env, now)
	local cfg = cfgCache or TargetSelector._readCfg()
	local A = namesModule().Attr
	local limit = cfg.range + cfg.hysteresis + NEAR_MARGIN
	local nodes = {}
	for model, record in pairs(records) do
		if record.id ~= nil and model.Parent ~= nil and ensureBox(record) then
			local center = record.cframe.Position
			if (center - env.position).Magnitude <= limit + record.half.Magnitude then
				nodes[#nodes + 1] = {
					id = record.id,
					cframe = record.cframe,
					half = record.half,
					weight = model:GetAttribute(A.Weight),
					hp = model:GetAttribute(A.Hp),
					broken = model:GetAttribute(A.Broken) == true or deadIds[record.id] ~= nil,
					otherHitAt = otherHitAt[record.id],
				}
			end
		end
	end
	return {
		position = env.position,
		facing = env.facing,
		aim = env.aim,
		pointer = env.pointer,
		standing = env.standing,
		freeKg = math.max(0, (env.bagCapacity or 0) - (env.bagKg or 0)),
		now = now,
		current = currentId,
		excluded = excludedSnapshot(now),
		nodes = nodes,
		cfg = cfg,
	}
end

local function readEnv()
	local player = localPlayer()
	if player == nil then
		return nil
	end
	local character = player.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if hrp == nil then
		return nil
	end
	local A = namesModule().Attr
	local camera = workspace.CurrentCamera
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local env = {
		position = hrp.Position,
		facing = hrp.CFrame.LookVector,
		aim = if camera ~= nil then camera.CFrame.LookVector else nil,
		-- 서 있다(W4-76) = 이동 입력이 없고(MoveDirection 크기가 거의 0, angleBetween 과 같은 1e-4) 몸도 멈춰 있고(수평 속도 < STAND_SPEED) 땅 위다(공중이 아니다).
		-- 탭·클릭 이동처럼 MoveTo 로 걷는 동안은 MoveDirection 이 0이라(탐침) 속도로 가린다. 입력이 있으면 속도와 상관없이 서 있지 않다(몸이 막혀 속도가 0이어도).
		-- 카메라 고정 이동(시프트 락·1인칭)은 카메라가 몸을 돌리고 MiningController 가 몸을 돌리지 않으므로(VT15-9) 서 있어도 넓히지 않는다(W4-111).
		standing = humanoid ~= nil
			and humanoid.MoveDirection.Magnitude < 1e-4
			and flat(hrp.AssemblyLinearVelocity).Magnitude < STAND_SPEED
			and humanoid.FloorMaterial ~= Enum.Material.Air
			and UserInputService.MouseBehavior ~= Enum.MouseBehavior.LockCenter,
		bagKg = player:GetAttribute(A.BagKg) or 0,
		bagCapacity = player:GetAttribute(A.BagCapacity) or 0,
	}
	if camera ~= nil and UIState.get("inputMode") == "MouseKeyboard" then
		local ok, location = pcall(function()
			return UserInputService:GetMouseLocation()
		end)
		if ok and location ~= nil then
			local ray = camera:ViewportPointToRay(location.X, location.Y)
			env.pointer = { origin = ray.Origin, direction = ray.Direction }
		end
	end
	return env
end

local function setCurrent(id)
	if id == currentId then
		return
	end
	local prev = currentId
	currentId = id
	fireTarget(id, prev)
end

local function setHeavy(id)
	if id == heavyId then
		return
	end
	heavyId = id
	fireHeavy(id)
end

local function step()
	local now = nowSeconds()
	pruneTimes(deadIds, now, DEAD_KEEP_SECONDS)
	pruneTimes(otherHitAt, now, OTHER_KEEP_SECONDS)
	local env = readEnv()
	local id, info = nil, nil
	if env ~= nil then
		id, info = TargetSelector.pick(TargetSelector._buildContext(env, now))
	end
	setCurrent(id)
	setHeavy(if info ~= nil then info.heavyId else nil)
end
TargetSelector._step = step

function TargetSelector.current()
	return currentId
end

function TargetSelector.heavy()
	return heavyId
end

-- 서버 MineState 를 받은 직후 같은 사유로 같은 노드를 되풀이해 고르지 않게, 유지 기억을 지우고 엄격한 사거리로 다시 고르게 한다.
function TargetSelector.clearCurrent()
	setCurrent(nil)
end

function TargetSelector.evaluateNow()
	if MiningInput.isHeld() then
		local ok, err = pcall(step)
		if not ok and not warnedStep then
			warnedStep = true
			warn("[SMT][TargetSelector] 평가 오류: " .. tostring(err))
		end
	end
end

-- 일정 시간 동안 후보에서 뺀다(예: OutOfRange 뒤 1.5초).
function TargetSelector.exclude(id, seconds)
	if not isPositiveInteger(id) then
		return
	end
	excludedIds[id] = { untilTime = nowSeconds() + (seconds or 1) }
end

-- 가방 속성(BagKg·BagCapacity)이 바뀔 때까지 뺀다(TooHeavy 뒤). 속성이 바뀌면 그때의 무게 판정이 다시 맡는다.
function TargetSelector.excludeUntilBagChange(id)
	if not isPositiveInteger(id) then
		return
	end
	excludedIds[id] = { untilBag = true }
end

function TargetSelector.isWeightExcluded(id)
	local entry = excludedIds[id]
	return entry ~= nil and entry.untilBag == true
end

local function clearBagExclusions()
	for id, entry in pairs(excludedIds) do
		if entry.untilBag == true then
			excludedIds[id] = nil
		end
	end
end

-- NodeBroken 을 받은 노드. 속성(Broken)이 늦게 와도 바로 후보에서 빠진다.
function TargetSelector.markDead(id)
	if isPositiveInteger(id) then
		deadIds[id] = nowSeconds()
	end
end

-- ── 루프와 시작 ────────────────────────────────────────────────────────────────────────────

local function stopLoop()
	loopToken += 1
end

local function startLoop()
	loopToken += 1
	local token = loopToken
	local hz = if cfgCache ~= nil and type(cfgCache.hz) == "number" and cfgCache.hz > 0 then cfgCache.hz else 8
	task.spawn(function()
		while token == loopToken do
			local ok, err = pcall(step)
			if not ok and not warnedStep then
				warnedStep = true
				warn("[SMT][TargetSelector] 평가 오류: " .. tostring(err))
			end
			task.wait(1 / hz)
		end
	end)
end

local function onHeldChanged(held)
	if held then
		startLoop()
	else
		stopLoop()
		setCurrent(nil)
		setHeavy(nil)
	end
end

function TargetSelector.Init()
	local Names = namesModule()
	local net = netClient()
	-- 남이 친 타격은 그 노드에 벌점을 준다. 내 타격(byUserId 가 나)은 벌점이 아니다.
	net.on(Names.Remote.MineHit, function(nodeId, _damage, _hpAfter, byUserId)
		local player = localPlayer()
		if isPositiveInteger(nodeId) and player ~= nil and byUserId ~= player.UserId then
			otherHitAt[nodeId] = nowSeconds()
		end
	end)
	net.on(Names.Remote.NodeBroken, function(nodeId)
		TargetSelector.markDead(nodeId)
	end)
end

function TargetSelector.Start()
	if started then
		return
	end
	started = true
	cfgCache = TargetSelector._readCfg()
	local Names = namesModule()
	local tag = Names.Tag.OreNode
	for _, inst in ipairs(CollectionService:GetTagged(tag)) do
		track(inst)
	end
	connections[#connections + 1] = CollectionService:GetInstanceAddedSignal(tag):Connect(track)
	connections[#connections + 1] = CollectionService:GetInstanceRemovedSignal(tag):Connect(untrack)
	local player = localPlayer()
	if player ~= nil then
		connections[#connections + 1] = player:GetAttributeChangedSignal(Names.Attr.BagKg):Connect(function()
			clearBagExclusions()
			TargetSelector.evaluateNow()
		end)
		connections[#connections + 1] = player:GetAttributeChangedSignal(Names.Attr.BagCapacity):Connect(function()
			clearBagExclusions()
			TargetSelector.evaluateNow()
		end)
	end
	connections[#connections + 1] = MiningInput.changed:Connect(onHeldChanged)
	if MiningInput.isHeld() then
		startLoop()
	end
end

-- 시험용 이음매 ---------------------------------------------------------------------------------
TargetSelector._track = track
TargetSelector._untrack = untrack
TargetSelector._clearBagExclusions = clearBagExclusions

function TargetSelector._noteOtherHit(id, at)
	otherHitAt[id] = at
end

function TargetSelector._reset()
	loopToken += 1
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	connections = {}
	for _, record in pairs(records) do
		if record.idConn ~= nil then
			record.idConn:Disconnect()
		end
	end
	records, byId, otherHitAt, deadIds, excludedIds = {}, {}, {}, {}, {}
	currentId, heavyId, cfgCache, started, warnedStep = nil, nil, nil, false, false
end

return TargetSelector
