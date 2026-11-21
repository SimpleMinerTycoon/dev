--!nonstrict
-- ServerScriptService.QA.Commands.Mining  [T12]  (Studio 전용 QA 명령, 계획 4.9)
-- 명령 7개: nodeStats, nodes, forceRespawn, setNodeHp, advanceNodeIds, forceHit, setRewardMode  (+ state 조각)
-- 규칙
--  * 명령 모듈 틀: { [cmd] = fn(player, args) } 와 선택 state(player, args). player는 QABootstrap이 허용 검사를 통과시킨 대상 플레이어다.
--  * 노드·프로필을 바꾸는 명령은 Studio이고 DataService.getMode()가 Mock 또는 Dev일 때만 한다. 아니면 { ok = false, code = "Denied" }.
--  * 서비스는 맨 위에서 require하지 않고 쓸 때 늦게 읽는다(late). 서비스가 없으면 Unavailable.
--  * forceHit은 실제 타격과 같은 파괴·보상 함수(MiningService 안)를 부른다. 따로 구현하지 않는다.
--  * DebugBridge를 건너는 표는 문자열 키 딕셔너리나 1부터 이어지는 배열만 쓴다(nodes는 tostring(id) 키).
--  * 도우미는 local이나 _ 접두사로 둔다(QABootstrap은 _로 시작하는 키를 명령으로 등록하지 않는다).

local RunService = game:GetService("RunService")

local Server = script.Parent.Parent.Parent:FindFirstChild("Server")

local MAX_NODE_ROWS = 20 -- nodes·state.nodes가 한 번에 돌려주는 노드 수 상한(W3-12)

local Mining = {}

local function late(folderName, moduleName)
	local folder = Server and Server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
	end
	return nil
end

local function denied(code)
	return { ok = false, code = code or "Denied" }
end

local function unavailable()
	return { ok = false, code = "Unavailable" }
end

local function badArgs()
	return { ok = false, code = "BadArgs" }
end

-- 값(isStudio, mode)을 인자로 받는 순수 판정이라 Edit에서 비 Studio 사례를 시험한다. 통과하면 nil, 거절이면 코드.
local function guardCode(studio, mode)
	if studio ~= true then
		return "Denied"
	end
	if mode ~= "Mock" and mode ~= "Dev" then
		return "Denied"
	end
	return nil
end
Mining._guardCode = guardCode

-- Studio · Mock/Dev. 통과하면 nil, 거절이면 거절 표
local function guard()
	local dataService = late("Services", "DataService")
	local mode = nil
	if dataService and type(dataService.getMode) == "function" then
		local ok, result = pcall(dataService.getMode)
		if ok then
			mode = result
		end
	end
	local code = guardCode(RunService:IsStudio(), mode)
	if code ~= nil then
		return denied(code)
	end
	return nil
end

local function isNumber(x)
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- args.ids(배열) 또는 args.id·args.nodeId(숫자 하나)에서 노드 id를 모은다(숫자만, 겹침 없이, 최대 20개)
local function collectIds(args)
	local ids, seen = {}, {}
	local function add(value)
		if isNumber(value) and not seen[value] and #ids < MAX_NODE_ROWS then
			seen[value] = true
			ids[#ids + 1] = value
		end
	end
	if type(args.ids) == "table" then
		for _, value in ipairs(args.ids) do
			add(value)
		end
	end
	add(args.id)
	add(args.nodeId)
	return ids
end

-- 요청한 노드의 행(키는 tostring(id)). 없는 id는 빠진다.
local function nodeRows(args)
	local rows = {}
	local nodeService = late("Services", "NodeService")
	local clock = late("Core", "Clock")
	if nodeService == nil or clock == nil then
		return rows
	end
	local now = clock.now()
	for _, id in ipairs(collectIds(args)) do
		local rec = nodeService.getNode(id)
		if rec ~= nil then
			rows[tostring(id)] = {
				hp = rec.hp,
				maxHp = rec.maxHp,
				dead = not rec.alive,
				respawnIn = if rec.alive then 0 else math.max(0, (rec.respawnAt or now) - now),
				position = rec.cframe.Position,
			}
		end
	end
	return rows
end

-- 계정별 통계(키는 tostring(uid)). userId가 있으면 그 계정, all이면 전체, 아니면 대상 플레이어.
local function statRows(player, args)
	local rows = {}
	local nodeService = late("Services", "NodeService")
	if nodeService == nil then
		return rows
	end
	if isNumber(args.userId) then
		local snap = nodeService.stats(args.userId)
		if snap ~= nil then
			rows[tostring(args.userId)] = snap
		end
	elseif args.all == true then
		for uid, snap in pairs(nodeService.stats()) do
			rows[tostring(uid)] = snap
		end
	elseif player ~= nil then
		local snap = nodeService.stats(player)
		if snap ~= nil then
			rows[tostring(player.UserId)] = snap
		end
	end
	return rows
end

---------------------------------------------------------------- 명령

-- 읽기 전용. nodeStats({ userId = n })는 그 계정, ({ all = true })는 전체, 인자 없으면 대상 플레이어의 통계다.
function Mining.nodeStats(player, args)
	if late("Services", "NodeService") == nil then
		return unavailable()
	end
	return { ok = true, nodeStats = statRows(player, args) }
end

-- 읽기 전용. nodes({ ids = { 12, 13 } })는 요청한 노드만(최대 20개). 키는 tostring(id).
function Mining.nodes(player, args)
	if late("Services", "NodeService") == nil then
		return unavailable()
	end
	return { ok = true, nodes = nodeRows(args) }
end

-- forceRespawn({ id = 노드 id 또는 "all" }): 죽은 노드를 지금 다시 만든다. 살아 있는 노드 id를 주면 그 자리를 다시 굴린다.
function Mining.forceRespawn(player, args)
	local g = guard()
	if g then
		return g
	end
	local nodeService = late("Services", "NodeService")
	if nodeService == nil then
		return unavailable()
	end
	local target = args.id
	if target == nil then
		target = args.nodeId
	end
	if target ~= "all" and not isNumber(target) then
		return badArgs()
	end
	local made = nodeService.qaForceRespawn(target)
	if made == nil then
		return denied()
	end
	return { ok = true, count = #made, ids = made }
end

-- setNodeHp({ id, hp }): 살아 있는 노드의 HP를 정한다(0 초과, MaxHp 이하).
function Mining.setNodeHp(player, args)
	local g = guard()
	if g then
		return g
	end
	local nodeService = late("Services", "NodeService")
	if nodeService == nil then
		return unavailable()
	end
	local id = args.id
	if id == nil then
		id = args.nodeId
	end
	if not isNumber(id) or not isNumber(args.hp) then
		return badArgs()
	end
	local hp = nodeService.qaSetNodeHp(id, args.hp)
	if hp == nil then
		return badArgs()
	end
	return { ok = true, hp = hp }
end

-- advanceNodeIds({ n }): 다음 노드 id를 n만큼 올린다(0 이상의 정수만, 2147483646 이하로 자른다).
function Mining.advanceNodeIds(player, args)
	local g = guard()
	if g then
		return g
	end
	local nodeService = late("Services", "NodeService")
	if nodeService == nil then
		return unavailable()
	end
	local nextId = nodeService.qaAdvanceIds(args.n)
	if nextId == nil then
		return badArgs()
	end
	return { ok = true, nextId = nextId }
end

-- forceHit({ nodeId, times, userId? }): 실제 타격과 같은 파괴·보상 함수로 노드를 times번 친다(최대 50).
-- userId가 없으면 대상 플레이어, 자리에 없는 id(-100 이하)면 가짜 기여자. 데미지는 대상 플레이어의 계산 값이다.
function Mining.forceHit(player, args)
	local g = guard()
	if g then
		return g
	end
	local miningService = late("Services", "MiningService")
	if miningService == nil then
		return unavailable()
	end
	local id = args.nodeId
	if id == nil then
		id = args.id
	end
	if not isNumber(id) then
		return badArgs()
	end
	-- 가짜 기여자 id는 -100 이하의 정수만 받는다(조건 T12-12). 없으면 대상 플레이어가 친다. 양수나 서버에 있는 사람의 id는 BadArgs.
	local fakeId = args.userId
	if fakeId ~= nil and not (isNumber(fakeId) and fakeId <= -100 and fakeId % 1 == 0) then
		return badArgs()
	end
	local dataService = late("Services", "DataService")
	if dataService == nil or dataService.getProfile(player) == nil then
		return denied("NoProfile")
	end
	local summary = miningService.qaForceHit(player, id, args.times, args.userId)
	if summary == nil then
		return denied()
	end
	summary.ok = true
	return summary
end

-- setRewardMode({ mode = "LastHit" | "MostDamage" }): Server.Tables.Play.Mining.rewardMode 한 칸만 바꾼다(T18 서버 단위 재현용).
function Mining.setRewardMode(player, args)
	if not RunService:IsStudio() then
		return denied()
	end
	local g = guard()
	if g then
		return g
	end
	local mode = args.mode
	if mode ~= "LastHit" and mode ~= "MostDamage" then
		return badArgs()
	end
	local play = late("Tables", "Play")
	if play == nil or type(play.Mining) ~= "table" then
		return unavailable()
	end
	local previous = play.Mining.rewardMode
	play.Mining.rewardMode = mode
	return { ok = true, mode = mode, previous = previous }
end

---------------------------------------------------------------- state

-- state 스냅샷의 mining·nodes·nodeStats·cfg(swing, damage, mineRange) 칸. 값은 속성이 아니라 서버 표에서 읽는다.
-- nodes는 args.ids로 요청한 것만이다(없으면 빈 표).
function Mining.state(player, args)
	local out = { nodes = nodeRows(args or {}), nodeStats = statRows(player, args or {}) }
	local miningService = late("Services", "MiningService")
	if miningService and type(miningService.qaState) == "function" then
		local part = miningService.qaState(player)
		if part ~= nil then
			out.mining = part.mining
			out.cfg = part.cfg
		end
	end
	return out
end

return Mining
