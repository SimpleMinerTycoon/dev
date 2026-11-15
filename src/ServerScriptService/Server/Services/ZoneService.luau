--!nonstrict
-- ServerScriptService.Server.Services.ZoneService  [T12]  Order 45
-- 존 해금 판정, 서버가 아는 위치 표(상인·포탈·안내 마커), 플레이어 속성 MaxZone(계획 4.3·4.4, 결정 W3-14).
--   · 해금 판정은 프로필 Zones.MaxUnlocked만 본다. 속성 MaxZone은 쓰기만 하고 판정에 읽지 않는다(SB-TR-03).
--     PlayArea가 0.25초마다 이 판정을 부르므로(MovementGuard의 구역 검사) 오류를 던지지 않고, 프로필이 아직 없어도
--     존 1 이하는 늘 참이다. 로딩이 길어도 정직한 접속이 MOVE_ZONE 점수를 쌓지 않게 한다.
--   · 위치 표는 Start에서 한 번 읽어 값(Vector3)으로 복사해 두고 그 뒤 모델을 다시 읽지 않는다(Merchant·Portal 태그 모델의
--     피벗, ServerStorage.ZoneData.Zone<n>.Markers의 GuideMarker 파트). 표가 비면 getMerchantPosition은 nil이고 판매는 닫힌다.
--   · 서비스 안 시험용 이음매는 _ 접두사다(Edit 자체 점검만 쓴다): _deps, _build.
-- 훅은 양보하지 않는다.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Core = script.Parent.Parent.Core
local Log = require(Core.Log)
local ServerNames = require(Core.ServerNames)
local Names = require(ReplicatedStorage.Shared.Names)

local Attr = Names.Attr

local ZoneService = {}
ZoneService.Name = "ZoneService"
ZoneService.Order = 45

-- 시험용 이음매(Edit 자체 점검만 쓴다): playArea, world
ZoneService._deps = nil

local logger = Log.get("Zone")

local S = nil -- 서비스 레지스트리
local merchants = {} -- [zone] = Vector3  (상인이 있는 존)
local portals = {} -- [zone] = Vector3  (포탈이 가는 존)
local markers = {} -- [zone] = { [key] = Vector3 }
local lastMaxZone = setmetatable({}, { __mode = "k" }) -- [player] = 마지막으로 쓴 MaxZone 값

local function dep(key, loader)
	local d = ZoneService._deps
	if d and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function isNumber(x)
	return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- 프로필 ------------------------------------------------------------------------------

local function profileData(player)
	local ds = S and S.DataService
	if ds == nil or type(ds.getData) ~= "function" then
		return nil
	end
	local ok, data = pcall(ds.getData, player)
	if ok and type(data) == "table" then
		return data
	end
	return nil
end

local function maxUnlockedOf(data)
	local zones = data and data.Zones
	local value = zones and zones.MaxUnlocked
	if isNumber(value) then
		return value
	end
	return nil
end

-- 해금 판정. 오류를 던지지 않는다. 존 1 이하는 프로필이 없어도 참, 2 이상은 프로필의 Zones.MaxUnlocked가 같거나 클 때만 참.
function ZoneService.isUnlocked(player, zone)
	if not isNumber(zone) then
		return false
	end
	if zone <= 1 then
		return true
	end
	local ok, result = pcall(function()
		local max = maxUnlockedOf(profileData(player))
		return max ~= nil and max >= zone
	end)
	return ok and result == true
end

-- 위치 표 ----------------------------------------------------------------------------------

-- 원본(world)에서 위치 표 셋을 만든다. world = { merchants = { { zone, position, name } }, portals = { ... }, markers = { { zone, key, position, name } } }.
-- 같은 칸이 겹치면 name(전체 경로) 순서가 앞선 것이 이긴다. 순수 함수라 Edit에서 가짜 원본으로 시험한다.
local function byName(a, b)
	return tostring(a.name) < tostring(b.name)
end

local function buildTables(world)
	local m, p, k = {}, {}, {}
	local function sorted(list)
		local copy = table.clone(list or {})
		table.sort(copy, byName)
		return copy
	end
	for _, item in ipairs(sorted(world.merchants)) do
		if isNumber(item.zone) and typeof(item.position) == "Vector3" and m[item.zone] == nil then
			m[item.zone] = item.position
		end
	end
	for _, item in ipairs(sorted(world.portals)) do
		if isNumber(item.zone) and typeof(item.position) == "Vector3" and p[item.zone] == nil then
			p[item.zone] = item.position
		end
	end
	for _, item in ipairs(sorted(world.markers)) do
		if isNumber(item.zone) and type(item.key) == "string" and typeof(item.position) == "Vector3" then
			local row = k[item.zone]
			if row == nil then
				row = {}
				k[item.zone] = row
			end
			if row[item.key] == nil then
				row[item.key] = item.position
			end
		end
	end
	return m, p, k
end
ZoneService._build = buildTables

-- 맵에서 읽는다(읽기 전용). 모델·파트는 값만 복사하고 참조를 쥐지 않는다.
local function readWorld()
	local world = { merchants = {}, portals = {}, markers = {} }
	local function collect(tag, list)
		for _, model in ipairs(CollectionService:GetTagged(tag)) do
			local zone = model:GetAttribute(Attr.Zone)
			if isNumber(zone) then
				local ok, pivot = pcall(function()
					return model:GetPivot()
				end)
				if ok then
					list[#list + 1] = { zone = zone, position = pivot.Position, name = model:GetFullName() }
				end
			else
				logger:warn("zone attribute missing " .. tag, { tag = tag })
			end
		end
	end
	collect(Names.Tag.Merchant, world.merchants)
	collect(Names.Tag.Portal, world.portals)

	local zoneData = ServerStorage:FindFirstChild("ZoneData")
	if zoneData then
		for _, folder in ipairs(zoneData:GetChildren()) do
			local zoneNumber = tonumber(string.match(folder.Name, "^Zone(%d+)$"))
			local markerFolder = folder:FindFirstChild("Markers")
			if zoneNumber and markerFolder then
				for _, marker in ipairs(markerFolder:GetDescendants()) do
					if marker:IsA("BasePart") and CollectionService:HasTag(marker, ServerNames.Tag.GuideMarker) then
						local key = marker:GetAttribute(ServerNames.Attr.Key)
						if type(key) == "string" and key ~= "" then
							world.markers[#world.markers + 1] = {
								zone = zoneNumber,
								key = key,
								position = marker.Position,
								name = marker:GetFullName(),
							}
						end
					end
				end
			end
		end
	end
	return world
end
ZoneService._readWorld = readWorld

-- 상인이 있는 존(1주 차에는 1)의 상인 위치. 표가 비면 nil이고 판매는 닫힌다.
function ZoneService.getMerchantPosition(zone)
	return merchants[zone]
end

-- 마커 key의 위치(ZoneEntrance, TutorialNode, GuideMid, GuideDeep). 없으면 nil.
function ZoneService.getMarker(zone, key)
	local row = markers[zone]
	return row and row[key] or nil
end

-- zone = 포탈이 가는 존(포탈 모델의 속성 Zone. 포탈 2는 2). 없으면 nil.
function ZoneService.getPortalPosition(zone)
	return portals[zone]
end

-- 속성 MaxZone ----------------------------------------------------------------------------

-- 값이 바뀔 때만 쓴다(마지막으로 쓴 값을 이 서비스가 기억한다). 읽기는 하지 않는다.
local function publishMaxZone(player, data)
	local value = maxUnlockedOf(data) or 1
	if lastMaxZone[player] ~= value then
		lastMaxZone[player] = value
		player:SetAttribute(Attr.MaxZone, value)
	end
end

-- 서비스 틀 ------------------------------------------------------------------------------

function ZoneService.Init(registry)
	S = registry
end

function ZoneService.Start()
	local playArea = dep("playArea", function()
		return require(script.Parent.Parent.Security.PlayArea)
	end)
	playArea.setUnlockResolver(function(player, zone)
		return ZoneService.isUnlocked(player, zone)
	end)
	local world = dep("world", readWorld)
	merchants, portals, markers = buildTables(world)
	local nMarkers = 0
	for _, row in pairs(markers) do
		for _ in pairs(row) do
			nMarkers += 1
		end
	end
	logger:info("zone tables ready", { merchants = next(merchants) ~= nil and 1 or 0, portals = next(portals) ~= nil and 1 or 0, markers = nMarkers })
end

function ZoneService.OnPlayerReady(player, data)
	publishMaxZone(player, data)
end

function ZoneService.OnCharacterReady(player, character, humanoid)
	local data = profileData(player)
	if data ~= nil then
		publishMaxZone(player, data)
	end
end

function ZoneService.OnPlayerLeaving(player)
	lastMaxZone[player] = nil
end

return ZoneService
