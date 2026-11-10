--!nonstrict
-- PlayArea · 구역 볼륨 판정 (서버 전용, 계획 4.2·4.4 '보안', 기준서 SB-MV-05·SB-SV-09)
--
-- 볼륨은 ServerStorage.ZoneData 아래에 있다(월드에 두지 않는다). 서버가 부팅 때 박스의 CFrame 과 Size 를 읽어 두고
-- 수학으로 포함 여부를 판정한다(복제되지 않으므로 정확한 경계가 클라이언트에 보이지 않는다).
--   태그 PlayArea  박스 파트, 속성 Zone(number)            -> zoneAt(pos)
--   태그 BandZone  박스 파트, 속성 Zone, Band(string)       -> bandAt(pos)
--   태그 PlaceZone 박스 파트, 속성 Zone, Place(string)      -> placeAt(pos)
-- 태그와 속성 이름은 상수에서 읽는다: 서버 전용(볼륨 태그, Place 속성)은 Server.Core.ServerNames, 공용(ZoneArrival 태그, Zone·Band 속성)은
-- Shared.Names. 두 모듈을 읽지 못할 때(Edit 점검용 복제본)만 같은 글자의 폴백을 쓴다.
-- 존 번호 0은 2주 차 중앙 광장(집 부지 포함) 예약이다. 1주 차에는 존 0 볼륨이 없고 isUnlocked(player, 0)은 늘 참이다.
-- 볼륨이 하나도 없으면 hasVolumes(nil)이 거짓이고, MovementGuard 는 구역 검사를 끈다(오탐 방지).
-- 해금 판정은 ZoneService(T12)가 setUnlockResolver 로 넣는다. 넣기 전에는 존 1만 열려 있다.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- 이름 상수를 읽는다. 읽지 못하면(모듈이 없을 때만) 오른쪽 폴백 글자를 쓴다. 값은 같아서 동작이 같다.
local function nameOf(read: () -> any, fallback: string): string
	local ok, v = pcall(read)
	if ok and type(v) == "string" and #v > 0 then
		return v
	end
	return fallback
end
local function serverNames(): any
	return require(script.Parent.Parent.Core.ServerNames)
end
local function sharedNames(): any
	return require(ReplicatedStorage.Shared.Names)
end

local TAG_AREA = nameOf(function()
	return serverNames().Tag.PlayArea
end, "PlayArea")
local TAG_BAND = nameOf(function()
	return serverNames().Tag.BandZone
end, "BandZone")
local TAG_PLACE = nameOf(function()
	return serverNames().Tag.PlaceZone
end, "PlaceZone")
local TAG_SPAWN = nameOf(function()
	return sharedNames().Tag.ZoneArrival
end, "ZoneArrival")
local ATTR_ZONE = nameOf(function()
	return sharedNames().Attr.Zone
end, "Zone")
local ATTR_BAND = nameOf(function()
	return sharedNames().Attr.Band
end, "Band")
local ATTR_PLACE = nameOf(function()
	return serverNames().Attr.Place
end, "Place")

local SPAWN_LIFT = 3 -- 스폰 파트 윗면에서 이만큼 위가 서 있는 위치

local PlayArea = {}

local areas: { any } = {}
local bands: { any } = {}
local places: { any } = {}
local unlockResolver: ((any, number) -> boolean)? = nil

local function isFiniteVec(v: Vector3): boolean
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z and math.abs(v.X) ~= math.huge and math.abs(v.Y) ~= math.huge and math.abs(v.Z) ~= math.huge
end

local function boxOf(part: BasePart)
	return {
		inverse = part.CFrame:Inverse(),
		half = part.Size * 0.5,
		center = part.Position,
		name = part.Name,
	}
end

local function contains(volume: any, pos: Vector3): boolean
	local p = volume.inverse * pos
	local h = volume.half
	return math.abs(p.X) <= h.X and math.abs(p.Y) <= h.Y and math.abs(p.Z) <= h.Z
end

local function byZoneThenName(a: any, b: any): boolean
	if a.zone ~= b.zone then
		return a.zone < b.zone
	end
	return a.name < b.name
end

-- 부팅 때 한 번: ServerStorage.ZoneData 를 읽어 볼륨을 모은다. 다시 부르면 처음부터 다시 모은다.
function PlayArea.init(zoneDataRoot: Instance)
	areas, bands, places = {}, {}, {}
	for _, inst in zoneDataRoot:GetDescendants() do
		if inst:IsA("BasePart") then
			local isArea = CollectionService:HasTag(inst, TAG_AREA)
			local isBand = CollectionService:HasTag(inst, TAG_BAND)
			local isPlace = CollectionService:HasTag(inst, TAG_PLACE)
			if isArea or isBand or isPlace then
				local zone = inst:GetAttribute(ATTR_ZONE)
				if type(zone) ~= "number" or zone ~= zone or zone < 0 or zone % 1 ~= 0 then
					warn("[SEC] zone volume without a valid zone number: " .. inst.Name)
				else
					local volume = boxOf(inst)
					volume.zone = zone
					if isArea then
						table.insert(areas, volume)
					end
					if isBand then
						local band = inst:GetAttribute(ATTR_BAND)
						if type(band) == "string" and #band > 0 then
							local v = table.clone(volume)
							v.band = band
							table.insert(bands, v)
						else
							warn("[SEC] band volume without a band name: " .. inst.Name)
						end
					end
					if isPlace then
						local place = inst:GetAttribute(ATTR_PLACE)
						if type(place) == "string" and #place > 0 then
							local v = table.clone(volume)
							v.place = place
							table.insert(places, v)
						else
							warn("[SEC] place volume without a place name: " .. inst.Name)
						end
					end
				end
			end
		end
	end
	table.sort(areas, byZoneThenName)
	table.sort(bands, byZoneThenName)
	table.sort(places, byZoneThenName)
end

-- 위치가 속한 존 번호. 어떤 볼륨에도 없으면 nil
function PlayArea.zoneAt(pos: Vector3): number?
	if typeof(pos) ~= "Vector3" or not isFiniteVec(pos) then
		return nil
	end
	for _, v in areas do
		if contains(v, pos) then
			return v.zone
		end
	end
	return nil
end

function PlayArea.bandAt(pos: Vector3): string?
	if typeof(pos) ~= "Vector3" or not isFiniteVec(pos) then
		return nil
	end
	for _, v in bands do
		if contains(v, pos) then
			return v.band
		end
	end
	return nil
end

function PlayArea.placeAt(pos: Vector3): string?
	if typeof(pos) ~= "Vector3" or not isFiniteVec(pos) then
		return nil
	end
	for _, v in places do
		if contains(v, pos) then
			return v.place
		end
	end
	return nil
end

-- ZoneService 가 넣는 해금 판정. fn(player, zone) -> boolean
function PlayArea.setUnlockResolver(fn: (any, number) -> boolean)
	unlockResolver = fn
end

function PlayArea.isUnlocked(player: any, zone: number): boolean
	if zone == 0 then
		return true -- 중앙 광장(2주 차)은 늘 열려 있다
	end
	if unlockResolver == nil then
		return zone == 1 -- 판정이 들어오기 전에는 존 1만
	end
	local ok, res = pcall(unlockResolver, player, zone)
	return ok and res == true
end

-- zone 에 볼륨이 있는가. zone 이 nil 이면 어떤 존이든 하나라도 있는가
function PlayArea.hasVolumes(zone: number?): boolean
	if zone == nil then
		return #areas > 0
	end
	for _, v in areas do
		if v.zone == zone then
			return true
		end
	end
	return false
end

-- 서버가 아는 스폰 위치(되돌림 폴백). 태그 ZoneArrival 파트, 없으면 SpawnLocation, 없으면 첫 볼륨의 중심 위, 없으면 (0, 5, 0)
function PlayArea.spawnPoint(): Vector3
	local spawnPart: BasePart? = nil
	for _, inst in CollectionService:GetTagged(TAG_SPAWN) do
		if inst:IsA("BasePart") and inst:IsDescendantOf(workspace) then
			spawnPart = inst
			break
		end
	end
	if spawnPart == nil then
		local found = workspace:FindFirstChildWhichIsA("SpawnLocation", true)
		if found ~= nil then
			spawnPart = found
		end
	end
	if spawnPart ~= nil then
		return spawnPart.Position + Vector3.new(0, spawnPart.Size.Y * 0.5 + SPAWN_LIFT, 0)
	end
	local first = areas[1]
	if first ~= nil then
		return first.center
	end
	return Vector3.new(0, 5, 0)
end

return PlayArea
