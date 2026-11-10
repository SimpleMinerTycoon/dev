--!nonstrict
-- ServerScriptService.QA.QABootstrap  [T04]  (Script, Studio 전용)
-- QA 브리지(계획 4.9). 입구는 ServerStorage.DebugBridge(BindableFunction) 하나이고 리모트는 없다(SB-QA-01).
-- 이중 잠금(SB-QA-02): Studio여야 하고, 허용 기준은 호출자가 아니라 "대상 플레이어"다(BindableFunction에는 호출자 Player가 없다).
--   args.target(대상 UserId)이 있으면 그 플레이어(서버에 없으면 Denied), 없으면 첫 플레이어.
--   대상의 UserId <= 0(Studio '클라이언트 및 서버' 테스트 계정)이거나 QAOwners에 있을 때만 실행하고, 아니면 { ok = false, code = "Denied" }.
--   없는 명령은 Unknown, 명령이 오류를 내면 Error. 명령 인자의 userId는 대상 선택에 쓰지 않는다.
-- 라이브이거나 QA_FORCE_LIVE면 QA 폴더를 지우고 끝난다(SB-QA-03). 명령 모듈은 QA.Commands 폴더를 훑어 합친다.
-- 속성 우편함(대체 입구): execute_luau(Server)에서 BindableFunction을 못 부를 때 ServerStorage 속성 QA_Cmd(JSON)를 쓰면
--   같은 검사를 거쳐 실행하고 결과를 QA_Result(JSON)에 쓴다. JSON 변환만 HttpService를 쓴다(QA/ 안은 정적 규칙 예외, 4.10).

local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

-- (1) 라이브이거나 QA_FORCE_LIVE면 QA 폴더 전체를 지우고 끝낸다. 라이브에서는 다른 모듈 없이도 지워져야 해서 이름을 글자로 둔다.
if not RunService:IsStudio() or ServerStorage:GetAttribute("QA_FORCE_LIVE") == true then
	script.Parent:Destroy()
	return
end

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")

local Owners = require(script.Parent.QAOwners) -- UserId 목록(서버 전용). 값을 문서·로그에 적지 않는다
local ServerNames = require(script.Parent.Parent.Server.Core.ServerNames)

-- 바이트 수로 자르되 한글(UTF-8 여러 바이트)이 반으로 잘리지 않게 한다. 결과 문자열은 MCP로 돌아가므로 깨지면 안 된다(규칙 (9)(e)).
local function safeCut(text, maxBytes)
	if #text <= maxBytes then
		return text
	end
	local cut = maxBytes
	for _ = 1, 3 do
		local byte = string.byte(text, cut + 1)
		if byte ~= nil and byte >= 0x80 and byte < 0xC0 then
			cut -= 1
		end
	end
	return string.sub(text, 1, cut)
end

-- (2) 명령 모듈 자동 발견: 이름순으로 훑고, state(player)는 따로 모은다
local commands = {}
local stateProviders = {}

local function discover()
	local children = script.Parent.Commands:GetChildren()
	table.sort(children, function(a, b)
		return a.Name < b.Name
	end)
	for _, child in ipairs(children) do
		if child:IsA("ModuleScript") then
			local ok, module = pcall(require, child)
			if not ok or type(module) ~= "table" then
				warn("[QA] 명령 모듈을 불러오지 못했다: " .. child.Name .. " " .. tostring(module))
			else
				for key, fn in pairs(module) do
					if type(fn) == "function" and key ~= "state" and string.sub(key, 1, 1) ~= "_" then
						if commands[key] ~= nil then
							warn("[QA] 명령 이름이 겹친다: " .. key)
						else
							commands[key] = fn
						end
					end
				end
				if type(module.state) == "function" then
					stateProviders[#stateProviders + 1] = module.state
				end
			end
		end
	end
end
discover()

-- (3) 대상 플레이어 기준 허용 검사
local function isOwner(userId)
	if Owners[userId] == true then
		return true
	end
	for _, id in ipairs(Owners) do
		if id == userId then
			return true
		end
	end
	return false
end

local function allowed(target)
	if target == nil then
		return false
	end
	local userId = target.UserId
	return userId <= 0 or isOwner(userId)
end

local function deepMerge(dst, src)
	for key, value in pairs(src) do
		if type(value) == "table" and type(dst[key]) == "table" then
			deepMerge(dst[key], value)
		else
			dst[key] = value
		end
	end
end

local function handle(cmd, args)
	if type(cmd) ~= "string" then
		return { ok = false, code = "Unknown" }
	end
	if type(args) ~= "table" then
		args = {}
	end
	local target = nil
	if args.target ~= nil then
		if type(args.target) == "number" then
			target = Players:GetPlayerByUserId(args.target)
		end
	else
		target = Players:GetPlayers()[1]
	end
	if not allowed(target) then
		return { ok = false, code = "Denied" }
	end
	if cmd == "state" then
		local out = { ok = true }
		for _, provider in ipairs(stateProviders) do
			local ok, part = pcall(provider, target, args)
			if ok and type(part) == "table" then
				deepMerge(out, part)
			end
		end
		return out
	end
	local fn = commands[cmd]
	if fn == nil then
		return { ok = false, code = "Unknown" }
	end
	local ok, result = pcall(fn, target, args)
	if not ok then
		warn("[QA] " .. cmd .. " 오류: " .. tostring(result))
		return { ok = false, code = "Error", message = safeCut(tostring(result), 200) }
	end
	if type(result) ~= "table" then
		return { ok = true, value = result }
	end
	return result
end

-- (4) 브리지: ServerStorage.DebugBridge
local old = ServerStorage:FindFirstChild(ServerNames.Qa.Bridge)
if old then
	old:Destroy()
end
local bridge = Instance.new("BindableFunction")
bridge.Name = ServerNames.Qa.Bridge
bridge.OnInvoke = handle
bridge.Parent = ServerStorage

-- (5) 속성 우편함: JSON으로 바꿀 수 있는 값으로 정리한다(Vector3·Instance·희소 배열 등)
local function plain(value, depth)
	local kind = typeof(value)
	if kind == "number" then
		if value ~= value or math.abs(value) == math.huge then
			return tostring(value)
		end
		return value
	elseif kind == "string" or kind == "boolean" then
		return value
	elseif kind == "Vector3" then
		return { x = value.X, y = value.Y, z = value.Z }
	elseif kind == "CFrame" then
		local p = value.Position
		return { x = p.X, y = p.Y, z = p.Z }
	elseif kind == "Instance" then
		return if value:IsA("Player") then "Player" else value:GetFullName()
	elseif kind == "table" then
		if depth > 8 then
			return nil
		end
		local count, maxIndex, isArray = 0, 0, true
		for key in pairs(value) do
			count += 1
			if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then
				isArray = false
			elseif key > maxIndex then
				maxIndex = key
			end
		end
		local out = {}
		if isArray and maxIndex == count then
			for i = 1, count do
				out[i] = plain(value[i], depth + 1)
			end
		else
			for key, item in pairs(value) do
				out[tostring(key)] = plain(item, depth + 1)
			end
		end
		return out
	end
	return nil
end

ServerStorage:GetAttributeChangedSignal(ServerNames.Attr.QA_Cmd):Connect(function()
	local raw = ServerStorage:GetAttribute(ServerNames.Attr.QA_Cmd)
	if type(raw) ~= "string" or raw == "" then
		return
	end
	local ok, request = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	local reply
	local id = nil
	if ok and type(request) == "table" then
		id = request.id
		reply = handle(request.cmd, request.args)
	else
		reply = { ok = false, code = "BadRequest" }
	end
	ServerStorage:SetAttribute(ServerNames.Attr.QA_Cmd, nil)
	local encoded, json = pcall(function()
		return HttpService:JSONEncode({ id = id, result = plain(reply, 0) })
	end)
	ServerStorage:SetAttribute(
		ServerNames.Attr.QA_Result,
		if encoded then json else '{"result":{"ok":false,"code":"Error"}}'
	)
end)
