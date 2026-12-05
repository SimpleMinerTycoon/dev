--!nonstrict
-- ServerScriptService.Server.Services.NodeService  [T12]  Order 65
-- 광석 노드: 스폰(OreSpawn 파트마다 구역 비율로 등급을 굴려 템플릿 복제), 증가 ID, 피해·파괴, 0.35초 뒤 제거,
-- 등급별 15/30/60초 뒤 다시 굴려 새 ID로 리스폰(자리 점유 연기), 가까운 노드 찾기, 계정별 통계(계획 4.2·4.4·4.10, 결정 W3-15).
--   · 노드의 진실은 이 모듈의 서버 표(정수 키)다. Workspace.Nodes는 보여 주기용 복제본이고 서버는 거기서 값을 읽지 않는다.
--   · 노드 속성은 아홉 개만 쓴다: NodeId, OreId, Grade, Zone, Band, Hp, MaxHp, Weight, Broken (+ Studio에서만 SpawnKey).
--     복제한 모델에서 템플릿 전용 속성(Width, HalfHeight, Variant)은 지운다(결정 문서 2.4 (6) '속성은 아홉 개뿐'. 클라이언트는 경계 상자로 위치를 잡는다).
--     respawnAt·contributions·deferredBy·슬롯 키·기여 비율 같은 서버 전용 값은 속성·이름·StringValue로 복제하지 않는다.
--   · 노드 모델 배치(PivotTo)는 이 파일만 한다(RT-57 허용처, 노드 모델에만 쓰고 플레이어에는 쓰지 않는다).
--   · 시계는 Core.Clock만 쓴다. 난수는 시드 없는 Random.new()이고 노드 ID·슬롯 키·시각으로 시드하지 않는다.
--   · Start는 양보하지 않는다. 192개 스폰은 task.spawn 스레드가 spawnBatch개마다 한 프레임씩 쉬며 한다.
--   · 시험용 이음매는 _ 접두사다(Edit 자체 점검만 쓴다). 서비스 밖에서 부르는 qa 접두 함수는 QA 명령 모듈만 부른다.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Core = script.Parent.Parent.Core
local Clock = require(Core.Clock)
local Log = require(Core.Log)
local Names = require(ReplicatedStorage.Shared.Names)
local Config = require(ReplicatedStorage.Shared.Config)

local Attr = Names.Attr

local NodeService = {}
NodeService.Name = "NodeService"
NodeService.Order = 65

-- 시험용 이음매(Edit 자체 점검만 쓴다): clock, isStudio, tables, getParts, players, random, templates, nodesFolder
NodeService._deps = nil

local logger = Log.get("Node")

-- 이 서비스 안 상수 ---------------------------------------------------------------------
local BREAK_EPS = 1e-6 -- 남은 HP가 이 이하이면 부서진 것으로 본다(소수 오차 흡수). MiningService의 파괴 예측과 같은 값이다.
local MAX_NODE_ID = 2147483647 -- 리모트 검증기 int(1, 2147483647)의 상한(계획 4.1, SB-AC-16)
local SPAWN_KEY_ATTR = "SpawnKey" -- Studio에서만 쓰는 디버그 속성 이름(PR-07). Names에 넣지 않는다
local MAX_ACCOUNTS = 200 -- 계정별 통계 표의 상한(W3-15). 넘으면 가장 오래 쓰지 않은 것부터 버린다
local MAX_WAIT_SAMPLES = 300 -- 계정마다 보관하는 입구 노드 대기 표본 수(TestLog와 같은 상한)
local MISSING_RETRY_SECONDS = 5 -- 템플릿·ID 문제로 못 만든 자리를 다시 시도하는 간격

local S = nil -- 서비스 레지스트리

-- 서버 표 -------------------------------------------------------------------------------
local nodes = {} -- [id] = NodeRecord (살아 있는 것 + 리스폰을 기다리는 죽은 것)
local slots = {} -- [spawnKey] = slot { key, cframe, zone, band, variant, forcedGrade, node }
local slotList = {} -- 키 순서로 정렬한 슬롯 배열
local waiting = {} -- [spawnKey] = true : 죽은 노드가 리스폰을 기다리는 슬롯
local pendingRemoval = {} -- 깨졌지만 모델을 아직 지우지 않은 레코드
local nextId = 1
local idOverflowLogged = false
local missingLogged = {}
local running = false
local ready = false
local nodesFolder = nil

local accounts = {} -- [uid] = { breaks, touched, shareSum, lowHpHits, waits, seq }
local accountCount = 0
local accountSeq = 0

local rng = Random.new() -- 시드 없음

-- 신호 ------------------------------------------------------------------------------------
-- 서비스·컨트롤러마다 같은 모양의 지역 구현(W3-04): Connect가 Disconnect를 가진 표를 돌려준다. 핸들러마다 task.spawn.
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

local onBroken, fireBroken = newSignal()
NodeService.onBroken = onBroken -- (node, byUserId, oneShot). 파괴 블록이 끝난 뒤에 발화한다(task.defer)

-- 이음매와 가까운 의존 ------------------------------------------------------------------
local function deps()
	return NodeService._deps
end

local function dep(key, loader)
	local d = deps()
	if d and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function clockNow()
	local d = deps()
	local f = d and d.clock
	if f then
		return f()
	end
	return Clock.now()
end

-- Studio 판정: 실제 엔진 값(real)이 먼저다. 시험용 이음매(_deps.isStudio)는 false(또는 false를 돌려주는 함수)일 때만 false로 조인다.
-- 값을 인자로 받는 순수 함수라 Edit에서 비 Studio를 모사해 시험한다(real이 false이면 이음매가 true여도 false다).
local function resolveStudio(real, d)
	if d ~= nil and (d.isStudio == false or (type(d.isStudio) == "function" and d.isStudio() == false)) then
		return false
	end
	return real == true
end
NodeService._resolveStudio = resolveStudio

local function isStudio()
	return resolveStudio(RunService:IsStudio(), deps())
end

local function playTables()
	return dep("tables", function()
		return require(script.Parent.Parent.Tables.Play)
	end)
end

local function playerParts(player)
	local d = deps()
	if d and d.getParts then
		return d.getParts(player)
	end
	local ps = S and S.PlayerService
	if ps and type(ps.getParts) == "function" then
		return ps.getParts(player)
	end
	return nil
end

local function playersList()
	local d = deps()
	if d and d.players then
		return d.players()
	end
	return Players:GetPlayers()
end

local function rollBasisPoints()
	local d = deps()
	if d and d.random then
		return d.random(1, 10000)
	end
	return rng:NextInteger(1, 10000)
end

local function isFinite(x)
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- 순수 함수 ------------------------------------------------------------------------------

-- 값(isStudio)을 인자로 받는 순수 판정이라 Edit에서 비 Studio를 모사해 시험한다(SpawnKey, qa 함수의 문).
local function studioGate(studio)
	return studio == true
end
NodeService._studioGate = studioGate

-- roll(1~10000)을 구역의 등급 비율(sharesBp: 등급 id -> 만분율, 합 10000)에 대어 등급 번호(index)를 돌려준다.
local function gradeFromRoll(sharesBp, roll)
	local acc, last = 0, 1
	for _, grade in ipairs(Config.OreGrades) do
		local share = sharesBp[grade.id] or 0
		if share > 0 then
			last = grade.index
		end
		acc += share
		if roll <= acc then
			return grade.index
		end
	end
	return last -- 합이 10000에 못 미치면 비율이 있는 마지막 등급
end
NodeService._gradeFromRoll = gradeFromRoll

-- 점과 경계 상자(중심 cframe, 반 크기 halfSize) 사이의 최단 거리. 상자 안이면 0. 값이 유한하지 않으면 무한대.
local function boxDistance(cframe, halfSize, position)
	if typeof(position) ~= "Vector3" then
		return math.huge
	end
	local m = position.Magnitude
	if m ~= m or m == math.huge then
		return math.huge
	end
	local p = cframe:PointToObjectSpace(position)
	local dx = math.max(math.abs(p.X) - halfSize.X, 0)
	local dy = math.max(math.abs(p.Y) - halfSize.Y, 0)
	local dz = math.max(math.abs(p.Z) - halfSize.Z, 0)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end
NodeService._boxDistance = boxDistance

-- 리스폰 자리 점유 연기 판정. blockers = 자리 반경 안에 있는 플레이어 uid(오름차순). 미룰 사람의 uid, 못 미루면 nil.
--   · 슬롯당 총 연기(deferTotal + retry)가 maxDefer를 넘으면 못 민다.
--   · 직전에 민 사람(deferredBy)은 연속으로 못 민다. 다른 사람이 남아 있으면 그 사람이 민다.
local function decideDefer(deferTotal, deferredBy, blockers, retry, maxDefer)
	if #blockers == 0 then
		return nil
	end
	if deferTotal + retry > maxDefer + 1e-9 then
		return nil
	end
	for _, uid in ipairs(blockers) do
		if uid ~= deferredBy then
			return uid
		end
	end
	return nil
end
NodeService._decideDefer = decideDefer

local function percentile(sorted, p)
	return sorted[math.max(1, math.ceil(#sorted * p))]
end

-- 입구 노드 대기 표본 -> { n, median, p90 } (TestLog와 같은 식. 표본이 없으면 모두 0)
local function waitSummary(samples)
	local n = #samples
	if n == 0 then
		return { n = 0, median = 0, p90 = 0 }
	end
	local sorted = table.clone(samples)
	table.sort(sorted)
	local mid
	if n % 2 == 1 then
		mid = sorted[(n + 1) / 2]
	else
		mid = (sorted[n / 2] + sorted[n / 2 + 1]) / 2
	end
	return { n = n, median = mid, p90 = percentile(sorted, 0.9) }
end

-- 계정 통계 ------------------------------------------------------------------------------

local function evictOldest()
	local oldestUid, oldestSeq = nil, math.huge
	for uid, account in pairs(accounts) do
		if account.seq < oldestSeq then
			oldestUid, oldestSeq = uid, account.seq
		end
	end
	if oldestUid ~= nil then
		accounts[oldestUid] = nil
		accountCount -= 1
	end
end

-- 계정 기록을 만들고(없으면) 갱신 순서를 올린다. 읽기 전용 조회에는 쓰지 않는다.
local function accountOf(uid)
	local account = accounts[uid]
	if account == nil then
		if accountCount >= MAX_ACCOUNTS then
			evictOldest()
		end
		account = { breaks = 0, touched = 0, shareSum = 0, lowHpHits = 0, waits = {}, seq = 0 }
		accounts[uid] = account
		accountCount += 1
	end
	accountSeq += 1
	account.seq = accountSeq
	return account
end

local function snapshot(account)
	local touched = account.touched
	return {
		breaks = account.breaks,
		lastHitRatio = if touched > 0 then account.breaks / touched else 0,
		damageShare = if touched > 0 then account.shareSum / touched else 0,
		lowHpHits = account.lowHpHits,
		nodeWait = waitSummary(account.waits),
	}
end

-- 한 번의 타격을 계정 통계에 넣는다. firstOnNode = 이 계정이 이 노드를 처음 친 것, othersDamaged = 다른 사람이 이미 깎은 노드.
local function recordHit(uid, rec, firstOnNode, othersDamaged, hpBefore, swingDamage, applied, broke)
	local account = accountOf(uid)
	if firstOnNode then
		account.touched += 1
		if othersDamaged and hpBefore <= swingDamage + BREAK_EPS then
			account.lowHpHits += 1 -- 남이 깎은 노드의 마무리 직전 상태에 처음 친 타격
		end
	end
	account.shareSum += applied / rec.maxHp
	if broke then
		account.breaks += 1
	end
end

-- 계정별 통계. 세 모양을 받는다: stats(uid), stats(player), stats()(전체 표, uid 키).
-- 값은 숫자뿐이다. 기록이 없는 uid는 nil. 퇴장 뒤에도 남는다(TestLog.capture가 퇴장 훅 뒤 release 안에서 읽는다, W3-15).
function NodeService.stats(who)
	if who == nil then
		local out = {}
		for uid, account in pairs(accounts) do
			out[uid] = snapshot(account)
		end
		return out
	end
	local uid = who
	if type(who) ~= "number" then
		local ok, value = pcall(function()
			return who.UserId
		end)
		uid = if ok then value else nil
	end
	local account = if type(uid) == "number" then accounts[uid] else nil
	if account == nil then
		return nil
	end
	return snapshot(account)
end

-- MiningService가 입구 노드 대기 표본(초)을 넣는다(T12 안의 연결. 다른 작업은 부르지 않는다).
function NodeService.noteNodeWait(uid, secs)
	if not isFinite(uid) or not isFinite(secs) or secs < 0 then
		return
	end
	local account = accountOf(uid)
	local waits = account.waits
	waits[#waits + 1] = secs
	if #waits > MAX_WAIT_SAMPLES then
		table.remove(waits, 1)
	end
end

-- 노드 만들기 ------------------------------------------------------------------------------

local function nodeParent()
	return dep("nodesFolder", function()
		return nodesFolder
	end)
end

local function templateFor(oreId, variant)
	local root = dep("templates", function()
		local assets = ServerStorage:FindFirstChild("Assets")
		return assets and assets:FindFirstChild("Ores")
	end)
	if root == nil then
		return nil
	end
	local template = root:FindFirstChild(string.format("Ore_%s_V%d", oreId, variant))
	if template == nil and variant ~= 1 then
		template = root:FindFirstChild(string.format("Ore_%s_V1", oreId))
	end
	if template ~= nil and template:IsA("Model") then
		return template
	end
	return nil
end

local function chooseGrade(slot)
	if slot.forcedGrade ~= nil then
		return slot.forcedGrade
	end
	local band = Config.ById.DepthBand[slot.band]
	return gradeFromRoll(band.gradeSharesBp, rollBasisPoints())
end

local function setNodeAttr(rec, name, value)
	local inst = rec.instance
	if inst ~= nil then
		pcall(inst.SetAttribute, inst, name, value)
	end
end

local function removeInstance(rec)
	local inst = rec.instance
	rec.instance = nil
	if inst ~= nil then
		pcall(inst.Destroy, inst)
	end
end

-- 슬롯 하나에 새 노드를 만든다. 돌려주는 값: 레코드, 또는 (nil, 이유). 아이디는 만들기에 성공했을 때만 쓴다.
local function buildNode(slot, id, gradeIndex)
	local zoneCfg = Config.Zones[slot.zone]
	local oreId = zoneCfg and zoneCfg.oreIds[gradeIndex]
	local ore = oreId and Config.ById.Ore[oreId]
	if ore == nil then
		return nil, "ore"
	end
	local template = templateFor(oreId, slot.variant)
	if template == nil then
		return nil, "template"
	end
	local model = template:Clone()
	model.Name = "Node_" .. id
	model:PivotTo(slot.cframe)
	local boxCFrame, boxSize = model:GetBoundingBox() -- 거리 판정용 경계 상자: 한 번 계산해 캐시한다
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") then
			part.Anchored = true
		end
	end
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	for _, templateOnly in ipairs({ Attr.Width, Attr.HalfHeight, Attr.Variant }) do
		model:SetAttribute(templateOnly, nil) -- 템플릿 전용 속성은 노드에 남기지 않는다(속성은 아홉 개뿐)
	end
	model:SetAttribute(Attr.NodeId, id)
	model:SetAttribute(Attr.OreId, oreId)
	model:SetAttribute(Attr.Grade, gradeIndex)
	model:SetAttribute(Attr.Zone, slot.zone)
	model:SetAttribute(Attr.Band, slot.band)
	model:SetAttribute(Attr.Hp, ore.hp)
	model:SetAttribute(Attr.MaxHp, ore.hp)
	model:SetAttribute(Attr.Weight, ore.weight)
	model:SetAttribute(Attr.Broken, false)
	if studioGate(isStudio()) then
		model:SetAttribute(SPAWN_KEY_ATTR, slot.key)
	end
	CollectionService:AddTag(model, Names.Tag.OreNode)
	model.Parent = nodeParent()
	local rec = {
		id = id,
		spawnKey = slot.key,
		zone = slot.zone,
		band = slot.band,
		grade = gradeIndex,
		oreId = oreId,
		hp = ore.hp,
		maxHp = ore.hp,
		weight = ore.weight,
		alive = true,
		cframe = boxCFrame,
		halfSize = boxSize * 0.5,
		instance = model,
		respawnAt = nil,
		contributions = {},
		deferredBy = nil,
		deferTotal = 0,
	}
	return rec
end

-- 슬롯을 채운다(첫 스폰·리스폰 공통). 이전 레코드는 표에서 지운다. 돌려주는 값: 레코드, 또는 (nil, 이유).
local function spawnInto(slot)
	if nextId > MAX_NODE_ID then
		if not idOverflowLogged then
			idOverflowLogged = true
			logger:error("node id exhausted", { limit = MAX_NODE_ID })
		end
		return nil, "id"
	end
	local id = nextId
	local rec, why = buildNode(slot, id, chooseGrade(slot))
	if rec == nil then
		if not missingLogged[slot.key] then
			missingLogged[slot.key] = true
			logger:error("node build failed " .. slot.key, { key = slot.key, why = why })
		end
		return nil, why
	end
	nextId = id + 1
	local old = slot.node
	if old ~= nil then
		nodes[old.id] = nil
		removeInstance(old)
	end
	waiting[slot.key] = nil
	slot.node = rec
	nodes[id] = rec
	return rec
end
NodeService._spawnInto = spawnInto
NodeService._slot = function(key)
	return slots[key]
end
NodeService._isReady = function()
	return ready
end

-- 슬롯 등록 ------------------------------------------------------------------------------

-- 원본 목록(list: { key, cframe, zone, band, variant, forcedGrade? })을 검사해 슬롯 표를 만든다. 잘못된 항목은 건너뛴다.
local function registerSlots(list)
	slots, slotList, waiting, pendingRemoval, nodes = {}, {}, {}, {}, {}
	local maxNodes = playTables().Nodes.maxNodes
	local sorted = table.clone(list)
	table.sort(sorted, function(a, b)
		return tostring(a.key) < tostring(b.key)
	end)
	local skipped = 0
	for _, item in ipairs(sorted) do
		local variant = if item.variant == nil then 1 else item.variant
		local forced = item.forcedGrade
		local valid = type(item.key) == "string"
			and slots[item.key] == nil
			and typeof(item.cframe) == "CFrame"
			and isFinite(item.zone)
			and Config.Zones[item.zone] ~= nil
			and type(item.band) == "string"
			and Config.ById.DepthBand[item.band] ~= nil
			and isFinite(variant)
			and variant >= 1
			and variant % 1 == 0
			and (forced == nil or (isFinite(forced) and forced >= 1 and forced <= #Config.OreGrades and forced % 1 == 0))
		if valid and #slotList < maxNodes then
			local slot = {
				key = item.key,
				cframe = item.cframe,
				zone = item.zone,
				band = item.band,
				variant = variant,
				forcedGrade = forced,
				node = nil,
			}
			slots[slot.key] = slot
			slotList[#slotList + 1] = slot
		else
			skipped += 1
		end
	end
	if skipped > 0 then
		logger:warn("ore spawns skipped", { skipped = skipped, kept = #slotList })
	end
	return #slotList
end
NodeService._registerSlots = registerSlots

-- 태그 OreSpawn 파트를 읽어 값으로 복사한다(읽기 전용. 파트 참조를 쥐지 않는다). Grade 속성이 있으면 그 등급으로 강제한다.
local function readSpawns()
	local list = {}
	local seen = {}
	for _, spawnPart in ipairs(CollectionService:GetTagged(Names.Tag.OreSpawn)) do
		if spawnPart:IsA("BasePart") then
			local key = spawnPart.Name
			if seen[key] then
				key = spawnPart:GetFullName() -- 이름이 겹치면 전체 경로로 구분한다
			end
			seen[key] = true
			list[#list + 1] = {
				key = key,
				cframe = spawnPart.CFrame,
				zone = spawnPart:GetAttribute(Attr.Zone),
				band = spawnPart:GetAttribute(Attr.Band),
				variant = spawnPart:GetAttribute(Attr.Variant),
				forcedGrade = spawnPart:GetAttribute(Attr.Grade),
			}
		end
	end
	return list
end
NodeService._readSpawns = readSpawns

-- 리스폰 ---------------------------------------------------------------------------------

-- 슬롯 위치(수평) 반경 안에 있는 살아 있는 플레이어의 uid(오름차순)
local function blockersAt(position, radius)
	local list = {}
	for _, p in ipairs(playersList()) do
		local parts = playerParts(p)
		local root = parts and parts.root
		if root ~= nil then
			local delta = root.Position - position
			if math.sqrt(delta.X * delta.X + delta.Z * delta.Z) <= radius then
				list[#list + 1] = p.UserId
			end
		end
	end
	table.sort(list)
	return list
end

local function tryRespawn(slot, rec, now, play)
	local blockers = blockersAt(slot.cframe.Position, play.respawnBlockRadius)
	local who = decideDefer(rec.deferTotal, rec.deferredBy, blockers, play.respawnRetry, play.respawnMaxDefer)
	if who ~= nil then
		rec.deferTotal += play.respawnRetry
		rec.deferredBy = who
		rec.respawnAt = now + play.respawnRetry
		return
	end
	local new = spawnInto(slot)
	if new == nil then
		rec.respawnAt = now + MISSING_RETRY_SECONDS
	end
end

-- 한 번의 리스폰 판정(단일 루프가 respawnTick마다 부른다). 노드마다 스레드를 만들지 않는다.
local function respawnStep(now)
	local play = playTables().Nodes
	local i = 1
	while i <= #pendingRemoval do
		local rec = pendingRemoval[i]
		if now >= rec.removeAt then
			removeInstance(rec)
			table.remove(pendingRemoval, i)
		else
			i += 1
		end
	end
	for key in pairs(waiting) do
		local slot = slots[key]
		local rec = slot and slot.node
		if rec == nil or rec.alive then
			waiting[key] = nil
		elseif now >= rec.respawnAt then
			tryRespawn(slot, rec, now, play)
		end
	end
end
NodeService._step = respawnStep

local function spawnAll()
	local batch = math.max(1, playTables().Nodes.spawnBatch)
	local count, made = 0, 0 -- count = 돈 슬롯 수, made = 실제로 만든 노드 수
	for _, slot in ipairs(slotList) do
		if slot.node == nil then
			local ok, result = pcall(spawnInto, slot)
			if not ok then
				logger:error("node spawn failed " .. slot.key, { key = slot.key, err = string.sub(tostring(result), 1, 160) })
			elseif result ~= nil then
				made += 1
			end
		end
		count += 1
		if count % batch == 0 then
			task.wait()
		end
	end
	ready = true
	logger:info("nodes ready", { nodes = made, slots = count })
end
NodeService._spawnAll = spawnAll

local function respawnLoop()
	while running do
		task.wait(playTables().Nodes.respawnTick)
		local ok, err = pcall(respawnStep, clockNow())
		if not ok then
			logger:error("node respawn step failed", { err = string.sub(tostring(err), 1, 160) })
		end
	end
end

-- 조회·피해 --------------------------------------------------------------------------------

function NodeService.getNode(nodeId)
	return nodes[nodeId]
end

function NodeService.distanceTo(node, position)
	if node == nil or node.cframe == nil or node.halfSize == nil then
		return math.huge
	end
	return boxDistance(node.cframe, node.halfSize, position)
end

-- amount만큼 피해를 준다. source = { userId }. 노드가 없거나 이미 죽었거나 값이 잘못되면 nil.
-- 파괴 블록(MiningService) 안에서 불리므로 양보하지 않는다. onBroken은 task.defer로 블록이 끝난 뒤에 발화한다.
function NodeService.damageNode(nodeId, amount, source)
	local rec = nodes[nodeId]
	if rec == nil or not rec.alive then
		return nil
	end
	if not isFinite(amount) or amount <= 0 then
		return nil
	end
	local uid = if type(source) == "table" then source.userId else nil
	if not isFinite(uid) then
		return nil
	end
	local now = clockNow()
	local hpBefore = rec.hp
	local raw = hpBefore - amount
	local broke = raw <= BREAK_EPS
	local hpAfter = if broke then 0 else math.floor(raw * 1e6 + 0.5) / 1e6
	local applied = if broke then hpBefore else amount
	local oneShot = broke and hpBefore >= rec.maxHp - BREAK_EPS

	local firstOnNode = rec.contributions[uid] == nil
	local othersDamaged = firstOnNode and next(rec.contributions) ~= nil
	rec.contributions[uid] = (rec.contributions[uid] or 0) + applied
	recordHit(uid, rec, firstOnNode, othersDamaged, hpBefore, amount, applied, broke)

	rec.hp = hpAfter
	setNodeAttr(rec, Attr.Hp, hpAfter)
	if broke then
		local play = playTables().Nodes
		local gradeCfg = Config.OreGrades[rec.grade]
		rec.alive = false
		rec.deadAt = now -- 죽은 시각(Core.Clock). MiningService 가 방금 죽은 노드로 늦게 온 MineStart 를 가린다(W4-62). 서버 표 칸이고 속성·이름으로 복제하지 않는다
		rec.deferTotal = 0
		rec.deferredBy = nil
		rec.removeAt = now + play.brokenLinger
		rec.respawnAt = now + gradeCfg.respawnSeconds -- 깨진 순간부터 센다(0.35초 남기는 시간이 그 안에 들어 있다)
		setNodeAttr(rec, Attr.Broken, true)
		waiting[rec.spawnKey] = true
		pendingRemoval[#pendingRemoval + 1] = rec
		task.defer(fireBroken, rec, uid, oneShot)
	end
	return { applied = applied, hpBefore = hpBefore, hpAfter = hpAfter, broke = broke, oneShot = oneShot }
end

-- position에서 가장 가까운 노드. filter = { zone?, band?, oreId?, aliveOnly? }. 같은 거리면 id가 작은 쪽.
-- 스폰이 덜 끝났으면 있는 것만 본다.
function NodeService.findNearest(position, filter)
	if typeof(position) ~= "Vector3" then
		return nil
	end
	local f = if type(filter) == "table" then filter else {}
	local best, bestDistance = nil, math.huge
	for id, rec in pairs(nodes) do
		if
			(f.aliveOnly ~= true or rec.alive)
			and (f.zone == nil or rec.zone == f.zone)
			and (f.band == nil or rec.band == f.band)
			and (f.oreId == nil or rec.oreId == f.oreId)
		then
			local d = (rec.cframe.Position - position).Magnitude
			if d == d and (d < bestDistance or (d == bestDistance and best ~= nil and id < best.id)) then
				best, bestDistance = rec, d
			end
		end
	end
	return best
end

-- QA 전용(Studio에서만 동작한다. 첫 줄에서 문을 본다) ---------------------------------------

-- 죽은 노드를 지금 다시 만든다(target = 'all' 또는 노드 id). 살아 있는 노드 id를 주면 그 자리를 다시 굴려 바꾼다.
-- 돌려주는 값: 새 노드 id 배열, 또는 문이 닫혔으면 nil.
function NodeService.qaForceRespawn(target)
	if not studioGate(isStudio()) then
		return nil
	end
	local made = {}
	local function refill(slot)
		local old = slot.node
		local wasAlive = old ~= nil and old.alive
		if wasAlive then
			old.alive = false -- 서 있던 노드를 버리고 새로 굴린다. 이 노드를 치던 세션은 다음 점검에서 NodeGone으로 끝난다
		end
		local new = spawnInto(slot)
		if new ~= nil then
			made[#made + 1] = new.id
		elseif wasAlive then
			old.alive = true -- 새 노드를 못 만들었으면(ID 소진, 템플릿 없음) 옛 노드를 그대로 둔다
		end
	end
	if target == "all" then
		local keys = {}
		for key in pairs(waiting) do
			keys[#keys + 1] = key
		end
		table.sort(keys)
		for _, key in ipairs(keys) do
			if slots[key] ~= nil then
				refill(slots[key])
			end
		end
	elseif type(target) == "number" then
		local rec = nodes[target]
		if rec ~= nil and slots[rec.spawnKey] ~= nil then
			refill(slots[rec.spawnKey])
		end
	end
	return made
end

-- 살아 있는 노드의 HP를 정한다(0 초과, MaxHp 이하). 돌려주는 값: 정한 HP, 안 되면 nil.
function NodeService.qaSetNodeHp(nodeId, hp)
	if not studioGate(isStudio()) then
		return nil
	end
	local rec = nodes[nodeId]
	if rec == nil or not rec.alive or not isFinite(hp) or hp <= BREAK_EPS or hp > rec.maxHp then
		return nil
	end
	rec.hp = math.floor(hp * 1e6 + 0.5) / 1e6
	setNodeAttr(rec, Attr.Hp, rec.hp)
	return rec.hp
end

-- 다음에 줄 노드 id를 n만큼 올린다. 0 이상의 정수만 받고 2147483646 이하로 자른다(줄이지는 않는다). 돌려주는 값: 다음 id.
function NodeService.qaAdvanceIds(n)
	if not studioGate(isStudio()) then
		return nil
	end
	if not isFinite(n) or n < 0 or n % 1 ~= 0 then
		return nil
	end
	nextId = math.max(nextId, math.min(nextId + n, MAX_NODE_ID - 1))
	return nextId
end

-- 서비스 틀 ------------------------------------------------------------------------------

function NodeService.Init(registry)
	S = registry
end

-- 양보하지 않는다. 폴더를 만들고 슬롯을 등록한 뒤 스폰·리스폰은 task.spawn 스레드가 맡는다.
function NodeService.Start()
	local folder = Workspace:FindFirstChild("Nodes")
	if folder ~= nil and folder:IsA("Folder") then
		folder:ClearAllChildren()
	else
		if folder ~= nil then
			folder:Destroy()
		end
		folder = Instance.new("Folder")
		folder.Name = "Nodes"
		folder.Parent = Workspace
	end
	nodesFolder = folder
	ready = false
	registerSlots(readSpawns())
	running = true
	task.spawn(spawnAll)
	task.spawn(respawnLoop)
end

function NodeService.OnShutdown()
	running = false
end

return NodeService
