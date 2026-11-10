--!nonstrict
-- ServerScriptService.Server.Core.MapRoots  [T04]
-- 서버 광선(지면·구조 지점 확인)과 BootCheck가 쓰는 맵 루트 목록(SB-MV-15 ①).
-- 태그 MapRoot가 붙은 Workspace 폴더 전부 + SpawnLocation + Baseplate. 이름 규칙이 아니다:
-- 2주 차 중앙 광장·집 부지 폴더도 태그만 붙이면 들어온다. MapRoot가 0개면 BootCheck가 실패로 본다.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MapRoots = {}

-- 시험용 이음매(Edit 자체 점검만 쓴다): 태그 이름, 검사할 작업 공간 루트
MapRoots._tag = nil
MapRoots._workspace = nil

local FALLBACK_TAG = "MapRoot"

local function tagName()
	if MapRoots._tag then
		return MapRoots._tag
	end
	local ok, name = pcall(function()
		local Names = require(ReplicatedStorage.Shared.Names)
		return Names.Tag.MapRoot
	end)
	if ok and type(name) == "string" then
		return name
	end
	return FALLBACK_TAG
end

local function inside(root, instance)
	return instance ~= root and instance:IsDescendantOf(root)
end

-- 태그가 붙은 루트만(SpawnLocation·Baseplate 제외). BootCheck의 "MapRoot >= 1" 점검이 쓴다.
function MapRoots.tagged()
	local root = MapRoots._workspace or workspace
	local out = {}
	for _, instance in ipairs(CollectionService:GetTagged(tagName())) do
		if inside(root, instance) then
			out[#out + 1] = instance
		end
	end
	return out
end

function MapRoots.get()
	local root = MapRoots._workspace or workspace
	local out = MapRoots.tagged()
	local seen = {}
	for _, instance in ipairs(out) do
		seen[instance] = true
	end
	for _, instance in ipairs(root:GetChildren()) do
		if not seen[instance] and (instance.Name == "Baseplate" or instance:IsA("SpawnLocation")) then
			seen[instance] = true
			out[#out + 1] = instance
		end
	end
	return out
end

return MapRoots
