--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.MiningController  [T15]
-- 채굴 상태기계와 서버 호출(계획 4.4, UI 스펙 5.3.3, 결정 W3 T15 (가)1~5·9). 서버로 보내는 것은 MineStart(nodeId)와 MineStop() 둘뿐이다(조건 T15-1).
--   state(): 'Idle' | 'HoldNoTarget' | 'Pending' | 'Mining'      stateChanged: Signal(state)      currentNode(): number?
--   Idle          누르지 않음(또는 사망·곡괭이 없음·가방 가득·모달·로딩 같은 이유로 보낼 수 없음)
--   HoldNoTarget  누르는 중인데 후보 노드가 없음 → MineStart 를 보내지 않는다(nil 금지, 스트리밍으로 사라진 노드 ID 금지)
--   Pending       대상이 정해졌다(MineStart 를 보냈거나 보낼 간격을 기다리는 중). 서버 MineState 응답 전
--   Mining        서버가 MineState('Mining', 그 노드)로 확인했다
-- 전송 규칙(조건 T15-1·2): 최신 의도 하나만 보낸다(전송 큐 없음). 같은 노드의 재전송은 keepaliveInterval(2초) 간격, 다른 노드로 바꾸는 전송은
--   retargetDelay(0.2초) 이상 간격이다. minResend(0.15초)는 어떤 두 MineStart 사이에도 지킬 하한일 뿐이고 지속 전송에 쓰지 않는다.
--   정직한 최대 전송률은 5(재조준) + 0.5(킵얼라이브) = 5.5/초이고 서버 버킷(burst 20, 초당 6)에 드롭 0 이다. MineStop 은 인자 없이,
--   서버 세션이 있다고 볼 때(보낸 MineStart 가 있고 Idle 을 못 받았을 때)만 한 번 보낸다.
-- MineState 사유: BagFull 이면 가방 속성이 풀릴 때까지(최소 1초) 보내지 않는다. TooHeavy 이면 그 노드를 가방 속성이 바뀔 때까지 후보에서 뺀다.
--   NodeBroken·NodeGone 이면 홀드를 유지한 채 바로 다시 조준한다(0.2초 간격 규칙 안에서). OutOfRange 이면 그 노드를 1.5초 뺀다.
--   그 밖의 사유(NotEquipped·Dead·Timeout·Error·Shutdown)는 세션이 끝난 것으로 보고 1초 동안 보내지 않는다(같은 거절을 되풀이하지 않는다).
--   늦게 온 옛 세션의 Idle 이 새 노드에 보낸 MineStart 의 기록을 지웠어도, 그 뒤에 온 Mining(새 노드)은 내 마지막 요청의 확인으로 받는다(VT15-8).
-- 스윙 박자(VT15-1): 서버는 노드가 바뀌어도 타격 박자를 유지한다(시작 때 nextHitAt = max(nextHitAt, 시작 + 0.15)). 그래서 스윙은 서버 격자와 같은 박자로 이어 간다.
--   · 새로 시작하는 첫 스윙은 max(지금, 마지막 스윙 격자 시각 + 스윙 간격)이다(놓았다 바로 다시 눌러도 박자가 앞당겨지지 않는다). 오래 쉬었으면 바로(F2: 누르는 순간 퉁).
--   · 노드가 깨져 다음 노드로 넘어갈 때는 반복을 끊지 않는다. MineState Idle 을 처리하는 동안은 상태기계를 한 번만 돌려 HoldNoTarget 을 거치지 않는다.
--   · 타격 순간(MiningFeedback.impactDelay) 전에 멈추면 그 스윙은 서버가 치지 않았으므로 박자에서 뺀다.
--   · 서버가 거절한 직후의 조용한 시간(보낼 세션이 없다)에는 스윙하지 않는다(machine.canSwing).
-- 대상이 있는 동안만 자기 HRP 의 방향을 대상 쪽으로 돌린다(조건 T15-4): 위치는 그대로, yaw 만 초당 faceTurnDegPerSec(720°) 이하.
--   Humanoid.AutoRotate 를 끄고 모든 끝 경로(멈춤·사망·모달·장비 해제·캐릭터 교체·오류)에서 pcall 로 되돌린다. 히트스톱은 MiningFeedback 에 있고 캐릭터 물리를 멈추지 않는다.
--   카메라 고정 이동(시프트 락·1인칭, MouseBehavior = LockCenter)에서는 엔진의 카메라 기준 회전이 AutoRotate = true 에 기대므로 AutoRotate 를 쥐지 않고 돌리지도 않는다(VT15-9).
-- 서버 상태(Hp·BagFull 등)는 읽기만 한다. 시험용 이음매(Edit 자체 점검만 쓴다):
--   MiningController._deps = { names, config, net, player, now, mouseBehavior },
--   _newMachine, _newSwinger, _newShell, _sendVia, stepYaw, wrapAngle, _machine(), _shell(), _facing

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Core = script.Parent.Parent.Core
local MiningInput = require(script.Parent.MiningInput)
local TargetSelector = require(script.Parent.TargetSelector)
local MiningFeedback = require(script.Parent.MiningFeedback)
local NodeUi = require(script.Parent.NodeUi)

local MiningController = {}
MiningController.Name = "MiningController"
MiningController.Order = 34
MiningController._deps = nil

-- Config 에 없는 값은 지역 상수로 둔다(결정 W3 2.1의 9).
local QUIET_AFTER_IDLE = 1 -- 되풀이해 거절당하지 않게 보내지 않는 시간(초)
local BAG_FULL_LATCH = 1 -- 서버가 BagFull 로 끝냈을 때 속성이 늦어도 보내지 않는 시간(초)
local OUT_OF_RANGE_SKIP = 1.5 -- OutOfRange 로 끝난 노드를 후보에서 빼는 시간(초)
local NODE_GONE_SKIP = 1 -- NodeGone 으로 끝난 노드를 후보에서 빼는 시간(초)
local FALLBACK_SWING = 0.5 -- Config.Pickaxes 를 못 읽을 때만(낡은 곡괭이 값)
local FALLBACK_IMPACT = 0.15 -- MiningFeedback.impactDelay 를 못 읽을 때만
local MAX_FACE_DT = 0.1 -- 한 프레임에 돌릴 수 있는 시간 상한(프레임이 크게 밀린 뒤 한 번에 돌지 않게)
local FACE_MIN_DISTANCE = 0.3 -- 수평 거리가 이보다 가까우면 방향을 바꾸지 않는다
local TWO_PI = math.pi * 2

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

local stateSignal, fireState = newSignal()
MiningController.stateChanged = stateSignal

local function dep(key, loader)
	local d = MiningController._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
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

local function net()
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
	local d = MiningController._deps
	if d ~= nil and d.now ~= nil then
		return d.now()
	end
	return os.clock()
end

local function isPositiveInteger(v)
	return type(v) == "number" and v == v and v >= 1 and v % 1 == 0 and v < math.huge
end

-- ── 서버로 보내기(NetClient 한 곳으로만) ─────────────────────────────────────────────────────

-- kind = 'start' | 'stop'. MineStart 는 1 이상의 정수 nodeId 한 개, MineStop 은 인자 없이. 테스트도 이 함수로 보낸다.
function MiningController._sendVia(netClient, Names, kind, nodeId)
	if kind == "start" then
		if not isPositiveInteger(nodeId) then
			return false
		end
		netClient.fire(Names.Remote.MineStart, nodeId)
		return true
	elseif kind == "stop" then
		netClient.fire(Names.Remote.MineStop)
		return true
	end
	return false
end

-- ── 상태기계(순수에 가깝다: 시계·전송·노드 확인을 주입받는다) ───────────────────────────────────

-- opts = { cfg = { keepalive, minResend, retarget, quiet, bagLatch }, now(), send(kind, nodeId?), isLive(nodeId), onState(new, old)? }
-- 입력은 필드를 바꾼 뒤 update() 를 부른다: held, alive, equipped, bagFull, target. update() 는 다음에 깨울 시각(없으면 nil)을 돌려준다.
function MiningController._newMachine(opts)
	local cfg = opts.cfg
	local nowFn = opts.now
	local sendFn = opts.send
	local isLive = opts.isLive
	local onState = opts.onState
	local m = {
		held = false,
		alive = true,
		equipped = true,
		bagFull = false,
		target = nil, -- TargetSelector 가 고른 노드
		want = nil, -- 지금 보낼 수 있는(살아 있는) 대상
		sentNode = nil, -- 서버에 세션이 있다고 보는 노드(보낸 MineStart 기준)
		confirmedNode = nil, -- MineState Mining 으로 확인된 노드
		lastStartAt = -math.huge,
		lastStartNode = nil,
		quietUntil = 0,
		bagLatchUntil = 0,
		noTargetSince = nil,
		state = "Idle",
		starts = 0,
		stops = 0,
	}

	local function setState(new)
		if m.state ~= new then
			local old = m.state
			m.state = new
			if onState ~= nil then
				onState(new, old)
			end
		end
	end

	local function start(node, t)
		sendFn("start", node)
		m.starts += 1
		m.lastStartAt = t
		m.lastStartNode = node
		if m.sentNode ~= node then
			m.confirmedNode = nil
		end
		m.sentNode = node
	end

	local function stop()
		sendFn("stop")
		m.stops += 1
		m.sentNode = nil
		m.confirmedNode = nil
	end

	function m.update()
		local t = nowFn()
		local wake = nil
		local function wakeAt(x)
			if x ~= nil and (wake == nil or x < wake) then
				wake = x
			end
		end
		m.want = nil
		local canInput = m.held and m.alive and m.equipped
		local bagBlocked = m.bagFull or t < m.bagLatchUntil
		if not canInput or bagBlocked then
			-- 보낼 수 없다: 서버 세션이 있다고 보면 MineStop 한 번으로 놓는다
			if m.sentNode ~= nil then
				stop()
			end
			m.noTargetSince = nil
			setState("Idle")
			if canInput and not m.bagFull and t < m.bagLatchUntil then
				wakeAt(m.bagLatchUntil)
			end
			return wake
		end
		local want = nil
		if m.target ~= nil and isLive(m.target) then
			want = m.target
		end
		m.want = want
		if want == nil then
			if m.sentNode ~= nil then
				-- 대상이 사라졌다. 서버가 곧 끝내 주는 경우(NodeBroken)를 위해 retarget 만큼 기다렸다가 그래도 세션이 남아 있으면 멈춘다.
				m.noTargetSince = m.noTargetSince or t
				local due = m.noTargetSince + cfg.retarget
				if t >= due then
					stop()
					m.noTargetSince = nil
					setState("HoldNoTarget")
				else
					wakeAt(due)
					setState(if m.confirmedNode ~= nil then "Mining" else "Pending")
				end
			else
				m.noTargetSince = nil
				setState("HoldNoTarget")
			end
			return wake
		end
		m.noTargetSince = nil
		if m.sentNode ~= want then
			-- 새 세션을 시작하거나 다른 노드로 바꾼다. 직전 MineStart 와 retarget(0.2초, minResend 0.15초 이상)만큼 떨어져야 하고 조용한 시간 안에는 보내지 않는다.
			-- 놓았다 다시 누르기를 빠르게 되풀이해도 전송은 초당 5번을 넘지 않는다.
			local gap = math.max(cfg.minResend, cfg.retarget)
			local readyAt = math.max(m.lastStartAt + gap, m.quietUntil)
			if t >= readyAt then
				start(want, t)
				wakeAt(t + cfg.keepalive)
			else
				wakeAt(readyAt)
			end
		else
			-- 같은 노드: 킵얼라이브
			local due = m.lastStartAt + cfg.keepalive
			if t >= due then
				start(want, t)
				due = t + cfg.keepalive
			end
			wakeAt(due)
		end
		setState(if m.sentNode == want and m.confirmedNode == want then "Mining" else "Pending")
		return wake
	end

	-- 지금 스윙을 해도 되나: 보낼 대상이 있고(Pending·Mining), 서버가 거절한 직후의 조용한 시간이 아니다.
	-- 세션이 없는데 휘두르면 서버가 치지 않는 타격 연출이 난다(VT15-3).
	function m.canSwing()
		local state = m.state
		if state ~= "Pending" and state ~= "Mining" then
			return false
		end
		if m.sentNode == nil and nowFn() < m.quietUntil then
			return false
		end
		return true
	end

	-- 서버 MineState. Mining 은 내가 보낸 노드일 때만 확인으로 센다(늦게 온 옛 응답을 무시). Idle 은 세션이 끝난 것이다(nodeId 는 0 이다).
	-- 돌려주는 값: Idle 일 때 끝나기 전에 내가 보낸 노드(사유별 후처리용).
	function m.onMineState(stateName, nodeId, reason)
		local t = nowFn()
		if stateName == "Mining" then
			if m.sentNode ~= nil then
				if nodeId == m.sentNode then
					m.confirmedNode = nodeId
				end
			elseif nodeId ~= nil and nodeId == m.lastStartNode and nodeId == m.want then
				-- 새 노드에 MineStart 를 보낸 뒤에 옛 세션의 Idle 이 도착해 '보낸 노드' 기록이 지워졌다. 그 뒤에 온 Mining 은 내 마지막 요청의 확인이다.
				-- (받지 않으면 같은 노드 킵얼라이브는 서버가 상태를 다시 알리지 않아 Pending 에 머문다.)
				m.sentNode = nodeId
				m.confirmedNode = nodeId
			end
			return nil
		end
		if stateName == "Idle" then
			local previous = m.sentNode
			m.sentNode = nil
			m.confirmedNode = nil
			if reason == "BagFull" then
				m.bagLatchUntil = t + cfg.bagLatch
			elseif reason == "NodeBroken" or reason == "NodeGone" or reason == "TooHeavy" or reason == "OutOfRange" then
				-- 홀드를 유지한 채 바로 다시 조준한다
			else
				m.quietUntil = t + cfg.quiet
			end
			return previous
		end
		return nil
	end

	return m
end

-- ── 스윙 박자 ───────────────────────────────────────────────────────────────────────────────

-- opts = { now(), delay(seconds, fn), interval(), impactDelay?, isActive(), onSwing(): boolean }
-- start(): 첫 스윙은 max(지금, 마지막 스윙 격자 시각 + 간격). 한 번도 안 했거나 오래 쉬었으면 바로. 그 뒤로는 격자(at + 간격)를 따라 이어 간다.
-- stop(): 반복을 끊는다. 마지막 스윙의 타격 순간(impactDelay) 전에 멈췄으면 그 스윙은 서버가 치지 않았으므로 박자에서 뺀다.
-- onSwing() 이 true 를 돌려줘야(실제로 휘둘렀을 때) 박자 기록(lastAt)을 갱신한다.
function MiningController._newSwinger(opts)
	local impact = opts.impactDelay or FALLBACK_IMPACT
	local sw = { token = 0, lastAt = nil, prevAt = nil, swings = 0 }

	local function tick(token, at)
		if token ~= sw.token then
			return
		end
		if opts.isActive() and opts.onSwing() then
			sw.prevAt = sw.lastAt
			sw.lastAt = at
			sw.swings += 1
		end
		local interval = opts.interval()
		local now = opts.now()
		local nextAt = at + interval
		if nextAt < now then
			nextAt = now + interval -- 크게 밀렸으면 밀린 스윙은 건너뛴다
		end
		opts.delay(math.max(0, nextAt - now), function()
			tick(token, nextAt)
		end)
	end

	function sw.start()
		sw.token += 1
		local token = sw.token
		local now = opts.now()
		local first = now
		if sw.lastAt ~= nil then
			first = math.max(now, sw.lastAt + opts.interval())
		end
		if first - now < 1e-6 then
			tick(token, now)
		else
			opts.delay(first - now, function()
				tick(token, first)
			end)
		end
	end

	function sw.stop()
		sw.token += 1
		if sw.lastAt ~= nil and opts.now() - sw.lastAt < impact - 1e-6 then
			sw.lastAt = sw.prevAt
			sw.prevAt = nil
		end
	end

	return sw
end

-- ── 셸: 상태기계·스윙·화면을 한데 묶는다 ─────────────────────────────────────────────────────

-- opts = {
--   machine = { cfg, now, send, isLive, onState? }     -- _newMachine 에 그대로 넘긴다
--   now(), delay(seconds, fn), interval(), impactDelay?,
--   selector = { current(), clearCurrent(), evaluateNow(), exclude(id, seconds), excludeUntilBagChange(id) },
--   ui = { setTarget(id?), markTooHeavy(id, on) }, feedback = { onSwing(id), setPressing(on) }, facing = { setTarget(id?) },
-- }
-- 돌려주는 표: { machine, swinger, refresh(), onHeld(held), onTarget(id), onMineState(state, nodeId, reason), destroy() }
-- 시험은 가짜 협력자와 가짜 시계·대기열을 넣는다(Init·Start 를 부르지 않는다).
function MiningController._newShell(opts)
	local m = MiningController._newMachine(opts.machine)
	local swinger = MiningController._newSwinger({
		now = opts.now,
		delay = opts.delay,
		interval = opts.interval,
		impactDelay = opts.impactDelay,
		isActive = function()
			return m.canSwing()
		end,
		onSwing = function()
			local node = m.want
			if node == nil then
				return false
			end
			pcall(opts.feedback.onSwing, node)
			return true
		end,
	})
	local shell = { machine = m, swinger = swinger }
	local shownNode = nil
	local shownActive = false
	local scheduledAt = nil
	local suspended = false -- MineState Idle 처리 중에는 목표가 바뀌어도 상태기계를 돌리지 않는다(끝에서 한 번만 돌린다)
	local warned = false
	local refresh

	-- 상태기계 결과를 화면·방향 돌리기·스윙에 반영한다
	local function afterUpdate()
		local state = m.state
		local pending = state == "Pending" or state == "Mining"
		local node = if pending then m.want else nil
		if node ~= shownNode then
			shownNode = node
			pcall(opts.ui.setTarget, node)
			pcall(opts.facing.setTarget, node)
		end
		local active = m.canSwing()
		if active ~= shownActive then
			shownActive = active
			pcall(opts.feedback.setPressing, active)
			if active then
				swinger.start()
			else
				swinger.stop()
			end
		end
	end

	local function scheduleWake(wake)
		if wake == nil then
			return
		end
		local now = opts.now()
		if scheduledAt ~= nil and scheduledAt > now and scheduledAt <= wake + 0.001 then
			return -- 같은 때나 더 이른 때에 깨우도록 이미 걸려 있다
		end
		scheduledAt = wake
		local mine = wake
		opts.delay(math.max(0.01, wake - now), function()
			if scheduledAt == mine then
				scheduledAt = nil
			end
			refresh()
		end)
	end

	function refresh()
		local wake = m.update()
		afterUpdate()
		scheduleWake(wake)
	end

	function shell.refresh()
		refresh()
	end

	function shell.onHeld(held)
		m.held = held
		refresh()
	end

	-- TargetSelector.targetChanged. MineState Idle 를 처리하는 중이면 값만 받아 두고 끝에서 한 번 돌린다.
	function shell.onTarget(id)
		m.target = id
		if not suspended then
			refresh()
		end
	end

	function shell.onMineState(stateName, nodeId, reason)
		local previous = m.onMineState(stateName, nodeId, reason)
		if stateName == "Idle" then
			-- 세션이 끝났다: 유지 기억을 지우고(엄격한 사거리로 다시 고른다) 사유별로 후보를 정리한 뒤 새 대상을 바로 고른다(0.2초 안에 다시 조준).
			-- 이 사이에 상태기계를 돌리면 HoldNoTarget 을 거쳐 스윙 반복·링·방향이 노드마다 끊긴다(VT15-1). 그래서 끝에서 한 번만 돌린다.
			suspended = true
			local ok, err = pcall(function()
				opts.selector.clearCurrent()
				if previous ~= nil then
					if reason == "TooHeavy" then
						opts.selector.excludeUntilBagChange(previous)
						pcall(opts.ui.markTooHeavy, previous, true)
					elseif reason == "OutOfRange" then
						opts.selector.exclude(previous, OUT_OF_RANGE_SKIP)
					elseif reason == "NodeGone" then
						opts.selector.exclude(previous, NODE_GONE_SKIP)
					end
				end
				m.target = nil
				opts.selector.evaluateNow() -- 새 대상을 바로 고른다
				m.target = opts.selector.current()
			end)
			suspended = false
			if not ok and not warned then
				warned = true
				warn("[SMT][MiningController] MineState 처리 오류: " .. tostring(err))
			end
		end
		refresh()
	end

	function shell.destroy()
		swinger.stop()
		shownNode = nil
		shownActive = false
		scheduledAt = nil
	end

	return shell
end

-- ── 순수 함수: yaw ────────────────────────────────────────────────────────────────────────────

-- 각도를 [-π, π) 로 감는다.
function MiningController.wrapAngle(a)
	return (a + math.pi) % TWO_PI - math.pi
end

-- 현재 yaw(라디안)에서 목표 yaw 로 가장 짧은 쪽으로 돌되 dt 초 동안 maxDegPerSec 도 이하만 돌린다. ±180° 경계를 넘는 방향도 짧은 쪽이다.
function MiningController.stepYaw(current, target, dt, maxDegPerSec)
	local delta = MiningController.wrapAngle(target - current)
	local limit = math.rad(maxDegPerSec) * math.max(dt, 0)
	return MiningController.wrapAngle(current + math.clamp(delta, -limit, limit))
end

-- ── HRP 방향 돌리기 ─────────────────────────────────────────────────────────────────────────

local Facing = { connection = nil, nodeId = nil, humanoid = nil, ownsAutoRotate = false, ensureNew = false, warned = false }

local function characterParts()
	local player = localPlayer()
	local character = player and player.Character
	if character == nil then
		return nil
	end
	return character, character:FindFirstChildOfClass("Humanoid"), character:FindFirstChild("HumanoidRootPart")
end

local function restoreAutoRotate()
	local humanoid = Facing.humanoid
	local owned = Facing.ownsAutoRotate
	Facing.humanoid = nil
	Facing.ownsAutoRotate = false
	if humanoid ~= nil and owned then
		local ok = pcall(function()
			humanoid.AutoRotate = true
		end)
		if not ok or humanoid.Parent == nil then
			Facing.ensureNew = true -- 되돌리지 못했으면 새 캐릭터에서 true 를 보장한다
		end
	end
end

-- AutoRotate 를 끈다. 이미 false 이면 다른 쪽이 끈 것이라 건드리지 않고(소유로 적지 않고), 우리가 이미 쥐고 있으면 다시 하지 않는다.
local function grabAutoRotate(humanoid)
	if Facing.ownsAutoRotate or humanoid == nil or not humanoid.AutoRotate then
		return
	end
	local ok = pcall(function()
		humanoid.AutoRotate = false
	end)
	if ok then
		Facing.humanoid = humanoid
		Facing.ownsAutoRotate = true
	end
end

-- 카메라 고정 이동(시프트 락·1인칭)인가. 엔진의 카메라 기준 회전은 AutoRotate = true 에 기대므로 이때는 우리가 AutoRotate 를 쥐지 않는다(VT15-9).
local function cameraLocked()
	local d = MiningController._deps
	local behavior = nil
	if d ~= nil and d.mouseBehavior ~= nil then
		behavior = d.mouseBehavior()
	else
		local ok, value = pcall(function()
			return UserInputService.MouseBehavior
		end)
		if ok then
			behavior = value
		end
	end
	return behavior == Enum.MouseBehavior.LockCenter
end

function Facing.stop()
	if Facing.connection ~= nil then
		Facing.connection:Disconnect()
		Facing.connection = nil
	end
	Facing.nodeId = nil
	restoreAutoRotate()
end

local function faceStep(dt)
	local nodeId = Facing.nodeId
	local record = nodeId ~= nil and TargetSelector.getRecord(nodeId) or nil
	local _, humanoid, hrp = characterParts()
	if record == nil or record.cframe == nil or humanoid == nil or hrp == nil or humanoid.Health <= 0 then
		Facing.stop()
		return
	end
	if cameraLocked() then
		-- 카메라가 캐릭터를 돌린다: AutoRotate 를 돌려주고 겹쳐 돌리지 않는다. 고정이 풀리면 아래에서 다시 쥔다.
		restoreAutoRotate()
		return
	end
	grabAutoRotate(humanoid)
	local toNode = record.cframe.Position - hrp.Position
	local flat = Vector3.new(toNode.X, 0, toNode.Z)
	if flat.Magnitude < FACE_MIN_DISTANCE then
		return
	end
	local look = hrp.CFrame.LookVector
	local currentYaw = math.atan2(-look.X, -look.Z)
	local targetYaw = math.atan2(-flat.X, -flat.Z)
	local turn = config().Play.Mining.faceTurnDegPerSec
	local newYaw = MiningController.stepYaw(currentYaw, targetYaw, math.min(dt, MAX_FACE_DT), turn)
	hrp.CFrame = CFrame.new(hrp.Position) * CFrame.Angles(0, newYaw, 0) -- 위치는 그대로, 방향만
end
Facing.step = faceStep

function Facing.setTarget(nodeId)
	if nodeId == nil then
		Facing.stop()
		return
	end
	Facing.nodeId = nodeId
	if Facing.connection ~= nil then
		return
	end
	local _, humanoid, hrp = characterParts()
	if humanoid == nil or hrp == nil then
		return
	end
	if not cameraLocked() then
		grabAutoRotate(humanoid)
	end
	Facing.connection = RunService.Heartbeat:Connect(function(dt)
		local ok, err = pcall(faceStep, dt)
		if not ok then
			Facing.stop() -- 오류가 나도 AutoRotate 를 되돌린다
			if not Facing.warned then
				Facing.warned = true
				warn("[SMT][MiningController] 방향 돌리기 오류: " .. tostring(err))
			end
		end
	end)
end

MiningController._facing = Facing

-- ── 셸 연결: 입력·속성·이벤트를 셸에 이어 준다 ───────────────────────────────────────────────

local shell = nil
local machine = nil
local started = false
local connections = {}
local characterConnections = {}

local function swingInterval()
	local ok, interval = pcall(function()
		local player = localPlayer()
		local tier = player and player:GetAttribute(names().Attr.PickaxeTier)
		local pickaxe = config().Pickaxes[tonumber(tier) or 1] or config().Pickaxes[1]
		return pickaxe.swingInterval
	end)
	if ok and type(interval) == "number" and interval > 0 then
		return interval
	end
	return FALLBACK_SWING
end

local function refreshMachine()
	if shell ~= nil then
		shell.refresh()
	end
end

function MiningController.state()
	if machine == nil then
		return "Idle"
	end
	return machine.state
end

function MiningController.currentNode()
	if machine == nil then
		return nil
	end
	local state = machine.state
	if state == "Pending" or state == "Mining" then
		return machine.want
	end
	return nil
end

local function onMineState(stateName, nodeId, reason)
	if shell == nil then
		return
	end
	shell.onMineState(stateName, nodeId, reason)
end

local function readBagFull()
	local player = localPlayer()
	return player ~= nil and player:GetAttribute(names().Attr.BagFull) == true
end

local function checkEquipped()
	local player = localPlayer()
	local character = player and player.Character
	local tool = character and character:FindFirstChild("Pickaxe")
	machine.equipped = tool ~= nil and tool:IsA("Tool")
end

local function disconnectCharacter()
	for _, connection in ipairs(characterConnections) do
		connection:Disconnect()
	end
	characterConnections = {}
end

local function checkAlive(humanoid)
	machine.alive = humanoid ~= nil and humanoid.Health > 0
end

local function bindCharacter(character)
	disconnectCharacter()
	Facing.stop()
	if Facing.ensureNew then
		Facing.ensureNew = false
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			pcall(function()
				humanoid.AutoRotate = true
			end)
		end
	end
	if character == nil then
		machine.alive = false
		machine.equipped = false
		refreshMachine()
		return
	end
	local function bindHumanoid(humanoid)
		checkAlive(humanoid)
		characterConnections[#characterConnections + 1] = humanoid.HealthChanged:Connect(function()
			checkAlive(humanoid)
			refreshMachine()
		end)
		characterConnections[#characterConnections + 1] = humanoid.Died:Connect(function()
			machine.alive = false
			refreshMachine()
		end)
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		bindHumanoid(humanoid)
	else
		machine.alive = false
	end
	checkEquipped()
	characterConnections[#characterConnections + 1] = character.ChildAdded:Connect(function(child)
		if child:IsA("Humanoid") then
			bindHumanoid(child)
		end
		checkEquipped()
		refreshMachine()
	end)
	characterConnections[#characterConnections + 1] = character.ChildRemoved:Connect(function()
		checkEquipped()
		refreshMachine()
	end)
	refreshMachine()
end

function MiningController.Init()
	-- 서버 이벤트는 Init 에서 연결한다(Client.Main 이 모든 Start 가 끝난 뒤 쌓아 둔 MineState 를 넘겨 준다).
	local Names = names()
	net().on(Names.Remote.MineState, onMineState)
end

function MiningController.Start()
	if started then
		return
	end
	started = true
	local Names = names()
	local m = config().Play.Mining
	local N = net()
	shell = MiningController._newShell({
		machine = {
			cfg = {
				keepalive = m.keepaliveInterval,
				minResend = m.minResend,
				retarget = m.retargetDelay,
				quiet = QUIET_AFTER_IDLE,
				bagLatch = BAG_FULL_LATCH,
			},
			now = nowSeconds,
			send = function(kind, nodeId)
				MiningController._sendVia(N, Names, kind, nodeId)
			end,
			isLive = TargetSelector.isLive,
			onState = function(new)
				fireState(new)
			end,
		},
		now = nowSeconds,
		delay = task.delay,
		interval = swingInterval,
		impactDelay = MiningFeedback.impactDelay,
		selector = TargetSelector,
		ui = NodeUi,
		feedback = MiningFeedback,
		facing = Facing,
	})
	machine = shell.machine
	machine.held = MiningInput.isHeld()
	machine.bagFull = readBagFull()
	machine.target = TargetSelector.current()
	connections[#connections + 1] = MiningInput.changed:Connect(function(held)
		shell.onHeld(held)
	end)
	connections[#connections + 1] = TargetSelector.targetChanged:Connect(function(id)
		shell.onTarget(id)
	end)
	local player = localPlayer()
	if player ~= nil then
		connections[#connections + 1] = player:GetAttributeChangedSignal(Names.Attr.BagFull):Connect(function()
			machine.bagFull = readBagFull()
			refreshMachine()
		end)
		connections[#connections + 1] = player.CharacterAdded:Connect(bindCharacter)
		connections[#connections + 1] = player.CharacterRemoving:Connect(function()
			Facing.stop()
		end)
		bindCharacter(player.Character)
	end
	refreshMachine()
end

-- 시험용 이음매 ---------------------------------------------------------------------------------
function MiningController._machine()
	return machine
end

function MiningController._shell()
	return shell
end

function MiningController._reset()
	if shell ~= nil then
		shell.destroy()
	end
	Facing.stop()
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	connections = {}
	disconnectCharacter()
	machine, shell, started = nil, nil, false
end

return MiningController
