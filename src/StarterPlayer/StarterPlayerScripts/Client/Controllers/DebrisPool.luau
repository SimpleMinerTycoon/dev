--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.DebrisPool  [T15]
-- 공용 디브리(광석 조각) 풀(계획 4.4). burst(position, count, color?)로 조각이 튀어 올랐다가 떨어지며 사라진다.
-- 채광 연출(MiningFeedback)이 쓰고, 뒤에 패키지 Z2(불똥)·Z9(조각)도 같이 쓴다.
--   풀은 Config.Play.Fx.debrisPool(24)개이고 Start 에서 Workspace.ClientFx 안에 만든다. 다 쓰고 있으면 모자란 만큼은 튀지 않는다.
--   이펙트 줄이기(UIState.lowFx)이면 조각 수가 절반이다.
--   모든 파트는 만들 때(부모 지정 전에)와 풀에서 꺼내 쓸 때마다 Anchored = true, CanCollide·CanTouch·CanQuery = false, Massless = true(조건 T15-5).
--   난수는 math.random 이다. 움직임은 TweenService, 정리는 task.delay 이고 상시 연결은 없다(UI 스펙 6.5-4).
-- 시험용 이음매(Edit 자체 점검만 쓴다): DebrisPool._deps = { config, theme, fxRoot, tweenService }

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)

local DebrisPool = {}
DebrisPool.Name = "DebrisPool"
DebrisPool.Order = 20
DebrisPool._deps = nil

-- 연출 상수. Config 에 없는 값이라 여기 지역 상수로 둔다(UI 스펙 5.4 한 방 컷 스파크, 5.9 이펙트 줄이기 표).
local FALLBACK_POOL_SIZE = 24 -- 원본은 Config.Play.Fx.debrisPool
local PART_SIZE = Vector3.new(0.35, 0.35, 0.35)
local RISE_SECONDS = 0.2
local FALL_SECONDS = 0.25
local SPREAD_MIN = 1.5 -- 수평으로 퍼지는 거리(스터드)
local SPREAD_MAX = 4
local APEX_MIN = 1.2 -- 올라가는 높이
local APEX_MAX = 2.6
local DROP_STUDS = 1 -- 시작점보다 내려가 떨어지는 깊이
local MAX_PER_BURST = 12
local LOW_FX_FACTOR = 0.5 -- 이펙트 줄이기: 절반
local FALLBACK_COLOR = Color3.fromRGB(165, 163, 196) -- Theme.Colors.Gray 와 같은 값(Theme 를 못 읽을 때만)
local TWO_PI = math.pi * 2

local items = {} -- { part, busy, token, tweens }
local nextIndex = 1
local started = false

local function dep(key, loader)
	local d = DebrisPool._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function tweenService()
	return dep("tweenService", function()
		return TweenService
	end)
end

local function poolSize()
	local ok, size = pcall(function()
		local Config = dep("config", function()
			return require(ReplicatedStorage.Shared.Config)
		end)
		return Config.Play.Fx.debrisPool
	end)
	if ok and type(size) == "number" and size >= 1 then
		return math.floor(size)
	end
	return FALLBACK_POOL_SIZE
end

local function defaultColor()
	local ok, color = pcall(function()
		local Theme = dep("theme", function()
			return require(ReplicatedStorage.Shared.UI.Theme)
		end)
		return Theme.Colors.Gray
	end)
	if ok and typeof(color) == "Color3" then
		return color
	end
	return FALLBACK_COLOR
end

-- 연출 파트의 물리 규칙(계획 4.2, 조건 T15-5). 만들 때와 꺼내 쓸 때마다 같은 다섯 줄을 쓴다.
local function applyFlags(part)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Massless = true
end

local function fxRoot()
	return dep("fxRoot", function()
		local root = workspace:FindFirstChild("ClientFx")
		if root == nil then
			root = Instance.new("Folder")
			root.Name = "ClientFx"
			root.Parent = workspace
		end
		return root
	end)
end

local function makePart(root)
	local part = Instance.new("Part")
	part.Name = "Debris"
	part.Size = PART_SIZE
	part.Material = Enum.Material.SmoothPlastic
	part.CastShadow = false
	part.Transparency = 1
	applyFlags(part) -- 부모를 지정하기 전에
	part.Parent = root
	return part
end

-- 순수 함수: 한 번의 burst 가 만들 조각 계획. count 는 12개로 자르고 이펙트 줄이기이면 절반(올림)이다.
-- rand 는 0 이상 1 미만 난수 함수(시험이 고정 값을 넣는다).
function DebrisPool._plan(count, lowFx, rand)
	rand = rand or math.random
	local n = math.floor(tonumber(count) or 0)
	if n <= 0 then
		return {}
	end
	if n > MAX_PER_BURST then
		n = MAX_PER_BURST
	end
	if lowFx then
		n = math.ceil(n * LOW_FX_FACTOR)
	end
	local list = {}
	for i = 1, n do
		list[i] = {
			angle = rand() * TWO_PI,
			spread = SPREAD_MIN + rand() * (SPREAD_MAX - SPREAD_MIN),
			apex = APEX_MIN + rand() * (APEX_MAX - APEX_MIN),
			spinX = rand() * TWO_PI,
			spinY = rand() * TWO_PI,
			spinZ = rand() * TWO_PI,
		}
	end
	return list
end

local function cancelTweens(item)
	local list = item.tweens
	item.tweens = nil
	if list == nil then
		return
	end
	for _, tween in ipairs(list) do
		pcall(function()
			tween:Cancel()
		end)
	end
end

local function release(item)
	cancelTweens(item)
	item.busy = false
	pcall(function()
		item.part.Transparency = 1
	end)
end

local function acquire()
	local count = #items
	if count == 0 then
		return nil
	end
	for offset = 0, count - 1 do
		local index = (nextIndex - 1 + offset) % count + 1
		local item = items[index]
		if not item.busy then
			nextIndex = index % count + 1
			return item
		end
	end
	return nil
end

local function launch(item, origin, plan, color)
	local ts = tweenService()
	item.busy = true
	item.token += 1
	local token = item.token
	cancelTweens(item)
	local part = item.part
	applyFlags(part) -- 풀에서 꺼내 다시 쓸 때도 같다
	part.Color = color or defaultColor()
	local dir = Vector3.new(math.cos(plan.angle), 0, math.sin(plan.angle))
	local spin = CFrame.Angles(plan.spinX, plan.spinY, plan.spinZ)
	local top = origin + dir * (plan.spread * 0.6) + Vector3.new(0, plan.apex, 0)
	local land = origin + dir * plan.spread + Vector3.new(0, -DROP_STUDS, 0)
	part.CFrame = CFrame.new(origin)
	part.Transparency = 0
	local rise = ts:Create(part, TweenInfo.new(RISE_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		CFrame = CFrame.new(top) * spin,
	})
	local fall = ts:Create(part, TweenInfo.new(FALL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		CFrame = CFrame.new(land) * spin,
		Transparency = 1,
	})
	item.tweens = { rise, fall }
	rise:Play()
	task.delay(RISE_SECONDS, function()
		if item.token == token and item.busy then
			fall:Play()
		end
	end)
	task.delay(RISE_SECONDS + FALL_SECONDS + 0.05, function()
		if item.token == token then
			release(item)
		end
	end)
end

-- 공개: 조각 count 개를 position 에서 튀긴다. 실제로 튄 조각 수를 돌려준다(풀이 모자라면 적다).
function DebrisPool.burst(position, count, color)
	if typeof(position) ~= "Vector3" or #items == 0 then
		return 0
	end
	local lowFx = UIState.get("lowFx") == true
	local plans = DebrisPool._plan(count, lowFx)
	local used = 0
	for _, plan in ipairs(plans) do
		local item = acquire()
		if item == nil then
			break
		end
		used += 1
		launch(item, position, plan, color)
	end
	return used
end

function DebrisPool.Init()
	-- 등록할 효과음·리모트가 없다. 풀은 Start 에서 만든다(Init 은 Workspace 를 건드리지 않는다).
end

function DebrisPool.Start()
	if started then
		return
	end
	started = true
	local root = fxRoot()
	for i = 1, poolSize() do
		items[i] = { part = makePart(root), busy = false, token = 0, tweens = nil }
	end
end

-- 시험용: 풀 파트 목록(읽기 전용 사본)
function DebrisPool._parts()
	local list = {}
	for i, item in ipairs(items) do
		list[i] = item.part
	end
	return list
end

function DebrisPool._busyCount()
	local n = 0
	for _, item in ipairs(items) do
		if item.busy then
			n += 1
		end
	end
	return n
end

return DebrisPool
