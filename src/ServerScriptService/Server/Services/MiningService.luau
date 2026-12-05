--!nonstrict
-- ServerScriptService.Server.Services.MiningService  [T12]  Order 70
-- 채광 서버: MineStart·MineStop 처리, 단일 Heartbeat 타격 루프, 매 타격 재검사, 파괴·보상 한 블록(계획 4.1·4.4·4.10, 결정 W3-15~W3-20).
--   · 플레이어당 세션 1개, 틱당 최대 1타격. nextHitAt은 플레이어마다 하나(Core.Clock 기준)이고 노드가 바뀌어도 위상을 유지한다.
--     nextHitAt이 nil이면 치지 않는다. 접속 때(OnPlayerReady) now + joinHitDelay. 시작 때 nextHitAt = max(nextHitAt, now + firstSwingDelay)라
--     시작·중지를 되풀이해도 간격을 앞당기지 못한다. 타격 뒤 nextHitAt = max(nextHitAt + 간격, now - 간격 x (maxCatchup - 1)).
--   · MineStart 검사 순서(조건 T12-1): 생존·HRP -> 노드 표 조회 -> 노드 생존·존 해금 -> verifyNow(false) -> 곡괭이 장착 -> 거리.
--     신호는 MINE_NONODE·MINE_FAR뿐이고 d에 노드 ID를 싣지 않는다. 프로필 쓰기는 없다.
--     죽은 노드는 죽은 지 SecurityConfig.Mining.DEAD_NODE_GRACE 안이면 신호 없이 NodeGone 으로만 거절한다(W4-62. 누가 깼는지 보지 않는다).
--   · 매 타격 재검사 순서(조건 T12-4): 생존·HRP -> 프로필 -> 킵얼라이브 -> 노드 생존 -> 거리 -> verifyNow(true) -> 장착 -> 가방(canFit).
--     어느 단계에서 끝나도 노드 HP는 그대로다. 매 타격 재검사에서 끝날 때는 신호를 내지 않는다(걸어서 멀어지는 정직한 이탈일 수 있다).
--   · 곡괭이 장착은 ToolService.isPickaxeEquipped만 본다(읽기 전용). 다시 쥐여 주는 것은 ToolService뿐이다(W3-17, W3-70).
--   · 파괴·보상은 한 동기 블록이다. 그 타격이 파괴가 되는지 먼저 계산하고, 파괴라면 수령자의 BagService.addOre를 먼저 불러 true일 때만
--     NodeService.damageNode(HP와 죽음)를 쓴다. false면 아무것도 바꾸지 않고 타격 전체를 취소한다(W3-18).
--   · 시험용 이음매는 _ 접두사다(Edit 자체 점검만 쓴다). 서비스 밖에서 부르는 qa 접두 함수는 QA 명령 모듈만 부른다.
-- 훅은 양보하지 않는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Core = script.Parent.Parent.Core
local Clock = require(Core.Clock)
local Log = require(Core.Log)
local Names = require(ReplicatedStorage.Shared.Names)
local Config = require(ReplicatedStorage.Shared.Config)

local Attr = Names.Attr
local Reason = Names.Reason

local MiningService = {}
MiningService.Name = "MiningService"
MiningService.Order = 70

-- 시험용 이음매(Edit 자체 점검만 쓴다): clock, isStudio, tables, securityConfig, remotes, movementGuard, enforcement,
-- sessionMetrics, testLog, getParts, playerByUserId, isPresent
MiningService._deps = nil

local logger = Log.get("Mining")

-- 이 서비스 안 상수 ---------------------------------------------------------------------
local BREAK_EPS = 1e-6 -- NodeService와 같은 값: 남은 HP가 이 이하면 부서진다
local STREAK_GAP_SECONDS = 3 -- 연속 채광 판정(W3-15): 세션이 끝난 뒤 이 시간 안에 새 세션이 시작되면 같은 연속으로 본다
local MAX_FORCE_HITS = 50 -- QA forceHit 한 번의 상한

local S = nil -- 서비스 레지스트리
local players = setmetatable({}, { __mode = "k" }) -- [player] = P
local damageModifiers = {} -- { { name, fn } } 등록 순서
local dropModifiers = {}
local heartbeat = nil

-- 이 서비스가 끝낼 수 있는 사유: MineState의 Idle 사유 + 클라이언트에 보내지 않는 둘
local VALID_REASONS = { Released = true, Leaving = true }
for key in pairs(Reason) do
	VALID_REASONS[key] = true
end

-- 신호 ------------------------------------------------------------------------------------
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

local onOreGained, fireOreGained = newSignal()
MiningService.onOreGained = onOreGained -- (player, oreId, count, node). 파괴 블록이 끝난 뒤에 발화한다

-- 이음매와 의존 ------------------------------------------------------------------------------
local function deps()
	return MiningService._deps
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
MiningService._resolveStudio = resolveStudio

local function isStudio()
	return resolveStudio(RunService:IsStudio(), deps())
end

local function playTables()
	return dep("tables", function()
		return require(script.Parent.Parent.Tables.Play)
	end)
end

local function securityConfig()
	return dep("securityConfig", function()
		return require(script.Parent.Parent.Security.SecurityConfig)
	end)
end

local function remotes()
	return dep("remotes", function()
		return require(script.Parent.Parent.Net.Remotes)
	end)
end

local function movementGuard()
	return dep("movementGuard", function()
		return require(script.Parent.Parent.Security.MovementGuard)
	end)
end

local function enforcement()
	return dep("enforcement", function()
		return require(script.Parent.Parent.Security.Enforcement)
	end)
end

local function sessionMetrics()
	return dep("sessionMetrics", function()
		return require(Core.SessionMetrics)
	end)
end

local function testLog()
	return dep("testLog", function()
		return require(Core.TestLog)
	end)
end

local function svc(name)
	return S and S[name]
end

local function isFinite(x)
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

local function studioGate(studio)
	return studio == true
end
MiningService._studioGate = studioGate

local function getParts(player)
	local d = deps()
	if d and d.getParts then
		return d.getParts(player)
	end
	local ps = svc("PlayerService")
	if ps and type(ps.getParts) == "function" then
		return ps.getParts(player)
	end
	return nil
end

local function getData(player)
	local ds = svc("DataService")
	if ds == nil or type(ds.getData) ~= "function" then
		return nil
	end
	local ok, data = pcall(ds.getData, player)
	if ok and type(data) == "table" then
		return data
	end
	return nil
end

local function playerOf(uid)
	if not isFinite(uid) then
		return nil
	end
	local d = deps()
	if d and d.isPresent and not d.isPresent(uid) then
		return nil
	end
	if d and d.playerByUserId then
		return d.playerByUserId(uid)
	end
	return Players:GetPlayerByUserId(uid)
end

-- 지금 서버에 있고 프로필이 활성인 사람인가(수령자 후보)
local function isCandidate(uid)
	local p = playerOf(uid)
	return p ~= nil and getData(p) ~= nil
end

-- 서버가 정한 이름만 쓰는 기록·신호 도우미(오류는 삼키고 판정에 영향을 주지 않는다) --------------------

local function signal(player, name, detail)
	pcall(function()
		enforcement().signal(player, name, detail)
	end)
end

local function countStop(player, reason)
	pcall(function()
		testLog().count(player, "stop_" .. reason, 1)
	end)
end

local function sendState(player, state, nodeId, reason)
	pcall(function()
		remotes().fire(player, Names.Remote.MineState, state, nodeId, reason)
	end)
end

-- 가방·도구 ------------------------------------------------------------------------------------

local function bagCall(name, ...)
	local bag = svc("BagService")
	local fn = bag and bag[name]
	if type(fn) ~= "function" then
		return nil
	end
	local ok, result = pcall(fn, ...)
	if ok then
		return result
	end
	return nil
end

local function bagCanFit(player, kg)
	return bagCall("canFit", player, kg) == true
end

local function bagIsFull(player)
	return bagCall("isFull", player) == true
end

local function bagAdd(player, oreId, count)
	return bagCall("addOre", player, oreId, count) == true
end

local function pickaxeEquipped(player)
	local tool = svc("ToolService")
	if tool == nil or type(tool.isPickaxeEquipped) ~= "function" then
		return false
	end
	local ok, result = pcall(tool.isPickaxeEquipped, player)
	return ok and result == true
end

-- 곡괭이 단계(프로필 Gear.PickaxeTier). 범위를 벗어나면 1단계로 본다.
local function pickaxeTierOf(data)
	local tier = data and data.Gear and data.Gear.PickaxeTier
	if not isFinite(tier) or tier < 1 or tier % 1 ~= 0 then
		return 1
	end
	return math.min(tier, #Config.Pickaxes)
end

local function swingIntervalOf(data)
	return Config.Pickaxes[pickaxeTierOf(data)].swingInterval
end

-- 순수 함수 ------------------------------------------------------------------------------------

-- 타격 뒤 다음 시각: max(nextHitAt + 간격, now - 간격 x (maxCatchup - 1)). 밀린 타격은 최대 maxCatchup - 1번까지만 따라잡는다.
local function nextAfterHit(nextHitAt, now, interval, maxCatchup)
	return math.max(nextHitAt + interval, now - interval * (maxCatchup - 1))
end
MiningService._nextAfterHit = nextAfterHit

-- 시작 때: 앞당기지 못한다. nextHitAt이 없으면(접속 초기화 전) now + firstSwingDelay.
local function nextAtStart(nextHitAt, now, firstSwingDelay)
	if nextHitAt == nil then
		return now + firstSwingDelay
	end
	return math.max(nextHitAt, now + firstSwingDelay)
end
MiningService._nextAtStart = nextAtStart

-- 이 타격으로 노드가 부서지는가(NodeService.damageNode와 같은 식)
local function willBreak(hp, damage)
	return hp - damage <= BREAK_EPS
end
MiningService._willBreak = willBreak

-- 보상 수령자(uid). contribs = 이 타격까지 합친 기여표(uid -> 피해), isCand(uid) = 지금 서버에 있고 프로필이 활성인가.
--   LastHit: 막타 친 사람. MostDamage: 후보 가운데 최대 기여자(동률은 막타 친 사람, 막타가 그 동률에 없으면 uid가 작은 쪽).
--   후보가 없으면 막타 친 사람(그 사람도 후보가 아니면 nil = 지급 없음). 가짜 기여자(자리에 없는 id)는 후보가 아니다.
local function pickRecipientUid(mode, contribs, hitterUid, isCand)
	if mode == "MostDamage" then
		local best = -1
		for uid, value in pairs(contribs) do
			if isCand(uid) and value > best then
				best = value
			end
		end
		if best >= 0 then
			if isCand(hitterUid) and (contribs[hitterUid] or 0) >= best - 1e-9 then
				return hitterUid
			end
			local pick = nil
			for uid, value in pairs(contribs) do
				if isCand(uid) and value >= best - 1e-9 and (pick == nil or uid < pick) then
					pick = uid
				end
			end
			return pick
		end
	end
	if isCand(hitterUid) then
		return hitterUid
	end
	return nil
end
MiningService._pickRecipientUid = pickRecipientUid

-- 데미지 ----------------------------------------------------------------------------------------

-- 1회 데미지 = Config.Formulas.swingDamage(곡괭이 단계, 근력 Lv) 뒤에 수정자 훅. 값이 유한하지 않거나 0 이하면 0(치지 않는다).
function MiningService.computeDamage(player)
	local stats = svc("StatsService")
	if stats == nil or type(stats.getStrLevel) ~= "function" then
		return 0
	end
	local ok, str = pcall(stats.getStrLevel, player)
	if not ok or not isFinite(str) then
		return 0
	end
	-- 근력 배율 점검: StatsService가 배율을 내면 유한하고 1 이상이어야 한다(아니면 치지 않는다, 계약 2.4)
	if type(stats.getDamageMultiplier) == "function" then
		local okM, mult = pcall(stats.getDamageMultiplier, player)
		if not okM or not isFinite(mult) or mult < 1 then
			return 0
		end
	end
	local damage = Config.Formulas.swingDamage(pickaxeTierOf(getData(player)), str)
	for _, entry in ipairs(damageModifiers) do
		local okF, out = pcall(entry.fn, player, damage)
		if okF and isFinite(out) and out >= 0 then
			damage = out
		end
	end
	if not isFinite(damage) or damage <= 0 then
		return 0
	end
	return damage
end

local function registerModifier(list, name, fn)
	assert(type(name) == "string" and name ~= "", "MiningService: 수정자 이름이 문자열이 아니다")
	assert(type(fn) == "function", "MiningService: 수정자가 함수가 아니다")
	for _, entry in ipairs(list) do
		if entry.name == name then
			entry.fn = fn
			return
		end
	end
	list[#list + 1] = { name = name, fn = fn }
end

-- fn(player, damage) -> damage
function MiningService.registerDamageModifier(name, fn)
	registerModifier(damageModifiers, name, fn)
end

-- fn(player, count, node) -> count
function MiningService.registerDropModifier(name, fn)
	registerModifier(dropModifiers, name, fn)
end

-- 한 번 파괴할 때 받는 광석 개수(1주 차 수정자 0개라 늘 1)
local function dropCount(player, node)
	local count = 1
	for _, entry in ipairs(dropModifiers) do
		local ok, out = pcall(entry.fn, player, count, node)
		if ok and isFinite(out) and out >= 0 and out % 1 == 0 then
			count = out
		end
	end
	return count
end

-- 세션 ------------------------------------------------------------------------------------------

local function newPlayerState(player, now)
	local joinHitDelay = playTables().Mining.joinHitDelay
	return {
		player = player,
		uid = player.UserId,
		nextHitAt = now + joinHitDelay,
		session = nil, -- { nodeId, startedAt, lastSignalAt, lastHitAt }
		hitsTotal = 0,
		joinedAt = now,
		spawnedAt = nil,
		firstSwingDone = false,
		streakStart = nil,
		streakEndAt = nil,
		waitFrom = nil,
		lastOneHit = nil,
		left = false,
		diedConn = nil,
	}
end

local function sendIdle(P, reason)
	sendState(P.player, "Idle", 0, reason)
	countStop(P.player, reason)
end

-- 세션을 끝낸다. Released·Leaving은 클라이언트에 보내지 않는다. 연속 채광 최장은 어느 길로 끝나든 여기서 낸다(release 전).
local function endSession(P, reason, now)
	local s = P.session
	if s == nil then
		return false
	end
	P.session = nil
	P.streakEndAt = now
	local secs = now - (P.streakStart or s.startedAt)
	if secs > 0 then
		pcall(function()
			sessionMetrics().max(P.player, "mineStreakMax", secs)
		end)
	end
	if reason ~= "Released" and reason ~= "Leaving" then
		sendIdle(P, reason)
	end
	return true
end

-- MineStart 거절: 신호(있으면)를 내고, 세션이 있으면 끝내며 Idle을 한 번 보낸다(클라이언트가 Pending에 멈추지 않게).
local function reject(P, reason, now, signalName, detail)
	if signalName ~= nil then
		signal(P.player, signalName, detail)
	end
	if P.session ~= nil then
		endSession(P, reason, now)
	else
		sendIdle(P, reason)
	end
	return false, reason
end

local function validNodeId(x)
	return isFinite(x) and x >= 1 and x <= 2147483647 and x % 1 == 0
end

-- 채광 시작·킵얼라이브. 돌려주는 값: true 또는 (false, 사유). 프로필 쓰기 없음, 양보 없음.
function MiningService.startMining(player, nodeId)
	local P = players[player]
	if P == nil or P.left or not validNodeId(nodeId) then
		return false, "NotReady"
	end
	local now = clockNow()
	local nodeSvc = svc("NodeService")
	local zoneSvc = svc("ZoneService")
	if nodeSvc == nil or zoneSvc == nil then
		return reject(P, Reason.Error, now)
	end
	-- ① 생존·HRP
	local parts = getParts(player)
	if parts == nil or parts.root == nil then
		return reject(P, Reason.Dead, now)
	end
	-- ② 서버의 정수 키 표에서 노드 조회(Workspace.Nodes를 이름으로 찾지 않는다)
	local node = nodeSvc.getNode(nodeId)
	if node == nil then
		return reject(P, Reason.NodeGone, now, "MINE_NONODE", "missing")
	end
	-- ③ 노드 생존, 존 해금(프로필 Zones.MaxUnlocked)
	if not node.alive then
		-- 방금 죽은 노드(지연 경합, W4-62): NodeGone 으로 거절만 하고 신호·점수는 올리지 않는다. 누가 깼는지는 보지 않는다.
		-- 죽은 시각을 모르거나, 시계가 거꾸로이거나, 유예가 지났거나, 유예 키가 없거나 0 이하이면 전처럼 신호를 올린다.
		local grace = securityConfig().Mining.DEAD_NODE_GRACE
		local since = if isFinite(node.deadAt) then now - node.deadAt else nil
		if isFinite(grace) and grace > 0 and since ~= nil and since >= 0 and since <= grace then
			return reject(P, Reason.NodeGone, now)
		end
		return reject(P, Reason.NodeGone, now, "MINE_NONODE", "dead")
	end
	if not zoneSvc.isUnlocked(player, node.zone) then
		return reject(P, Reason.Error, now, "MINE_NONODE", "locked")
	end
	-- ④ 지금 닿을 수 있는 위치인가(MOVE_REACH는 verifyNow가 낸다)
	if not movementGuard().verifyNow(player, false) then
		return reject(P, Reason.OutOfRange, now)
	end
	-- ⑤ 곡괭이 장착(읽기 전용. 다시 쥐여 주지 않는다)
	if not pickaxeEquipped(player) then
		return reject(P, Reason.NotEquipped, now)
	end
	-- ⑥ HRP와 노드 경계 상자 사이 거리
	local range = Config.Mining.rangeStuds + securityConfig().Mining.RANGE_SLACK
	if not (nodeSvc.distanceTo(node, parts.root.Position) <= range) then
		return reject(P, Reason.OutOfRange, now, "MINE_FAR", "range")
	end
	-- ⑦ 수락
	local s = P.session
	if s ~= nil and s.nodeId == nodeId then
		s.lastSignalAt = now -- 같은 노드: 킵얼라이브(멱등). 위상도 상태 알림도 건드리지 않는다
		return true
	end
	if P.waitFrom ~= nil then
		pcall(nodeSvc.noteNodeWait, P.uid, now - P.waitFrom) -- 입구 노드 대기: 깨진 뒤 다음 시작 수락까지
		P.waitFrom = nil
	end
	if s == nil then
		if P.streakEndAt ~= nil and P.streakStart ~= nil and now - P.streakEndAt <= STREAK_GAP_SECONDS then
			-- 같은 연속(노드가 깨질 때마다 세션이 끊기므로 짧은 틈은 잇는다)
		else
			P.streakStart = now
		end
	end
	P.session = { nodeId = nodeId, startedAt = now, lastSignalAt = now, lastHitAt = nil }
	P.nextHitAt = nextAtStart(P.nextHitAt, now, playTables().Mining.firstSwingDelay)
	sendState(player, "Mining", nodeId, "")
	return true
end

-- 채광 중지. 세션이 없거나 프로필이 nil이어도 오류 없이 양보 없이 끝난다(종료 경로가 부른다).
function MiningService.stopMining(player, reason)
	local P = players[player]
	if P == nil or P.session == nil then
		return
	end
	if not VALID_REASONS[reason] then
		reason = Reason.Error
	end
	pcall(endSession, P, reason, clockNow())
end

function MiningService.getSession(player)
	local P = players[player]
	local s = P and P.session
	if s == nil then
		return nil
	end
	return { nodeId = s.nodeId, startedAt = s.startedAt, nextHitAt = P.nextHitAt, lastHitAt = s.lastHitAt }
end

-- 통계 쓰기 도우미 ---------------------------------------------------------------------------------

local function bump(tbl, key, n)
	if type(tbl) ~= "table" then
		return
	end
	local old = tbl[key]
	tbl[key] = (if isFinite(old) then old else 0) + n
end

local function bumpOre(stats, oreId, n)
	if type(stats) ~= "table" then
		return
	end
	local counts = stats.OreCounts
	if type(counts) ~= "table" then
		counts = {}
		stats.OreCounts = counts
	end
	bump(counts, oreId, n)
end

local function publishOneHit(player, stats)
	local P = players[player]
	if P == nil then
		return
	end
	local n = stats and stats.OneHits
	if not isFinite(n) then
		n = 0
	end
	if P.lastOneHit ~= n then
		P.lastOneHit = n
		player:SetAttribute(Attr.OneHitCount, n)
	end
end

-- 파괴·보상 한 블록 -------------------------------------------------------------------------------

-- 한 번의 타격을 실제로 적용한다(타격 루프와 QA forceHit이 같은 함수를 쓴다).
--   hitter = { userId, player? }(player가 nil이면 자리에 없는 가짜 기여자), node = NodeRecord, damage = 유한한 양수.
-- 돌려주는 값: { ok, cancelled?, reason?, applied, hpBefore, hpAfter, broke, oneShot, recipientUid, paid, count }
local function performHit(hitter, node, damage, now)
	local result = { ok = false }
	local nodeSvc = svc("NodeService")
	if nodeSvc == nil or node == nil or not node.alive then
		result.reason = Reason.NodeGone
		return result
	end
	if not isFinite(damage) or damage <= 0 or not isFinite(hitter.userId) then
		result.reason = Reason.Error
		return result
	end
	local hitterPlayer = hitter.player
	local hitterData = if hitterPlayer ~= nil then getData(hitterPlayer) else nil
	local breaks = willBreak(node.hp, damage)
	local recipient, recipientData, recipientUid, count = nil, nil, nil, 0
	if breaks then
		local contribs = table.clone(node.contributions)
		contribs[hitter.userId] = (contribs[hitter.userId] or 0) + node.hp -- 파괴라서 막타가 남은 HP를 모두 채운다
		recipientUid = pickRecipientUid(playTables().Mining.rewardMode, contribs, hitter.userId, isCandidate)
		recipient = if recipientUid ~= nil then playerOf(recipientUid) else nil
		recipientData = if recipient ~= nil then getData(recipient) else nil
		count = dropCount(recipient or hitterPlayer, node)
	end
	local paid, cancelled, outcome = false, false, nil

	-- ===== TX BEGIN (yield 금지) =====
	if breaks and recipient ~= nil and count > 0 then
		paid = bagAdd(recipient, node.oreId, count)
		if not paid and recipient ~= hitterPlayer and hitterPlayer ~= nil then
			recipient, recipientData, recipientUid = hitterPlayer, hitterData, hitter.userId -- 수령자 가방이 가득이면 막타 친 사람에게
			paid = bagAdd(recipient, node.oreId, count)
		end
		if not paid then
			cancelled = true -- 아무것도 바꾸지 않고 타격 전체를 취소한다
		end
	end
	if not cancelled then
		outcome = nodeSvc.damageNode(node.id, damage, { userId = hitter.userId })
		if outcome ~= nil then
			if hitterData ~= nil then
				bump(hitterData.Stats, "Swings", 1)
			end
			if outcome.broke and paid and recipientData ~= nil then
				local stats = recipientData.Stats
				bump(stats, "TotalOres", count)
				bumpOre(stats, node.oreId, count)
				bump(stats, "NodesBroken", 1)
				if outcome.oneShot then
					bump(stats, "OneHits", 1)
				end
				pcall(function()
					sessionMetrics().add(recipient, "nodesBroken", 1)
				end)
			end
		end
	end
	-- ===== TX END =====

	if cancelled then
		result.cancelled = true
		result.reason = if hitterPlayer ~= nil and bagIsFull(hitterPlayer) then Reason.BagFull else Reason.TooHeavy
		return result
	end
	if outcome == nil then
		if paid then
			logger:error("node vanished after payout", { ore = node.oreId })
		end
		result.reason = Reason.NodeGone
		return result
	end

	result.ok = true
	result.applied, result.hpBefore, result.hpAfter = outcome.applied, outcome.hpBefore, outcome.hpAfter
	result.broke, result.oneShot = outcome.broke, outcome.oneShot
	result.recipientUid, result.paid, result.count = recipientUid, paid, count

	-- 블록 밖: 알림·속성·신호. 하나가 실패해도 나머지는 간다.
	local position = node.cframe.Position
	local radius = Config.Play.Mining.hitBroadcastRadius
	pcall(function()
		remotes().fireNear(position, radius, Names.Remote.MineHit, node.id, outcome.applied, outcome.hpAfter, hitter.userId)
	end)
	if outcome.broke then
		pcall(function()
			remotes().fireNear(
				position,
				radius,
				Names.Remote.NodeBroken,
				node.id,
				node.oreId,
				node.grade,
				outcome.oneShot,
				hitter.userId,
				position
			)
		end)
		for _, P2 in pairs(players) do
			local s2 = P2.session
			if s2 ~= nil and s2.nodeId == node.id then
				endSession(P2, Reason.NodeBroken, now)
				if node.band == "Entrance" and not bagIsFull(P2.player) then
					P2.waitFrom = now -- 입구 노드 대기 시작(가방이 가득이 아닐 때만)
				end
			end
		end
	end
	if paid and recipient ~= nil then
		pcall(function()
			remotes().fire(
				recipient,
				Names.Remote.OreGained,
				node.oreId,
				count,
				bagCall("getKg", recipient) or 0,
				bagCall("getCapacityKg", recipient) or 0
			)
		end)
		if outcome.broke and outcome.oneShot then
			pcall(publishOneHit, recipient, recipientData and recipientData.Stats)
		end
		fireOreGained(recipient, node.oreId, count, node)
		local tutorial = svc("TutorialService")
		if tutorial and type(tutorial.notify) == "function" then
			pcall(tutorial.notify, recipient, "mine")
		end
	end
	return result
end

-- 타격 루프 -------------------------------------------------------------------------------------------

-- 플레이어 한 명의 한 틱. 세션이 없으면 아무것도 하지 않는다. 오류는 부른 쪽이 pcall로 받는다.
local function stepPlayer(P, now)
	local s = P.session
	if s == nil then
		return
	end
	local player = P.player
	local mining = playTables().Mining
	local due = P.nextHitAt
	if due == nil then
		-- 접속 초기화 전: 치지 않는다. 킵얼라이브만 본다
		if now - s.lastSignalAt > mining.keepaliveTimeout then
			endSession(P, Reason.Timeout, now)
		end
		return
	end
	if now < due then
		return
	end
	-- 매 타격 재검사(조건 T12-4): 신호 없이 끝낸다
	local parts = getParts(player)
	if parts == nil or parts.root == nil then
		endSession(P, Reason.Dead, now)
		return
	end
	local data = getData(player)
	if data == nil then
		endSession(P, Reason.Error, now)
		return
	end
	if now - s.lastSignalAt > mining.keepaliveTimeout then
		endSession(P, Reason.Timeout, now)
		return
	end
	local nodeSvc = svc("NodeService")
	local node = nodeSvc and nodeSvc.getNode(s.nodeId)
	if node == nil or not node.alive then
		endSession(P, Reason.NodeGone, now)
		return
	end
	local range = Config.Mining.rangeStuds + securityConfig().Mining.RANGE_SLACK
	if not (nodeSvc.distanceTo(node, parts.root.Position) <= range) then
		endSession(P, Reason.OutOfRange, now)
		return
	end
	if not movementGuard().verifyNow(player, true) then
		endSession(P, Reason.OutOfRange, now)
		return
	end
	if not pickaxeEquipped(player) then
		endSession(P, Reason.NotEquipped, now)
		return
	end
	local interval = swingIntervalOf(data)
	local damage = MiningService.computeDamage(player)
	if damage <= 0 then
		P.nextHitAt = nextAfterHit(due, now, interval, mining.maxCatchup) -- 데미지가 유효하지 않으면 치지 않고 다음 간격을 기다린다
		return
	end
	if not bagCanFit(player, node.weight) then
		endSession(P, if bagIsFull(player) then Reason.BagFull else Reason.TooHeavy, now)
		return
	end
	local hit = performHit({ userId = P.uid, player = player }, node, damage, now)
	if hit.cancelled then
		endSession(P, hit.reason, now)
		return
	end
	if not hit.ok then
		endSession(P, hit.reason or Reason.Error, now)
		return
	end
	P.hitsTotal += 1
	P.nextHitAt = nextAfterHit(due, now, interval, mining.maxCatchup)
	local s2 = P.session
	if s2 ~= nil then
		s2.lastHitAt = now
	end
	if not P.firstSwingDone then
		P.firstSwingDone = true
		local from = P.spawnedAt or P.joinedAt
		pcall(function()
			testLog().event(player, "firstSwing", { secs = now - from })
		end)
	end
end
MiningService._step = stepPlayer

local function tickAll(now)
	for player, P in pairs(players) do
		if P.session ~= nil then
			local ok, err = pcall(stepPlayer, P, now)
			if not ok then
				logger:error("mining step failed", { uid = P.uid, err = string.sub(tostring(err), 1, 160) })
				signal(player, "GUARD_ERROR", "mining")
				pcall(endSession, P, Reason.Error, now)
			end
		end
	end
end
MiningService._tick = tickAll
MiningService._state = function(player)
	return players[player]
end

-- QA 전용(Studio에서만 동작한다. 첫 줄에서 문을 본다) ----------------------------------------------------

-- 실제 타격과 같은 파괴·보상 함수로 노드를 times번 친다. userId가 없으면 대상 플레이어, 자리에 없는 id(-100 이하)면 가짜 기여자.
-- 데미지는 대상 플레이어의 computeDamage다. 노드가 부서지거나 취소되면 멈춘다.
function MiningService.qaForceHit(player, nodeId, times, userId)
	if not studioGate(isStudio()) then
		return nil
	end
	-- 가짜 기여자 id는 -100 이하의 정수만 받는다(계획 4.9, 조건 T12-12). QA 명령(Mining.forceHit)이 먼저 BadArgs로 거르고, 여기는 그 밖에서 불렸을 때의 방어다.
	if userId ~= nil and not (isFinite(userId) and userId <= -100 and userId % 1 == 0) then
		return nil
	end
	local nodeSvc = svc("NodeService")
	local summary = { hits = 0, broke = false, oneShot = false, paid = false, count = 0 }
	if nodeSvc == nil or type(nodeId) ~= "number" then
		summary.stopped = "NodeGone"
		return summary
	end
	times = if isFinite(times) then math.clamp(math.floor(times), 1, MAX_FORCE_HITS) else 1
	local hitterUid = if isFinite(userId) then userId else player.UserId
	local hitter = { userId = hitterUid, player = playerOf(hitterUid) }
	for _ = 1, times do
		local node = nodeSvc.getNode(nodeId)
		if node == nil or not node.alive then
			summary.stopped = "NodeGone"
			break
		end
		local damage = MiningService.computeDamage(player)
		if damage <= 0 then
			summary.stopped = "NoDamage"
			break
		end
		local r = performHit(hitter, node, damage, clockNow())
		if r.cancelled then
			summary.stopped = r.reason
			break
		end
		if not r.ok then
			summary.stopped = r.reason
			break
		end
		summary.hits += 1
		summary.hpAfter = r.hpAfter
		if r.broke then
			summary.broke, summary.oneShot, summary.paid, summary.count = true, r.oneShot, r.paid, r.count
			summary.recipientUid = r.recipientUid
			break
		end
	end
	return summary
end

-- QA state의 mining·cfg 조각(값은 속성이 아니라 서버 표에서 읽는다)
function MiningService.qaState(player)
	if not studioGate(isStudio()) then
		return nil
	end
	local P = players[player]
	local now = clockNow()
	local mining = {
		active = P ~= nil and P.session ~= nil,
		nodeId = if P ~= nil and P.session ~= nil then P.session.nodeId else 0,
		nextHitIn = if P ~= nil and P.nextHitAt ~= nil then P.nextHitAt - now else -1,
		hitsTotal = if P ~= nil then P.hitsTotal else 0,
	}
	local cfg = {
		swing = swingIntervalOf(getData(player)),
		damage = MiningService.computeDamage(player),
		mineRange = Config.Mining.rangeStuds + securityConfig().Mining.RANGE_SLACK,
	}
	return { mining = mining, cfg = cfg }
end

-- 서비스 틀 ------------------------------------------------------------------------------------------

function MiningService.Init(registry)
	S = registry
end

function MiningService.Start()
	-- 루프에 꼭 필요한 서비스가 없으면 알린다(BootCheck Services 행에 드러난다). TutorialService.notify는 없어도 된다.
	for _, name in ipairs({ "DataService", "PlayerService", "NodeService", "ZoneService", "BagService", "StatsService", "ToolService" }) do
		if S == nil or S[name] == nil then
			error("MiningService: 필요한 서비스가 없다 " .. name)
		end
	end
	local net = remotes()
	net.on(Names.Remote.MineStart, function(player, nodeId)
		MiningService.startMining(player, nodeId)
	end)
	net.on(Names.Remote.MineStop, function(player)
		MiningService.stopMining(player, "Released")
	end)
	heartbeat = RunService.Heartbeat:Connect(function()
		tickAll(clockNow())
	end)
end

function MiningService.OnPlayerReady(player, data)
	local P = newPlayerState(player, clockNow())
	players[player] = P
	publishOneHit(player, data and data.Stats) -- 첫 값은 DataLoaded가 true가 되기 전에 낸다
end

function MiningService.OnCharacterReady(player, character, humanoid)
	local P = players[player]
	if P == nil then
		return
	end
	if P.spawnedAt == nil then
		P.spawnedAt = clockNow()
	end
	if P.diedConn ~= nil then
		P.diedConn:Disconnect()
	end
	P.diedConn = humanoid.Died:Connect(function()
		MiningService.stopMining(player, "Dead")
	end)
end

function MiningService.OnCharacterRemoving(player, character)
	local P = players[player]
	if P == nil then
		return
	end
	if P.diedConn ~= nil then
		P.diedConn:Disconnect()
		P.diedConn = nil
	end
	P.waitFrom = nil
	MiningService.stopMining(player, "Dead")
end

-- 퇴장: 프로필 해제(release) 전에 세션을 끝내 연속 채광 최장 초를 낸다. 통계는 NodeService가 uid 표로 계속 갖는다.
function MiningService.OnPlayerLeaving(player)
	local P = players[player]
	if P == nil then
		return
	end
	P.left = true
	MiningService.stopMining(player, "Leaving")
	if P.diedConn ~= nil then
		P.diedConn:Disconnect()
		P.diedConn = nil
	end
	players[player] = nil
end

function MiningService.OnShutdown()
	if heartbeat ~= nil then
		heartbeat:Disconnect()
		heartbeat = nil
	end
end

return MiningService
