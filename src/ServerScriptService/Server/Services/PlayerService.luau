--!nonstrict
-- ServerScriptService.Server.Services.PlayerService  [T04]  Order 5
-- 플레이어 수명주기를 구동한다(계획 4.4, 4.10). 다른 서비스의 OnPlayerReady 등 훅은 이 모듈이 Core.Services.runHook으로 부른다.
--   접속: PlayerAdded(또는 begin()의 기존 플레이어) -> DataLoaded = false -> DataService.loadAsync(실패하면 일반 문구로 킥,
--         빈 데이터로 진행하지 않음) -> OnPlayerReady 훅 -> DataLoaded = true -> 앵커 해제 -> OnCharacterReady
--         (캐릭터 앵커는 부팅 중에도 Server.Main의 조기 앵커가 이미 했다. 데이터 준비 뒤 리스폰한 캐릭터는 앵커하지 않는다.)
--         (서버의 준비 판정은 isReady = 이 모듈의 내부 상태다. 속성 DataLoaded는 클라이언트 표시용이라 쓰기만 하고 읽지 않는다, SB-TR-03.)
--   퇴장: OnPlayerLeaving 훅 -> DataService.release(finalize 안에서 TestLog.capture) -> SecLog.summary(uid)
--         -> TestLog.flush -> SecLog.forget(uid)·Enforcement.forget(player)
--   캐릭터 파트는 CharacterAdded·DescendantAdded에서 충돌 그룹 Players(서로 통과, SB-SV-07)
-- 훅은 양보하지 않는다. 비동기 일(정책 조회 등)은 task.spawn으로 띄우고 준비 플래그를 둔다.

local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Core = script.Parent.Parent.Core
local Services = require(Core.Services)
local Log = require(Core.Log)

local PlayerService = {}
PlayerService.Name = "PlayerService"
PlayerService.Order = 5
PlayerService.COLLISION_GROUP = "Players"

-- 시험용 이음매(Edit 자체 점검만 쓴다): names, strings
PlayerService._deps = nil

local logger = Log.get("Player")

local S = nil -- 서비스 레지스트리
local states = {}
local began = false
local policies = setmetatable({}, { __mode = "k" })

local function dep(key, loader)
	local d = PlayerService._deps
	if d and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function names()
	return dep("names", function()
		return require(ReplicatedStorage.Shared.Names)
	end)
end

-- pcall로 감싸 호출하고 오류는 로그로 남긴다(한 단계가 실패해도 나머지 단계는 간다)
local function guarded(label, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		logger:error(label, { err = string.sub(tostring(err), 1, 200) })
	end
	return ok, err
end

-- 같은 서버의 다른 모듈(늦은 require). 없으면 nil. 불러오기 오류는 모듈 이름을 msg에 넣어 남겨서
-- Log의 (범주, msg) 5초 억제가 다른 모듈의 오류를 가리지 않게 한다.
local function late(folderName, moduleName)
	local server = script.Parent.Parent
	local folder = server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
		logger:error("module require failed " .. moduleName, { module = moduleName, err = string.sub(tostring(result), 1, 200) })
	end
	return nil
end

-- 충돌 그룹 -------------------------------------------------------------------------

-- Server.Main이 부팅 때 한 번 부른다: Players끼리 충돌하지 않고, 맵(Default)과는 계속 충돌한다.
function PlayerService.registerCollisionGroup()
	local ok, err = pcall(function()
		local group = PlayerService.COLLISION_GROUP
		if not PhysicsService:IsCollisionGroupRegistered(group) then
			PhysicsService:RegisterCollisionGroup(group)
		end
		PhysicsService:CollisionGroupSetCollidable(group, group, false)
	end)
	if not ok then
		logger:error("collision group failed", { err = string.sub(tostring(err), 1, 200) })
	end
	return ok
end

local function setGroup(instance)
	if instance:IsA("BasePart") then
		instance.CollisionGroup = PlayerService.COLLISION_GROUP
	end
end

local function assignCollisionGroup(character)
	local registered = false
	pcall(function()
		registered = PhysicsService:IsCollisionGroupRegistered(PlayerService.COLLISION_GROUP)
	end)
	if not registered then
		return
	end
	for _, instance in ipairs(character:GetDescendants()) do
		setGroup(instance)
	end
	character.DescendantAdded:Connect(setGroup)
end

-- 캐릭터 ----------------------------------------------------------------------------

function PlayerService.getParts(player)
	local character = player.Character
	if character == nil or character.Parent == nil then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
		return nil
	end
	return { character = character, humanoid = humanoid, root = root }
end

function PlayerService.isAlive(player)
	return PlayerService.getParts(player) ~= nil
end

function PlayerService.isReady(player)
	local st = states[player]
	return st ~= nil and st.ready == true and not st.left
end

-- 정책 조회 자리(PolicyService 결과 캐시, 준비 전 nil). 1주 차에는 조회하지 않는다(랜덤 상자 기능이 켜질 때).
function PlayerService.policy(player)
	return policies[player]
end

local function characterReady(st, character)
	local player = st.player
	if not st.ready or st.left or st.readyCharacters[character] then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 10)
	local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", 10)
	if humanoid == nil or root == nil then
		return
	end
	if player.Character ~= character or character.Parent == nil or st.left or st.readyCharacters[character] then
		return
	end
	st.readyCharacters[character] = true
	Services.runHook("OnCharacterReady", player, character, humanoid)
end

local function onCharacterAdded(st, character)
	assignCollisionGroup(character)
	if st.ready then
		task.spawn(characterReady, st, character)
	end
end

local function onCharacterRemoving(st, character)
	if st.readyCharacters[character] then
		st.readyCharacters[character] = nil
		Services.runHook("OnCharacterRemoving", st.player, character)
	end
end

-- 킥 --------------------------------------------------------------------------------

-- 문자열은 플레이어 언어로(Strings.resolveLang: 설정 Language 0이면 ko 로케일은 한국어). 사유는 밝히지 않는 일반 문구를 쓴다(SB-EF-05).
function PlayerService.kick(player, stringKey)
	local text = nil
	pcall(function()
		local Strings = dep("strings", function()
			return require(ReplicatedStorage.Shared.Strings)
		end)
		local override = nil
		local dataService = S and S.DataService
		if dataService then
			local data = dataService.getData(player)
			override = data and data.Settings and data.Settings.Language
		end
		text = Strings.get(stringKey, nil, Strings.resolveLang(player.LocaleId, override))
	end)
	if type(text) ~= "string" or text == "" then
		text = "Disconnected."
	end
	pcall(function()
		player:Kick(text)
	end)
end

-- 접속·퇴장 -----------------------------------------------------------------------------

local function runJoin(st)
	local player = st.player
	local dataService = S and S.DataService
	if dataService == nil then
		logger:error("DataService missing", { uid = player.UserId })
		PlayerService.kick(player, "kick.generic")
		return
	end
	local ok, loaded = pcall(dataService.loadAsync, player)
	if st.left or player.Parent ~= Players then
		return
	end
	if not ok then
		logger:error("loadAsync failed", { uid = player.UserId, err = string.sub(tostring(loaded), 1, 200) })
		PlayerService.kick(player, "kick.generic")
		return
	end
	if loaded ~= true then
		PlayerService.kick(player, "kick.generic")
		return
	end
	local data = dataService.getData(player)
	if type(data) ~= "table" then
		logger:error("no data after load", { uid = player.UserId })
		PlayerService.kick(player, "kick.generic")
		return
	end

	local metrics = late("Core", "SessionMetrics")
	if metrics then
		guarded("metrics begin failed", metrics.begin, player)
	end
	local Attr = names().Attr
	local stars = data.Rebirth and data.Rebirth.Stars
	player:SetAttribute(Attr.Rebirths, if type(stars) == "number" then stars else 0)

	Services.runHook("OnPlayerReady", player, data)
	if st.left then
		return
	end
	st.ready = true
	player:SetAttribute(Attr.DataLoaded, true)

	local character = player.Character
	if character then
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") and root.Anchored then
			root.Anchored = false -- 앵커 해제
		end
		task.spawn(characterReady, st, character)
	end
end

local function onPlayerAdded(player)
	if states[player] ~= nil or Services.isShuttingDown() or player.Parent ~= Players then
		return
	end
	local st = { player = player, ready = false, left = false, readyCharacters = {}, connections = {} }
	states[player] = st
	local Attr = names().Attr
	-- 새 상태는 늘 준비 전이다. 속성을 읽어 판정하지 않고 쓰기만 한다(SB-TR-03). 이미 false면 신호는 나가지 않는다.
	player:SetAttribute(Attr.DataLoaded, false)
	local testLog = late("Core", "TestLog")
	if testLog then
		guarded("testlog begin failed", testLog.begin, player)
	end
	st.connections[#st.connections + 1] = player.CharacterAdded:Connect(function(character)
		onCharacterAdded(st, character)
	end)
	st.connections[#st.connections + 1] = player.CharacterRemoving:Connect(function(character)
		onCharacterRemoving(st, character)
	end)
	if player.Character then
		onCharacterAdded(st, player.Character)
	end
	task.spawn(runJoin, st)
end

local function leave(player)
	local st = states[player]
	if st == nil or st.left then
		states[player] = nil
		return
	end
	st.left = true
	local uid = player.UserId
	if st.ready then
		Services.runHook("OnPlayerLeaving", player)
	end
	local dataService = S and S.DataService
	if dataService then
		guarded("release failed", dataService.release, player)
	end
	local testLog = late("Core", "TestLog")
	local secLog = late("Security", "SecLog")
	local enforcement = late("Security", "Enforcement")
	if testLog then
		guarded("testlog capture failed", testLog.capture, player) -- 이미 했으면 무시된다
	end
	if secLog then
		guarded("sec summary failed", secLog.summary, uid)
	end
	if testLog then
		guarded("testlog flush failed", testLog.flush, player)
	end
	if secLog then
		guarded("sec forget failed", secLog.forget, uid)
	end
	if enforcement then
		guarded("enforcement forget failed", enforcement.forget, player)
	end
	for _, connection in ipairs(st.connections) do
		connection:Disconnect()
	end
	states[player] = nil
end

-- 종료(Server.Main.onClose ⓑ)에서 플레이어마다 부른다: 채광 세션을 끝내고 프로필 세션을 푼다. 양보 없음.
-- 이후 PlayerRemoving이 와도 퇴장 절차를 다시 하지 않는다.
function PlayerService.shutdownPlayer(player)
	local st = states[player]
	if st ~= nil and st.left then
		return
	end
	if st ~= nil then
		st.left = true
	end
	local mining = S and S.MiningService
	if mining then
		guarded("stopMining failed", mining.stopMining, player, "Shutdown")
	end
	local dataService = S and S.DataService
	if dataService then
		guarded("release failed", dataService.release, player)
	end
	local testLog = late("Core", "TestLog")
	if testLog then
		guarded("testlog capture failed", testLog.capture, player)
	end
end

-- 부팅 끝에 Server.Main이 부른다. 이미 들어온 플레이어와 이미 있는 Character에도 같은 접속 절차를 task.spawn으로 한다.
function PlayerService.begin()
	if began then
		return
	end
	began = true
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(leave)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(onPlayerAdded, player)
	end
end

function PlayerService.Init(registry)
	S = registry
end

return PlayerService
