--!nonstrict
-- ServerScriptService.Server.Main  (Script)  [T04]
-- 서버 시작점. 부팅 순서와 종료 순서는 계획 4.10을 따른다.
-- 종료 ⓐ~ⓔ: 아래 첫 문장이다. 다른 모듈(특히 ProfileStore를 부르는 DataService)을 require하기 전에 걸어야 ProfileStore가
-- 거는 BindToClose보다 먼저 불린다. 안의 코드는 모두 늦게 require하고 단계마다 pcall로 격리해, 어떤 단계가 실패해도 종료·저장을 막지 않는다.
game:BindToClose(function()
	local Server = script.Parent
	local Players = game:GetService("Players")

	local function load(path)
		local ok, module = pcall(require, path)
		return if ok then module else nil
	end
	local Services = load(Server.Core.Services)
	local Log = load(Server.Core.Log)
	local TestLog = load(Server.Core.TestLog)
	local PlayerService = load(Server.Services.PlayerService)
	local SecLog = if Server.Security:FindFirstChild("SecLog") then load(Server.Security.SecLog) else nil

	-- ⓐ 종료 중 표시(양보 없음). 이후 DataService.getData는 nil이다. finalize와 Enforcement의 기록 읽기는 getProfile이라 영향 없다.
	if Services then
		pcall(Services.setShuttingDown)
	end
	-- ⓑ 모든 플레이어: 채광 세션 종료 + DataService.release(= finalize -> EndSession). 여기까지 양보 없이 끝내므로
	--    ProfileStore의 종료 저장이 Enforcement.persist·SessionMetrics.finish·TestLog.capture 기록을 담는다.
	if PlayerService then
		for _, player in ipairs(Players:GetPlayers()) do
			pcall(PlayerService.shutdownPlayer, player)
		end
	end
	-- ⓒ OnShutdown 훅(내림차순, 양보 금지)
	if Services then
		pcall(Services.runHook, "OnShutdown")
	end
	-- ⓓ 마지막 요약 줄, TestLog 쓰기를 task.spawn으로 병렬 시작(프로필 저장을 기다리지 않는다)
	if Log then
		pcall(Log.summary, true)
	end
	if SecLog then
		pcall(SecLog.summary)
	end
	if TestLog then
		for _, player in ipairs(Players:GetPlayers()) do
			pcall(TestLog.flush, player)
		end
		pcall(TestLog.flushServer, "close")
	end
	-- ⓔ TestLog 쓰기를 최대 SHUTDOWN_WAIT_SECONDS까지 기다린다(ProfileStore의 BindToClose도 자기 저장을 기다린다).
	--    실패·시간 초과는 종료에 영향이 없다.
	if TestLog then
		local wait = 25
		local dataModule = Server.Tables:FindFirstChild("Data")
		local data = if dataModule then load(dataModule) else nil
		if data and type(data.SHUTDOWN_WAIT_SECONDS) == "number" then
			wait = data.SHUTDOWN_WAIT_SECONDS
		end
		pcall(TestLog.waitIdle, wait)
	end
end)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Server = script.Parent
local Core = Server.Core

local Names = require(ReplicatedStorage.Shared.Names)
local ServerNames = require(Core.ServerNames)
local Log = require(Core.Log)
local Services = require(Core.Services)
local PlayerService = require(Server.Services.PlayerService)

local logger = Log.get("Boot")

-- ② 조기 앵커: 부팅이 길어져도 아직 준비되지 않은(PlayerService.isReady가 false인) 플레이어의 캐릭터는 곧바로 HRP를 고정한다(R14).
-- 데이터 준비 뒤 리스폰한 캐릭터는 앵커하지 않고 DataLoaded도 건드리지 않는다. 앵커 해제는 PlayerService가 한다.
-- 준비 여부는 PlayerService가 가진 서버 상태로 본다. 플레이어 속성 DataLoaded는 쓰기만 하고 읽지 않는다(SB-TR-03, RT-45).
local DATA_LOADED = Names.Attr.DataLoaded
local seen = setmetatable({}, { __mode = "k" }) -- 나간 플레이어 객체를 붙잡지 않는다(PlayerRemoving에서도 지운다)

local function anchorWhileLoading(player, character)
	if PlayerService.isReady(player) then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart") or character:WaitForChild("HumanoidRootPart", 5)
	if root and root:IsA("BasePart") and not PlayerService.isReady(player) then
		root.Anchored = true
	end
end

local function earlyAnchor(player)
	if seen[player] then
		return
	end
	seen[player] = true
	if not PlayerService.isReady(player) then
		player:SetAttribute(DATA_LOADED, false)
	end
	player.CharacterAdded:Connect(function(character)
		task.spawn(anchorWhileLoading, player, character)
	end)
	if player.Character then
		task.spawn(anchorWhileLoading, player, player.Character)
	end
end

Players.PlayerAdded:Connect(earlyAnchor)
Players.PlayerRemoving:Connect(function(player)
	seen[player] = nil
end)
for _, player in ipairs(Players:GetPlayers()) do
	earlyAnchor(player)
end

-- 실패해도 다음 단계로 간다(로그만 남긴다). 설정 검사만 예외로 실패하면 서버를 시작하지 않는다.
-- 단계 이름을 msg에 넣어서 Log의 (범주, msg) 5초 억제가 다른 단계의 오류를 가리지 않게 한다.
local function step(name, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		logger:error("boot step failed " .. name, { step = name, err = string.sub(tostring(err), 1, 200) })
	end
	return ok
end

-- ③ 설정 검사. assertValid는 오류를 던지고, 그러면 이 스크립트가 여기서 멈춘다(플레이어는 앵커된 채 남는다).
local Config = require(ReplicatedStorage.Shared.Config)
local ConfigCheck = require(Core.ConfigCheck)
local ProfileTemplate = require(Server.Data.ProfileTemplate)
ConfigCheck.assertValid(Config, ProfileTemplate.get())
local SecurityConfig = require(Server.Security.SecurityConfig)
SecurityConfig.assertValid()

local DataService = require(Server.Services.DataService)
local Enforcement = require(Server.Security.Enforcement)
local RemoteGuard = require(Server.Security.RemoteGuard)
local Remotes = require(Server.Net.Remotes)
local BootCheck = require(Core.BootCheck)
local TestLog = require(Core.TestLog)
local MapRoots = require(Core.MapRoots)

step("Enforcement.init", function()
	Enforcement.init({
		-- 종료 중(getData = nil)에도 동작하도록 getProfile로 읽는다
		getRecord = function(player)
			local profile = DataService.getProfile(player)
			return profile and profile.Data and profile.Data.Security or nil
		end,
	})
end)
step("RemoteGuard.init", function()
	RemoteGuard.init({ report = Enforcement.signal, hasProfile = DataService.isReady })
end)
step("Remotes.init", Remotes.init)
step("PlayArea.init", function()
	require(Server.Security.PlayArea).init(ServerStorage.ZoneData)
end)
step("MovementGuard.init", function()
	require(Server.Security.MovementGuard).init(MapRoots.get())
end)
step("CollisionGroup", PlayerService.registerCollisionGroup)

-- Studio 전용: 속성 QA_BOOT_DELAY(초)가 있으면 서비스 시작 전에 그만큼 기다린다(접속 순서 시험용). 라이브에서는 읽지 않는다.
if RunService:IsStudio() then
	local delay = ServerStorage:GetAttribute(ServerNames.Attr.QA_BOOT_DELAY)
	if type(delay) == "number" and delay > 0 then
		logger:info("boot delay", { seconds = delay })
		task.wait(math.min(delay, 60))
	end
end

step("Services.discover", Services.discover, Server.Services)
step("Services.initAll", Services.initAll)
step("Services.startAll", Services.startAll)

local bootResult = nil
step("BootCheck.run", function()
	bootResult = BootCheck.run()
end)

-- 한 프레임 양보한 뒤 QA 폴더·브리지 존재로 qa=를 정하고(라이브에서는 QA 스크립트가 이미 스스로 지웠다) 부팅 줄을 한 번만 낸다.
task.wait()
step("Log.boot", function()
	local okData, Data = pcall(require, Server.Tables.Data)
	Data = if okData then Data else {}
	local okMode, mode = pcall(DataService.getMode)
	Log.boot({
		mode = if okMode then mode else nil,
		env = Data.ENV,
		round = Data.ROUND,
		enforce = SecurityConfig.Enforce.MODE,
		qa = if BootCheck.isQaPresent() then "present" else "absent",
		testlog = if TestLog.isEnabled() then "on" else "off",
		ver = game.PlaceVersion,
	})
end)

-- 이미 들어온 플레이어와 캐릭터에도 같은 접속 절차를 한다
step("PlayerService.begin", PlayerService.begin)

-- 주기 작업: RemoteGuard.audit(부팅 5초 뒤·5분마다), 요약 줄(60초마다), TestLog 서버 요약(5분마다)
local function every(seconds, name, fn)
	task.spawn(function()
		while true do
			task.wait(seconds)
			if Services.isShuttingDown() then
				return
			end
			step(name, fn)
		end
	end)
end

local function auditRemotes()
	RemoteGuard.audit(Remotes.registered(), RunService:IsStudio())
end

local function summaries()
	Log.summary()
	require(Server.Security.SecLog).summary()
end

task.delay(5, function()
	if not Services.isShuttingDown() then
		step("audit", auditRemotes)
	end
end)
every(300, "audit", auditRemotes)
every(60, "summary", summaries)
every(300, "testlog", function()
	TestLog.flushServer("periodic")
end)

logger:info("boot complete", { bootCheckOk = bootResult ~= nil and bootResult.ok })
