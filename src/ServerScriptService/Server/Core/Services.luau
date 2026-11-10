--!nonstrict
-- ServerScriptService.Server.Core.Services  [T04]
-- 서비스 레지스트리(계획 4.4). Server.Services 폴더의 모듈을 자동으로 찾아 Order 순으로 Init·Start를 돌리고,
-- 플레이어 수명주기 훅(OnPlayerReady 등)을 한 곳에서 부른다.
--   서비스 틀: Name, Order, Init(S), Start(), OnPlayerReady(player, data), OnCharacterReady(player, character, humanoid),
--              OnCharacterRemoving(player, character), OnPlayerLeaving(player), OnShutdown()  (모두 선택)
--   Order 오름차순: Init, Start, OnPlayerReady, OnCharacterReady. 내림차순: OnCharacterRemoving, OnPlayerLeaving, OnShutdown.
--   훅은 pcall로 격리한다. 한 서비스가 오류를 내도 다음 서비스로 간다(Log.error).
--   훅은 양보하지 않는다. 훅을 코루틴으로 돌려 끝난 뒤에도 suspended이면 "hook yielded" 오류를 남긴다
--   (뒤 훅과 DataLoaded가 늦어지는 것을 잡는다).
--   Init·Start를 끝낸 서비스만 수명주기 훅을 받는다(Init이나 Start가 실패한 서비스는 건너뛴다).

local Log = require(script.Parent.Log)

local Services = {}

local DESCENDING = {
	OnCharacterRemoving = true,
	OnPlayerLeaving = true,
	OnShutdown = true,
}

local DEFAULT_ORDER = 100

local logger = Log.get("Services")

local registry = {} -- 이름 -> 모듈 (Init(S)에 넘기는 S)
local list = {} -- Order 오름차순 항목 { name, module, order, inited, started }
local shuttingDown = false

local function describeError(err)
	return string.sub(tostring(err), 1, 300)
end

-- 훅 하나를 코루틴으로 돌린다. 오류와 양보를 로그로 남기고 성공 여부를 돌려준다.
local function callHook(entry, hook, ...)
	local fn = entry.module[hook]
	if type(fn) ~= "function" then
		return true
	end
	local failed = false
	-- 서비스·훅 이름을 msg에 넣어서 (범주, msg) 5초 억제가 다른 서비스의 오류를 가리지 않게 한다
	local label = entry.name .. "." .. hook
	local co = coroutine.create(function(...)
		local ok, err = xpcall(fn, function(e)
			return debug.traceback(describeError(e), 2)
		end, ...)
		if not ok then
			failed = true
			logger:error("hook failed " .. label, { service = entry.name, hook = hook, err = err })
		end
	end)
	local resumed, resumeErr = coroutine.resume(co, ...)
	if not resumed then
		failed = true
		logger:error("hook failed " .. label, { service = entry.name, hook = hook, err = describeError(resumeErr) })
	elseif coroutine.status(co) == "suspended" then
		logger:error("hook yielded " .. label, { service = entry.name, hook = hook })
	end
	return not failed
end

local function ordered(descending, onlyStarted)
	local out = {}
	for _, entry in ipairs(list) do
		if not onlyStarted or entry.started then
			out[#out + 1] = entry
		end
	end
	if descending then
		local n = #out
		for i = 1, math.floor(n / 2) do
			out[i], out[n + 1 - i] = out[n + 1 - i], out[i]
		end
	end
	return out
end

-- 폴더 안 ModuleScript를 모두 서비스로 등록한다. 새 서비스는 모듈을 더하기만 하면 된다.
function Services.discover(folder)
	local children = folder:GetChildren()
	table.sort(children, function(a, b)
		return a.Name < b.Name
	end)
	local added = 0
	for _, child in ipairs(children) do
		if child:IsA("ModuleScript") then
			-- 모듈 이름을 msg에 넣는다(callHook와 같은 이유: (범주, msg) 5초 억제가 다른 서비스의 오류를 가리지 않게)
			local ok, mod = pcall(require, child)
			if not ok then
				logger:error("service require failed " .. child.Name, { module = child.Name, err = describeError(mod) })
			elseif type(mod) ~= "table" then
				logger:error("service is not a table " .. child.Name, { module = child.Name })
			else
				local name = if type(mod.Name) == "string" then mod.Name else child.Name
				if registry[name] ~= nil then
					logger:warn("duplicate service " .. name, { service = name })
				else
					local order = if type(mod.Order) == "number" then mod.Order else DEFAULT_ORDER
					registry[name] = mod
					list[#list + 1] = { name = name, module = mod, order = order, inited = false, started = false }
					added += 1
				end
			end
		end
	end
	table.sort(list, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.name < b.name
	end)
	return added
end

function Services.initAll()
	for _, entry in ipairs(ordered(false)) do
		entry.inited = callHook(entry, "Init", registry)
	end
end

function Services.startAll()
	for _, entry in ipairs(ordered(false)) do
		if entry.inited then
			entry.started = callHook(entry, "Start")
		end
	end
end

function Services.get(name)
	return registry[name]
end

-- 이름, Order, Init·Start 완료 여부(BootCheck가 표로 보여 준다)
function Services.status()
	local out = {}
	for i, entry in ipairs(list) do
		out[i] = { name = entry.name, order = entry.order, inited = entry.inited, started = entry.started }
	end
	return out
end

function Services.isShuttingDown()
	return shuttingDown
end

function Services.setShuttingDown()
	shuttingDown = true
end

-- PlayerService와 Main이 부른다. hook은 위 서비스 틀의 이름.
function Services.runHook(hook, ...)
	for _, entry in ipairs(ordered(DESCENDING[hook] == true, true)) do
		callHook(entry, hook, ...)
	end
end

return Services
