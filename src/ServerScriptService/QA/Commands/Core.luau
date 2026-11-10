--!nonstrict
-- ServerScriptService.QA.Commands.Core  [T04]  (Studio 전용)
-- QA 명령 모듈 틀: { [cmd] = fn(player, args) } 와 선택 state(player): table. QABootstrap이 폴더를 훑어 합친다.
-- player는 허용 검사를 통과한 "대상 플레이어"다. 명령 인자의 userId는 대상 선택에 쓰지 않는다(testLogDump의 조회 대상일 뿐).
-- 이 모듈의 명령: ping, killPlayer, respawn, unequip, advanceTime, teleport, testLogDump  (+ state는 브리지가 합성)
-- 데이터를 바꾸는 명령은 없다. teleport·respawn은 MovementService가 없으면 Unavailable.

local Players = game:GetService("Players")

local Server = script.Parent.Parent.Parent:FindFirstChild("Server")

local Core = {}

-- 밴드 -> 존 1 안내 마커 키(ZoneService.getMarker). 마커 값은 T05 ZoneData에 있다.
local BAND_MARKERS = { Entrance = "TutorialNode", Mid = "GuideMid", Deep = "GuideDeep" }
local TELEPORT_LIFT = 3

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

local function unavailable()
	return { ok = false, code = "Unavailable" }
end

local function parts(player)
	local playerService = late("Services", "PlayerService")
	return playerService and playerService.getParts(player) or nil
end

function Core.ping(player, args)
	local mode = nil
	local dataService = late("Services", "DataService")
	if dataService and type(dataService.getMode) == "function" then
		local ok, result = pcall(dataService.getMode)
		if ok then
			mode = result
		end
	end
	local names = {}
	local services = late("Core", "Services")
	if services then
		for _, entry in ipairs(services.status()) do
			names[#names + 1] = entry.name
		end
	end
	return { ok = true, time = os.clock(), dataMode = mode, services = names }
end

function Core.killPlayer(player, args)
	local p = parts(player)
	if p == nil then
		return { ok = false, code = "NoCharacter" }
	end
	p.humanoid.Health = 0
	return { ok = true }
end

function Core.unequip(player, args)
	local p = parts(player)
	if p == nil then
		return { ok = false, code = "NoCharacter" }
	end
	p.humanoid:UnequipTools()
	return { ok = true }
end

-- 사망 지점 부활 같은 리스폰 흐름은 MovementService가 한다. 그 서비스가 없으면 시험할 것이 없다.
function Core.respawn(player, args)
	if late("Services", "MovementService") == nil then
		return unavailable()
	end
	player:LoadCharacter()
	return { ok = true }
end

function Core.advanceTime(player, args)
	local seconds = args.seconds
	if type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 or seconds > 3600 then
		return { ok = false, code = "BadArgs" }
	end
	local clock = late("Core", "Clock")
	if clock == nil then
		return unavailable()
	end
	clock.qaAdvance(seconds)
	return { ok = true, offset = clock.offset() }
end

local function positionFrom(value)
	if type(value) ~= "table" then
		return nil
	end
	local x, y, z = value.x or value[1], value.y or value[2], value.z or value[3]
	if type(x) == "number" and type(y) == "number" and type(z) == "number" then
		return Vector3.new(x, y, z)
	end
	return nil
end

-- teleport({ band = "Entrance" | "Mid" | "Deep" }) 또는 teleport({ pos = { x, y, z } }). MovementService.teleport(MovementGuard 경유)로만 옮긴다.
function Core.teleport(player, args)
	local movement = late("Services", "MovementService")
	if movement == nil or type(movement.teleport) ~= "function" then
		return unavailable()
	end
	local position = positionFrom(args.pos or args.position)
	if position == nil and type(args.band) == "string" then
		local key = BAND_MARKERS[args.band]
		local zone = late("Services", "ZoneService")
		if key == nil then
			return { ok = false, code = "BadArgs" }
		end
		if zone == nil then
			return unavailable()
		end
		position = zone.getMarker(1, key)
		if position == nil then
			return { ok = false, code = "NoMarker" }
		end
	end
	if position == nil then
		return { ok = false, code = "BadArgs" }
	end
	movement.teleport(player, CFrame.new(position + Vector3.new(0, TELEPORT_LIFT, 0)))
	return { ok = true }
end

-- testLogDump({ userId = n }): 그 uid의 기록. userId가 없으면 전체(모든 세션 + 서버 기록).
function Core.testLogDump(player, args)
	local testLog = late("Core", "TestLog")
	if testLog == nil then
		return unavailable()
	end
	local uid = if type(args.userId) == "number" then args.userId else nil
	return { ok = true, dump = testLog.dump(uid) }
end

-- state 스냅샷에서 T04가 채우는 부분(server, sessionMetrics, testLog, profile.mode·active). 나머지는 도메인 모듈이 채운다.
function Core.state(player, args)
	local out = {}
	local server = { players = #Players:GetPlayers() }
	local log = late("Core", "Log")
	if log then
		server.dtP95 = log.dtP95()
	end
	local clock = late("Core", "Clock")
	if clock then
		server.clockOffset = clock.offset()
	end
	out.server = server

	local metrics = late("Core", "SessionMetrics")
	if metrics then
		out.sessionMetrics = metrics.peek(player)
	end
	local testLog = late("Core", "TestLog")
	if testLog then
		out.testLog = testLog.summaryOf(player)
	end
	local dataService = late("Services", "DataService")
	if dataService then
		local profile = {}
		if type(dataService.getMode) == "function" then
			profile.mode = dataService.getMode()
		end
		if type(dataService.isReady) == "function" then
			profile.active = dataService.isReady(player)
		end
		out.profile = profile
	end
	return out
end

return Core
