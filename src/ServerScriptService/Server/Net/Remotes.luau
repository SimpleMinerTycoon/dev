--!nonstrict
-- ServerScriptService.Server.Net.Remotes  [T04]
-- 리모트 생성·연결의 단일 경로(SB-RM-01, SB-RM-02). 서버는 이 모듈로만 ReplicatedStorage.Remotes를 만든다.
--   init()     RemoteDefs 표대로 만든다. C2S는 RemoteGuard.bindEvent/bindFunction으로만 연결한다(직접 연결하지 않는다).
--              S2C는 연결하지 않는다(허니팟 없음). 옛 Remotes 폴더(손으로 만든 것 포함)는 지우고 새로 만든다.
--   on(name, handler)  서비스가 Start에서 C2S 핸들러를 등록한다(이름당 1개). 검증·속도 제한·pcall은 RemoteGuard가 한다.
--   fire / fireNear / fireAll  S2C 보내기. 서버는 InvokeClient를 쓰지 않는다(SB-RM-06).
--   registered()  만든 리모트 집합({ [Instance] = true }). RemoteGuard.audit이 정의에 없는 리모트를 찾는 기준이다.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local RemoteDefs = require(script.Parent.RemoteDefs)

local Remotes = {}

-- 시험용 이음매(Edit 자체 점검만 쓴다): names, config, remoteGuard, securityConfig, parent
Remotes._deps = nil

local FOLDER_NAME = "Remotes"

local state = {
	folder = nil,
	defs = nil,
	instances = {}, -- 이름 -> 리모트
	handlers = {}, -- C2S 이름 -> 핸들러
	registered = {}, -- 인스턴스 -> true
}

local function dep(key, loader)
	local d = Remotes._deps
	if d and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

-- RemoteGuard.V.oneOf에 넘길 집합: 배열(조회 순서)과 집합 표기를 같이 둔다
local function makeSet(values)
	local set = {}
	for _, v in ipairs(values) do
		set[#set + 1] = v
		set[v] = true
	end
	return set
end

local function settingKeys(Config)
	local keys = {}
	local settings = Config and Config.Play and Config.Play.Settings
	if type(settings) == "table" and type(settings.keys) == "table" then
		for key in pairs(settings.keys) do
			keys[#keys + 1] = key
		end
	end
	table.sort(keys)
	return keys
end

local function buildValidators(V, Config, descriptors)
	local out = {}
	for i, descriptor in ipairs(descriptors) do
		local kind = descriptor[1]
		if kind == "int" then
			out[i] = V.int(descriptor[2], descriptor[3])
		elseif kind == "oneOf" then
			out[i] = V.oneOf(makeSet(descriptor[2]))
		elseif kind == "settingKey" then
			out[i] = V.oneOf(makeSet(settingKeys(Config)))
		else
			error("Remotes: 알 수 없는 인자 설명자 " .. tostring(kind))
		end
	end
	return out
end

local function dispatcher(name, isFunction)
	return function(player, ...)
		local handler = state.handlers[name]
		if handler == nil then
			if isFunction then
				return { ok = false, code = "ServerError" }
			end
			return nil
		end
		return handler(player, ...)
	end
end

function Remotes.init()
	if state.folder ~= nil then
		return
	end
	local Names = dep("names", function()
		return require(ReplicatedStorage.Shared.Names)
	end)
	local Config = dep("config", function()
		return require(ReplicatedStorage.Shared.Config)
	end)
	local RemoteGuard = dep("remoteGuard", function()
		return require(script.Parent.Parent.Security.RemoteGuard)
	end)
	local SecurityConfig = dep("securityConfig", function()
		return require(script.Parent.Parent.Security.SecurityConfig)
	end)
	local parent = dep("parent", function()
		return ReplicatedStorage
	end)

	local defs = RemoteDefs.build(Names)

	local old = parent:FindFirstChild(FOLDER_NAME)
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME

	for _, def in ipairs(defs.S2C) do
		local remote = Instance.new(def.class)
		remote.Name = def.name
		remote.Parent = folder
		state.instances[def.name] = remote
		state.registered[remote] = true
	end

	local rates = SecurityConfig and SecurityConfig.Rate and SecurityConfig.Rate.Remotes or {}
	for _, def in ipairs(defs.C2S) do
		local remote = Instance.new(def.class)
		remote.Name = def.name
		remote.Parent = folder
		state.instances[def.name] = remote
		state.registered[remote] = true
		local isFunction = def.class == "RemoteFunction"
		local spec = {
			args = buildValidators(RemoteGuard.V, Config, def.args),
			rate = rates[def.name],
			needsProfile = true,
			handler = dispatcher(def.name, isFunction),
		}
		if isFunction then
			RemoteGuard.bindFunction(remote, def.name, spec)
		else
			RemoteGuard.bindEvent(remote, def.name, spec)
		end
	end

	state.defs = defs
	state.folder = folder
	folder.Parent = parent -- 다 만든 뒤에 붙여서 클라이언트가 완성된 폴더만 보게 한다
end

function Remotes.on(name, handler)
	local def = state.defs and state.defs.byName[name]
	if def == nil or def.direction ~= "C2S" then
		error("Remotes.on: C2S 리모트가 아니다 " .. tostring(name))
	end
	if type(handler) ~= "function" then
		error("Remotes.on: 핸들러가 함수가 아니다 " .. tostring(name))
	end
	if state.handlers[name] ~= nil then
		error("Remotes.on: 이미 핸들러가 있다 " .. name)
	end
	state.handlers[name] = handler
end

local function s2c(name)
	local def = state.defs and state.defs.byName[name]
	if def == nil or def.direction ~= "S2C" then
		error("Remotes: S2C 리모트가 아니다 " .. tostring(name))
	end
	return state.instances[name]
end

function Remotes.fire(player, name, ...)
	local remote = s2c(name)
	if player.Parent ~= Players then
		return
	end
	remote:FireClient(player, ...)
end

function Remotes.fireNear(position, radius, name, ...)
	local remote = s2c(name)
	for _, player in ipairs(Players:GetPlayers()) do
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if root and (root.Position - position).Magnitude <= radius then
			remote:FireClient(player, ...)
		end
	end
end

function Remotes.fireAll(name, ...)
	s2c(name):FireAllClients(...)
end

function Remotes.registered()
	return table.clone(state.registered)
end

-- BootCheck가 읽는다: 만든 정의와 인스턴스(읽기 전용 사본)
function Remotes.snapshot()
	if state.defs == nil then
		return nil
	end
	local list = {}
	for name, remote in pairs(state.instances) do
		list[name] = remote.ClassName
	end
	return { folder = state.folder, classes = list, names = table.clone(state.defs.names) }
end

return Remotes
