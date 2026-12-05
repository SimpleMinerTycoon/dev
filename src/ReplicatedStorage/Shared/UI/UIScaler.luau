--!nonstrict
-- ReplicatedStorage.Shared.UI.UIScaler  [T16]
-- UI 배율 s 를 정하고 PlayerGui 아래 이름이 Scale 인 UIScale 에 쓴다(UI 스펙 2.3, 결정 W3-32). 클라이언트 전용 모듈을 require 하지 않는다.
-- 입력 모드와 사용자 배율은 bind(source)로 받은 UIState 에서 읽는다(source = { get(field), changed(field) }).
--   compute(viewportY, inputMode, userScale)  순수 함수. 터치 clamp(Y/390, 0.85, 1.5), 그 밖 clamp(Y/720, 0.75, 1.75), 곱하기 userScale. 반올림하지 않는다.
--   bind(source, opts?)  opts = { playerGui }. 여러 번 불러도 연결은 하나다. 나중에 생기는 Scale 도 찾아 쓴다.
--   current()  마지막으로 쓴 s.  refresh()  지금 값으로 다시 쓴다.
-- 관리하는 UIScale: 이름이 Scale 이고, 부모가 Canvas(부모의 부모가 ScreenGui)이거나 부모가 BillboardGui 인 것뿐이다.
-- 부모가 Canvas 이면 Canvas.Size = fromScale(1/s, 1/s) 도 같이 맞춘다. 모달 패널 안의 Fit 같은 다른 UIScale 은 건드리지 않는다.
-- 관리 표는 강한 표다(약한 키 표는 남이 붙잡지 않는 UIScale 을 가비지 컬렉션 때 잃는다, T18 D-02·W4-60). PlayerGui 에서 빠지는 것(지운 것 포함)은 그때(DescendantRemoving) 빼고, refresh 때 한 번 더 정리한다(W4-71).

local Players = game:GetService("Players")

local UIScaler = {}

-- 시험용 이음매(Edit 자체 점검만 쓴다): viewportY
UIScaler._deps = nil

-- UI 스펙 2.3 규칙 (기준 높이와 상하한)
local TOUCH_DIV, TOUCH_MIN, TOUCH_MAX = 390, 0.85, 1.5
local PC_DIV, PC_MIN, PC_MAX = 720, 0.75, 1.75

local currentScale = 1
local source = nil
local playerGui = nil
local bound = false
local scales = {} -- UIScale -> true (강한 표. 빠지는 것은 DescendantRemoving 과 prune 이 뺀다)
local conns = {}

local function finite(n)
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function UIScaler.compute(viewportY, inputMode, userScale)
	local touch = inputMode == "Touch"
	local y = viewportY
	if not finite(y) or y <= 0 then
		y = if touch then TOUCH_DIV else PC_DIV
	end
	local s
	if touch then
		s = math.clamp(y / TOUCH_DIV, TOUCH_MIN, TOUCH_MAX)
	else
		s = math.clamp(y / PC_DIV, PC_MIN, PC_MAX)
	end
	local u = if finite(userScale) and userScale > 0 then userScale else 1
	return s * u
end

local function isManaged(inst)
	if not inst:IsA("UIScale") or inst.Name ~= "Scale" then
		return false
	end
	local parent = inst.Parent
	if parent == nil then
		return false
	end
	if parent:IsA("BillboardGui") then
		return true
	end
	return parent.Name == "Canvas" and parent:IsA("GuiObject") and parent.Parent ~= nil and parent.Parent:IsA("ScreenGui")
end
UIScaler._isManaged = isManaged

local function applyTo(scaleObj, s)
	scaleObj.Scale = s
	local parent = scaleObj.Parent
	if parent ~= nil and parent.Name == "Canvas" and parent:IsA("GuiObject") then
		parent.Size = UDim2.fromScale(1 / s, 1 / s)
	end
end
UIScaler._applyTo = applyTo

-- 지금 PlayerGui 아래에 없거나 관리 대상 모양이 아닌 것을 표에서 뺀다(W4-60 ④). refresh 때 부른다(빠질 때는 DescendantRemoving 이 먼저 뺀다).
local function prune()
	for scaleObj in pairs(scales) do
		if playerGui == nil or not scaleObj:IsDescendantOf(playerGui) or not isManaged(scaleObj) then
			scales[scaleObj] = nil
		end
	end
end

local function viewportY()
	local d = UIScaler._deps
	if d ~= nil and type(d.viewportY) == "number" then
		return d.viewportY
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	return camera.ViewportSize.Y
end

function UIScaler.refresh()
	local mode = nil
	local user = 1
	if source ~= nil then
		mode = source.get("inputMode")
		user = source.get("userScale")
	end
	local s = UIScaler.compute(viewportY(), mode, user)
	if not finite(s) or s <= 0 then
		s = 1
	end
	currentScale = s
	prune()
	for scaleObj in pairs(scales) do
		applyTo(scaleObj, s)
	end
	return s
end

function UIScaler.current()
	return currentScale
end

local function hookCamera()
	if conns.viewport ~= nil then
		conns.viewport:Disconnect()
		conns.viewport = nil
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		conns.viewport = camera:GetPropertyChangedSignal("ViewportSize"):Connect(UIScaler.refresh)
	end
end

function UIScaler.bind(src, opts)
	if src ~= nil then
		source = src
	end
	local gui = if opts ~= nil then opts.playerGui else nil
	if gui == nil and playerGui == nil then
		local player = Players.LocalPlayer
		gui = if player ~= nil then player:FindFirstChildOfClass("PlayerGui") else nil
	end
	if gui ~= nil and gui ~= playerGui then
		playerGui = gui
		for _, d in ipairs(gui:GetDescendants()) do
			if isManaged(d) then
				scales[d] = true
			end
		end
		if conns.added ~= nil then
			conns.added:Disconnect()
		end
		conns.added = gui.DescendantAdded:Connect(function(d)
			if d:IsA("UIScale") and isManaged(d) then
				scales[d] = true
				applyTo(d, currentScale)
			end
		end)
		if conns.removing ~= nil then
			conns.removing:Disconnect()
		end
		conns.removing = gui.DescendantRemoving:Connect(function(d)
			scales[d] = nil -- PlayerGui 에서 빠지는 것(지운 것 포함)은 그때 표에서 뺀다(W4-71). 등록마다 연결을 만들지 않는다
		end)
	end
	if not bound and source ~= nil then
		bound = true
		source.changed("inputMode"):Connect(UIScaler.refresh)
		source.changed("userScale"):Connect(UIScaler.refresh)
		hookCamera()
		conns.camera = workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
			hookCamera()
			UIScaler.refresh()
		end)
	end
	return UIScaler.refresh()
end

return UIScaler
