--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Core.NetClient  [T04]
-- 클라이언트 쪽 리모트 입구(계획 4.4). 서버 Net.Remotes와 파일을 나눈다(SB-SV-02). 이름은 모두 Shared.Names.Remote에서 읽는다.
--   waitReady()          ReplicatedStorage.Remotes와 리모트 11개가 복제될 때까지 기다리고, S2C 6개의 OnClientEvent를 미리 연결한다.
--   fire(name, ...)      C2S RemoteEvent 보내기. 정직한 클라이언트는 최신 의도 하나만 보낸다(전송 큐 없음).
--   invoke(name, ...)    C2S RemoteFunction. 3초(Config.Play.Ui.buyTimeoutSeconds) 안에 답이 없거나 오류면 { ok = false, code = "ServerError", timedOut = true }.
--   on(name, fn)         S2C 이벤트 받기. RBXScriptConnection을 돌려준다(BindableEvent 기반).
--   startDispatch()      Client.Main이 컨트롤러 Start 뒤에 부른다. 그 전에 온 Notify·SellResult·MineState만 순서대로 버퍼(최대 64개,
--                        넘치면 오래된 것부터 버림)하고, MineHit·NodeBroken·OreGained는 버린다(로딩이 길 때 남의 연출이 몰아서 재생되지 않게).
-- 서버로 보내는 값은 이름 붙은 스칼라 인자뿐이다(테이블·Instance 금지).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local NetClient = {}

-- 시험용 이음매(Edit 자체 점검만 쓴다): names, remotesFolder, timeout
NetClient._deps = nil

local FOLDER_NAME = "Remotes"
local BUFFER_MAX = 64
local FALLBACK_TIMEOUT = 3
local WAIT_FOLDER_SECONDS = 30
local WAIT_REMOTE_SECONDS = 10

-- 서버 -> 클라이언트 6개(계획 4.1)와 시작 전에 버퍼하는 3개. 이름은 Names.Remote의 키.
local S2C_KEYS = { "MineState", "MineHit", "NodeBroken", "OreGained", "SellResult", "Notify" }
local BUFFERED_KEYS = { "Notify", "SellResult", "MineState" }

local names = nil
local ready = false
local dispatching = false
local remotes = {} -- 이름 -> 리모트
local bindables = {} -- S2C 이름 -> BindableEvent
local buffered = {} -- 시작 전에 버퍼하는 이름 집합
local queue = {}

local function loadNames()
	if names ~= nil then
		return names
	end
	local d = NetClient._deps
	if d and d.names then
		names = d.names
		return names
	end
	local shared = ReplicatedStorage:WaitForChild("Shared", WAIT_FOLDER_SECONDS)
	local module = shared and shared:WaitForChild("Names", WAIT_FOLDER_SECONDS)
	if module == nil then
		warn("[SMT][Net] Shared.Names를 찾지 못했다")
		return nil
	end
	names = require(module)
	return names
end

local function setup()
	local Names = loadNames()
	if Names == nil then
		return false
	end
	if next(bindables) == nil then
		for _, key in ipairs(S2C_KEYS) do
			bindables[Names.Remote[key]] = Instance.new("BindableEvent")
		end
		for _, key in ipairs(BUFFERED_KEYS) do
			buffered[Names.Remote[key]] = true
		end
	end
	return true
end

-- OnClientEvent가 부르는 곳. 시작 전에는 버퍼 대상 3종만 순서대로 쌓고 나머지는 버린다.
local function receive(name, ...)
	local bindable = bindables[name]
	if bindable == nil then
		return
	end
	if dispatching then
		bindable:Fire(...)
		return
	end
	if buffered[name] then
		if #queue >= BUFFER_MAX then
			table.remove(queue, 1)
		end
		queue[#queue + 1] = { name = name, args = table.pack(...) }
	end
end
NetClient._receive = receive -- 시험용 이음매

function NetClient.waitReady()
	if ready then
		return true
	end
	if not setup() then
		return false
	end
	local d = NetClient._deps
	local folder = if d and d.remotesFolder then d.remotesFolder else ReplicatedStorage:WaitForChild(FOLDER_NAME, WAIT_FOLDER_SECONDS)
	if folder == nil then
		warn("[SMT][Net] Remotes 폴더를 찾지 못했다")
		return false
	end
	for _, name in pairs(names.Remote) do
		local remote = folder:FindFirstChild(name) or folder:WaitForChild(name, WAIT_REMOTE_SECONDS)
		if remote == nil then
			warn("[SMT][Net] 리모트가 없다: " .. name)
		else
			remotes[name] = remote
			if bindables[name] ~= nil then
				remote.OnClientEvent:Connect(function(...)
					receive(name, ...)
				end)
			end
		end
	end
	ready = true
	return true
end

function NetClient.fire(name, ...)
	local remote = remotes[name]
	if remote == nil or not remote:IsA("BaseRemoteEvent") then
		warn("[SMT][Net] fire 대상이 아니다: " .. tostring(name))
		return
	end
	remote:FireServer(...)
end

local function invokeTimeout()
	local d = NetClient._deps
	if d and type(d.timeout) == "number" then
		return d.timeout
	end
	local ok, value = pcall(function()
		local Config = require(ReplicatedStorage.Shared.Config)
		return Config.Play.Ui.buyTimeoutSeconds
	end)
	if ok and type(value) == "number" and value > 0 then
		return value
	end
	return FALLBACK_TIMEOUT
end

function NetClient.invoke(name, ...)
	local remote = remotes[name]
	if remote == nil or not remote:IsA("RemoteFunction") then
		warn("[SMT][Net] invoke 대상이 아니다: " .. tostring(name))
		return { ok = false, code = "ServerError", timedOut = false }
	end
	local args = table.pack(...)
	local thread = coroutine.running()
	local settled = false
	task.spawn(function()
		local result = table.pack(pcall(function()
			return remote:InvokeServer(table.unpack(args, 1, args.n))
		end))
		if settled then
			return -- 시간이 지난 뒤의 답은 버린다
		end
		settled = true
		task.spawn(thread, result)
	end)
	task.delay(invokeTimeout(), function()
		if settled then
			return
		end
		settled = true
		task.spawn(thread, nil)
	end)
	local result = coroutine.yield()
	if result == nil then
		return { ok = false, code = "ServerError", timedOut = true }
	end
	if not result[1] then
		return { ok = false, code = "ServerError", timedOut = false }
	end
	return result[2]
end

function NetClient.on(name, fn)
	if not setup() then
		error("NetClient.on: Names를 읽지 못했다")
	end
	local bindable = bindables[name]
	if bindable == nil then
		error("NetClient.on: 받을 수 있는 이벤트가 아니다 " .. tostring(name))
	end
	return bindable.Event:Connect(fn)
end

function NetClient.startDispatch()
	if dispatching then
		return
	end
	dispatching = true
	local pending = queue
	queue = {}
	for _, item in ipairs(pending) do
		local bindable = bindables[item.name]
		if bindable then
			bindable:Fire(table.unpack(item.args, 1, item.args.n))
		end
	end
end

return NetClient
