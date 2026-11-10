--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Main  (LocalScript)  [T04]
-- 클라이언트 시작점. Controllers 폴더를 자동 발견한다(비어 있어도 통과한다: 자식을 WaitForChild로 기다리지 않는다).
--   1) Platform.start(), Controllers 자동 발견
--   2) Early = true 컨트롤러(1주 차에는 LoadingController뿐)를 Order 순으로 바로 Init -> Start. 서버 부팅이 늦어도 로딩 화면이 먼저 뜬다.
--      이 시점에는 리모트가 아직 연결되지 않았으니 Early 컨트롤러는 NetClient.fire/invoke를 쓰지 않는다(on은 써도 된다)
--   3) NetClient.waitReady()  리모트 복제를 기다리고 S2C를 미리 연결한다(이벤트는 아직 컨트롤러에 전달하지 않는다).
--      DataLoaded 대기보다 앞이라 서버가 데이터 로드 뒤에 보내는 이벤트보다 먼저 연결된다(연결 전에 온 것은 엔진이 큐에 둔다)
--   4) 속성 DataLoaded가 true가 될 때까지 기다린 뒤 나머지 컨트롤러를 Order 순으로 Init -> Start
--   5) 모든 Start가 끝나면(최대 5초) NetClient.startDispatch(): 그 전에 온 Notify·SellResult·MineState가 순서대로 전달된다
-- 컨트롤러 틀: Name, Order, Early?, Init(), Start(). 오류는 한 컨트롤러에 가두고 Creator Hub 오류 보고서에 남도록 오류로 올린다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Client = script.Parent
local Core = Client.Core
local NetClient = require(Core.NetClient)

local DEFAULT_ORDER = 100
local START_WAIT_SECONDS = 5

local player = Players.LocalPlayer

local function report(message)
	task.spawn(error, "[SMT][Client] " .. message)
end

local function discover()
	local list = {}
	local folder = Client:FindFirstChild("Controllers")
	if folder == nil then
		return list
	end
	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("ModuleScript") then
			local ok, module = pcall(require, child)
			if ok and type(module) == "table" then
				list[#list + 1] = {
					name = if type(module.Name) == "string" then module.Name else child.Name,
					order = if type(module.Order) == "number" then module.Order else DEFAULT_ORDER,
					early = module.Early == true,
					module = module,
				}
			else
				report("컨트롤러를 불러오지 못했다 " .. child.Name .. " " .. tostring(module))
			end
		end
	end
	table.sort(list, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.name < b.name
	end)
	return list
end

local runningStarts = 0

-- Init을 모두 한 뒤 Start를 모두 띄운다. Start는 양보할 수 있으니 컨트롤러마다 따로 돌려 서로 막지 않는다.
local function runPhase(controllers)
	for _, controller in ipairs(controllers) do
		if type(controller.module.Init) == "function" then
			local ok, err = pcall(controller.module.Init)
			if not ok then
				controller.failed = true
				report(controller.name .. " Init 오류 " .. tostring(err))
			end
		end
	end
	for _, controller in ipairs(controllers) do
		if not controller.failed and type(controller.module.Start) == "function" then
			runningStarts += 1
			task.spawn(function()
				local ok, err = pcall(controller.module.Start)
				if not ok then
					report(controller.name .. " Start 오류 " .. tostring(err))
				end
				runningStarts -= 1
			end)
		end
	end
end

-- 입력 장치 판정을 UIState에 연결한다
local okPlatform, Platform = pcall(require, Core.Platform)
if okPlatform then
	Platform.start()
else
	report("Platform 오류 " .. tostring(Platform))
end

local controllers = discover()
local early, rest = {}, {}
for _, controller in ipairs(controllers) do
	table.insert(if controller.early then early else rest, controller)
end

runPhase(early)

-- 리모트가 복제되면 S2C를 연결한다. Early 컨트롤러는 위에서 이미 시작했으니 서버 부팅이 늦어도 로딩 화면은 먼저 뜬다.
NetClient.waitReady()

local okNames, Names = pcall(function()
	return require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Names"))
end)
if okNames then
	local attribute = Names.Attr.DataLoaded
	while player:GetAttribute(attribute) ~= true do
		player:GetAttributeChangedSignal(attribute):Wait()
	end
else
	report("Names 오류 " .. tostring(Names))
end

runPhase(rest)

local waited = 0
while runningStarts > 0 and waited < START_WAIT_SECONDS do
	waited += task.wait()
end

NetClient.startDispatch()
