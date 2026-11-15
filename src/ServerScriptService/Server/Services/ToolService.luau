--!nonstrict
-- ServerScriptService.Server.Services.ToolService  [T13]  Order 60
-- 곡괭이 Tool 지급·자동 장착·이탈 점검(계획 4.4, 4.2 템플릿 속성 / 결정 W3-17·W3-70 / 정보보안 조건 T13-4·T13-5).
--   * Tool은 ReplicatedStorage.Assets.Pickaxes의 템플릿을 서버가 Clone한 하나뿐이다. 이름은 Pickaxe이고
--     서버가 플레이어마다 그 참조를 들고 있다. 단계는 프로필 Gear.PickaxeTier만 읽는다(Tool 속성은 판정에 읽지 않는다).
--   * 새로 줄 때마다 먼저 Backpack·Character·StarterGear의 Pickaxe와 서버가 들고 있던 옛 Tool(월드로 나갔어도)을 모두 지우고 하나만 남긴다.
--     템플릿이 없는 단계는 있는 가장 높은 단계 템플릿으로 대신하고 오류 한 줄을 남긴다(nil 오류 금지).
--     복제본은 늘 CanBeDropped = false다(Backspace로 월드에 떨어뜨리지 못한다).
--   * 이탈 = 곡괭이가 Backpack·Character 밖에 있거나(파괴 포함) 2개 이상일 때만이다. 세기·이탈 처리·다시 장착은
--     이 서비스의 주기 점검(1초)만 한다. 자기 삭제(rebuildPickaxe)·사망·리스폰·퇴장·종료 중에는 점검을 끈다.
--     리스폰 순서가 바뀌어도 오탐이 없게, Tool을 준 캐릭터(st.character)가 지금 캐릭터와 다르면(새 캐릭터가 OnCharacterReady를 거치기 전) 점검을 건너뛴다.
--     처리: 남는 것 삭제(월드로 나간 추적 Tool 포함) + 재지급(한 번) + TOOL_STRAY. 정직한 플레이에서 TOOL_STRAY는 0이다.
--   * isPickaxeEquipped는 읽기 전용이다. MiningService는 시작과 매 타격에 이것만 본다. 다시 쥐여 주는 것은 이 서비스만 한다.
--   * Tool.Activated·Equipped·Unequipped로 판정이나 보상을 하지 않는다.
--   * 훅은 양보하지 않는다. 주기 점검과 Backpack 재시도는 task.spawn으로 띄운 스레드에서만 기다린다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent.Parent
local Log = require(Server.Core.Log)
local Names = require(ReplicatedStorage.Shared.Names)

local ToolService = {}
ToolService.Name = "ToolService"
ToolService.Order = 60

-- 시험용 이음매(Edit 자체 점검만 쓴다): clock, enforcement, templates(템플릿 폴더). 다른 모듈은 부르지 않는다.
ToolService._deps = nil

local TOOL_NAME = "Pickaxe" -- 허용 목록의 이름(계획 4.2, 결정 2.4 (6))
local CHECK_SECONDS = 1 -- 주기 점검 간격(결정 W3-70)
local RETRY_STEP_SECONDS = 0.25 -- Backpack이 아직 없을 때 다시 해 보는 간격
local RETRY_LIMIT_SECONDS = 5 -- 재시도 상한(결정 W3-17의 5초)
local RETRY_LIMIT_STEPS = 40 -- 시계가 멈춰도 반복이 끝나게 하는 횟수 상한

local logger = Log.get("Tool")

local S = nil -- 서비스 레지스트리(Init에서 받는다)
local states = {} -- player -> { tool, character, suspended, gen }
local warnedTiers = {} -- 템플릿이 없어 대신한 단계(서버당 한 번만 오류를 남긴다)
local cache = {}
local running = false

local function dep(key, loader)
	local d = ToolService._deps
	if d and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

-- 같은 서버의 다른 모듈(늦은 require). 없으면 nil. 불러오기 오류는 모듈 이름을 msg에 넣어 남긴다.
local function lateModule(folderName, moduleName)
	local key = folderName .. "." .. moduleName
	if cache[key] ~= nil then
		return cache[key]
	end
	local folder = Server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			cache[key] = result
			return result
		end
		logger:error("module require failed " .. moduleName, { module = moduleName })
	end
	return nil
end

local function now()
	local clock = dep("clock", function()
		return lateModule("Core", "Clock")
	end)
	if clock ~= nil and type(clock.now) == "function" then
		return clock.now()
	end
	return 0
end

local function svc(name)
	return S and S[name] or nil
end

local function partsOf(player)
	local playerService = svc("PlayerService")
	if playerService ~= nil and type(playerService.getParts) == "function" then
		return playerService.getParts(player)
	end
	return nil
end

-- 프로필이 없으면(종료 중 포함) nil. 아무것도 바꾸지 않고 끝내는 쪽이 부른다(공통-5).
local function profileOf(player)
	local dataService = svc("DataService")
	if dataService == nil then
		return nil
	end
	local data = dataService.getData(player)
	if type(data) ~= "table" then
		return nil
	end
	return data
end

local function gearTierOf(data)
	local gear = data and data.Gear
	local tier = gear and gear.PickaxeTier
	if type(tier) ~= "number" or tier ~= tier or tier < 1 or tier % 1 ~= 0 then
		return 1
	end
	return tier
end

local function stateOf(player)
	local st = states[player]
	if st == nil then
		st = { tool = nil, character = nil, suspended = true, gen = 0 }
		states[player] = st
	end
	return st
end

-- 템플릿 -------------------------------------------------------------------------------

local function templateFolder()
	return dep("templates", function()
		local assets = ReplicatedStorage:FindFirstChild("Assets")
		return assets and assets:FindFirstChild("Pickaxes")
	end)
end

-- 템플릿 고르기: 그 단계가 있으면 그것, 없으면 그 단계 이하에서 가장 높은 것, 그것도 없으면 있는 가장 높은 것.
-- 반환: 템플릿, 쓴 단계 번호(템플릿이 하나도 없으면 nil)
function ToolService._pickTemplate(folder, gearTier)
	if folder == nil then
		return nil, nil
	end
	local exact = folder:FindFirstChild(string.format("Pickaxe_%02d", gearTier))
	if exact ~= nil and exact:IsA("Tool") then
		return exact, gearTier
	end
	local below, belowNumber, any, anyNumber = nil, 0, nil, 0
	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("Tool") then
			local number = tonumber(string.match(child.Name, "^Pickaxe_(%d+)$"))
			if number ~= nil then
				if number <= gearTier and number > belowNumber then
					below, belowNumber = child, number
				end
				if number > anyNumber then
					any, anyNumber = child, number
				end
			end
		end
	end
	if below ~= nil then
		return below, belowNumber
	end
	return any, anyNumber
end

-- 복제본의 부품은 늘 충돌·접촉·질의가 없고 질량이 없다(PR-12). 템플릿이 틀려도 플레이어를 밀지 못하게 한 번 더 맞춘다.
local function normalizePhysics(tool)
	for _, part in ipairs(tool:GetDescendants()) do
		if part:IsA("BasePart") then
			if part.CanCollide then
				part.CanCollide = false
			end
			if part.CanTouch then
				part.CanTouch = false
			end
			if part.CanQuery then
				part.CanQuery = false
			end
			if not part.Massless then
				part.Massless = true
			end
		end
	end
end

-- 템플릿을 복제해 이름을 Pickaxe로 바꾼다. 반환: Tool, 쓴 템플릿 단계. 템플릿이 하나도 없으면 오류 한 줄을 남기고 nil.
function ToolService._makeTool(gearTier)
	local template, usedTier = ToolService._pickTemplate(templateFolder(), gearTier)
	if template == nil then
		logger:error("pickaxe template missing", { want = gearTier })
		return nil, nil
	end
	if usedTier ~= gearTier and not warnedTiers[gearTier] then
		warnedTiers[gearTier] = true
		logger:error("pickaxe template substituted", { want = gearTier, used = usedTier })
	end
	local tool = template:Clone()
	tool.Name = TOOL_NAME
	tool.CanBeDropped = false -- 템플릿이 틀려도 Backspace로 월드에 떨어뜨리지 못하게 한 번 더 맞춘다(normalizePhysics와 같은 뜻)
	if usedTier ~= gearTier then
		tool:SetAttribute(Names.Attr.Tier, gearTier) -- 대신한 템플릿이어도 Tool의 단계는 프로필 단계다
	end
	normalizePhysics(tool)
	return tool, usedTier
end

-- Backpack·Character·StarterGear의 Pickaxe를 모두 지운다. 지운 개수를 돌려준다.
local function clearPickaxes(player)
	local removed = 0
	local function sweep(container)
		if container == nil then
			return
		end
		for _, child in ipairs(container:GetChildren()) do
			if child.Name == TOOL_NAME and child:IsA("Tool") then
				child:Destroy()
				removed += 1
			end
		end
	end
	sweep(player:FindFirstChildOfClass("Backpack"))
	sweep(player.Character)
	sweep(player:FindFirstChild("StarterGear"))
	return removed
end

-- 서버가 들고 있는 추적 Tool을 어디에 있든 지우고 참조를 비운다(사망·리스폰·퇴장 때 월드에 남지 않게 한다).
local function dropTracked(st)
	local tool = st.tool
	st.tool = nil
	st.character = nil
	if tool ~= nil then
		pcall(tool.Destroy, tool)
	end
end

-- 지급·장착 -----------------------------------------------------------------------------

-- 프로필 단계로 새 Tool을 만들어 Backpack에 넣고 장착한다. 이미 있는 Pickaxe는 먼저 모두 지운다(하나만 남긴다).
-- 서버가 추적하던 옛 Tool은 Backpack·Character 밖(월드 등)으로 나갔어도 함께 지운다.
-- 프로필이나 Backpack이 없으면 아무것도 바꾸지 않고 nil(부르는 쪽이 필요하면 다시 한다).
function ToolService.rebuildPickaxe(player)
	local data = profileOf(player)
	if data == nil then
		return nil
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	if backpack == nil then
		return nil
	end
	local tool = ToolService._makeTool(gearTierOf(data))
	if tool == nil then
		return nil -- 템플릿이 없으면 있던 곡괭이를 그대로 둔다
	end
	local st = stateOf(player)
	local previous = st.tool
	clearPickaxes(player)
	if previous ~= nil and previous ~= tool then
		pcall(previous.Destroy, previous) -- 추적하던 옛 Tool이 월드 등 밖으로 나갔어도 남기지 않는다(이미 지워졌으면 아무 일도 없다)
	end
	tool.Parent = backpack
	st.tool = tool
	st.character = player.Character -- 이 Tool을 준 캐릭터(점검은 지금 캐릭터가 이것일 때만 한다)
	local parts = partsOf(player)
	if parts ~= nil then
		pcall(function()
			parts.humanoid:EquipTool(tool)
		end)
	end
	return tool
end

-- 읽기 전용: 추적 중인 Tool의 부모가 그 플레이어의 캐릭터인가. MiningService가 시작과 매 타격에 이것만 본다.
function ToolService.isPickaxeEquipped(player)
	local st = states[player]
	local tool = st and st.tool
	if tool == nil or tool.Parent == nil then
		return false
	end
	local character = player.Character
	return character ~= nil and tool.Parent == character
end

-- 추적 중인 같은 Tool을 다시 장착할 뿐이다(새로 만들지 않는다). 장착 여부를 돌려준다.
function ToolService.ensurePickaxeEquipped(player)
	local st = states[player]
	local tool = st and st.tool
	if tool == nil or tool.Parent == nil then
		return false
	end
	local parts = partsOf(player)
	if parts == nil then
		return false
	end
	if tool.Parent == parts.character then
		return true
	end
	if tool.Parent ~= player:FindFirstChildOfClass("Backpack") then
		return false
	end
	pcall(function()
		parts.humanoid:EquipTool(tool)
	end)
	return tool.Parent == parts.character
end

-- Backpack이 아직 없을 때: 훅 안에서 기다리지 않고 task.spawn으로 실제 시간 5초까지 다시 해 본다.
local function retryGive(player, st, gen)
	local deadline = now() + RETRY_LIMIT_SECONDS
	for _ = 1, RETRY_LIMIT_STEPS do
		task.wait(RETRY_STEP_SECONDS)
		if st.gen ~= gen or states[player] ~= st then
			return -- 그 사이 캐릭터가 바뀌었거나 플레이어가 나갔다
		end
		if ToolService.rebuildPickaxe(player) ~= nil then
			st.suspended = false
			return
		end
		if now() > deadline then
			break
		end
	end
	if st.gen == gen and states[player] == st then
		logger:error("pickaxe give timeout", { uid = player.UserId })
	end
end

-- 지급을 한 번 시도하고 안 되면 재시도를 띄운다. 지급이 끝날 때까지 이탈 점검은 꺼 둔다.
local function giveOrRetry(player, st)
	st.gen += 1
	local gen = st.gen
	st.suspended = true
	if ToolService.rebuildPickaxe(player) ~= nil then
		st.suspended = false
		return true
	end
	task.spawn(retryGive, player, st, gen)
	return false
end

-- 이탈 판정 -----------------------------------------------------------------------------

-- 한 번의 판정(순수 함수). snap = { alive, suspended, inside, count, equipped }
--   alive: 살아 있는 캐릭터가 있다 / suspended: 지급 중·사망·리스폰·퇴장 중이라 점검을 끈 상태
--   inside: 추적 중인 Tool이 있고 Backpack이나 Character 안에 있다 / count: Backpack·Character 안의 Pickaxe 개수
--   equipped: 추적 중인 Tool이 Character 안에 있다
-- 반환: "skip"(점검 끔) | "stray"(이탈) | "equip"(다시 장착) | "ok"
function ToolService._judge(snap)
	if snap.suspended or not snap.alive then
		return "skip"
	end
	if not snap.inside or snap.count >= 2 then
		return "stray"
	end
	if not snap.equipped then
		return "equip"
	end
	return "ok"
end

local function tallyPickaxes(container)
	local count = 0
	if container ~= nil then
		for _, child in ipairs(container:GetChildren()) do
			if child.Name == TOOL_NAME and child:IsA("Tool") then
				count += 1
			end
		end
	end
	return count
end

local function snapshotOf(player, st)
	local backpack = player:FindFirstChildOfClass("Backpack")
	local character = player.Character
	local tool = st.tool
	local parent = tool and tool.Parent
	local inside = parent ~= nil and (parent == backpack or parent == character)
	return {
		alive = partsOf(player) ~= nil,
		suspended = st.suspended or character ~= st.character, -- 새 캐릭터가 OnCharacterReady를 거치기 전에는 점검하지 않는다
		inside = inside,
		count = tallyPickaxes(backpack) + tallyPickaxes(character),
		equipped = parent ~= nil and parent == character,
	}
end

-- 플레이어 한 명의 점검 한 번. 이탈이면 남는 것을 지우고 한 번만 다시 주고 TOOL_STRAY를 낸다.
local function checkPlayer(player, st)
	local snap = snapshotOf(player, st)
	local action = ToolService._judge(snap)
	if action == "stray" then
		giveOrRetry(player, st)
		local enforcement = dep("enforcement", function()
			return lateModule("Security", "Enforcement")
		end)
		if enforcement ~= nil then
			local inside = if snap.inside then 1 else 0
			enforcement.signal(player, "TOOL_STRAY", "n=" .. tostring(snap.count) .. " in=" .. tostring(inside))
		end
	elseif action == "equip" then
		ToolService.ensurePickaxeEquipped(player)
	end
	return action
end

-- 시험용 이음매: 그 플레이어의 점검 한 번(주기 점검과 같은 함수). 상태가 없으면 nil
function ToolService._checkPlayer(player)
	local st = states[player]
	if st == nil then
		return nil
	end
	return checkPlayer(player, st)
end

local function checkAll()
	for player, st in pairs(states) do
		local ok, err = pcall(checkPlayer, player, st)
		if not ok then
			logger:error("tool check failed", { uid = player.UserId, err = string.sub(tostring(err), 1, 120) })
			local enforcement = dep("enforcement", function()
				return lateModule("Security", "Enforcement")
			end)
			if enforcement ~= nil then
				pcall(enforcement.signal, player, "GUARD_ERROR", "tool")
			end
		end
	end
end

ToolService._checkAll = checkAll -- 시험용 이음매(주기 점검 한 번)

-- Start에서 task.spawn으로 띄운다. 훅 안에서 기다리지 않는다. 한 번의 오류로 루프가 죽지 않게 점검 한 번을 pcall로 감싼다.
local function loop()
	while running do
		task.wait(CHECK_SECONDS)
		if not running then
			break
		end
		local ok, err = pcall(checkAll)
		if not ok then
			logger:error("tool loop failed", { err = string.sub(tostring(err), 1, 120) })
		end
	end
end

-- 서비스 틀 -----------------------------------------------------------------------------

function ToolService.Init(registry)
	S = registry
end

function ToolService.Start()
	if svc("DataService") == nil or svc("PlayerService") == nil then
		error("ToolService: DataService·PlayerService가 필요하다")
	end
	if running then
		return
	end
	running = true
	task.spawn(loop)
end

function ToolService.OnPlayerReady(player, data)
	states[player] = { tool = nil, character = nil, suspended = true, gen = 0 }
end

-- 캐릭터마다 1개를 준다. Backpack이 아직 없으면 task.spawn으로 재시도한다.
function ToolService.OnCharacterReady(player, character, humanoid)
	giveOrRetry(player, stateOf(player))
end

-- 사망·리스폰 중에는 점검을 끈다. 옛 캐릭터의 Tool은 Backpack과 함께 사라지고, 월드로 나가 있던 추적 Tool은 여기서 지운다.
-- 이미 새 캐릭터에 곡괭이를 준 뒤 옛 캐릭터의 알림이 늦게 온 경우(character ~= st.character)는 지금 상태를 건드리지 않는다.
function ToolService.OnCharacterRemoving(player, character)
	local st = states[player]
	if st ~= nil and character == st.character then
		st.suspended = true
		st.gen += 1
		dropTracked(st)
	end
end

function ToolService.OnPlayerLeaving(player)
	local st = states[player]
	if st ~= nil then
		st.suspended = true
		st.gen += 1
		dropTracked(st)
	end
	states[player] = nil
end

function ToolService.OnShutdown()
	running = false
end

return ToolService
