--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.MiningInput  [T15]
-- 채굴 입력 한 곳(계획 4.4, UI 스펙 5.3.3). '누르고 있나(홀드)'만 알려 주고 서버에는 아무것도 보내지 않는다.
--   isHeld()                  채굴 입력이 눌려 있나. 억제 이유가 하나라도 있으면 false
--   changed: Signal(held)     isHeld() 값이 바뀔 때만 낸다(핸들러마다 task.spawn)
--   setHeld(on, "Touch")      터치 홀드를 넘기는 유일한 길(ActionController 만 부른다. 손가락이 영역을 벗어나도 끝날 때까지 유지)
--   setSuppressed(reason, on) 억제 이유 켜고 끄기. 이유가 하나라도 켜져 있으면 놓는다. 밖에서 거는 이유는 'Modal'(ModalManager) 하나다.
-- 직접 받는 입력: PC 마우스 왼쪽 버튼(UI 위에서 시작한 클릭은 gameProcessedEvent 가 true 라 무시), 게임패드 R2.
-- 터치 영역의 입력은 받지 않는다(그 입력은 ActionController 몫이고 setHeld 로 넘어온다).
-- 놓는 경우: 손을 뗌, setHeld(false), 억제가 켜짐, 창 포커스를 잃음(WindowFocusReleased), GuiService.MenuOpened.
--   억제가 시작되면 마우스·패드의 눌림 기록을 비운다(억제 중에 손을 뗀 일이 기록에 남아 모달이 닫힐 때 채굴이 저절로 시작되는 것을 막는다).
--   터치 기록은 setHeld 를 부르는 쪽(ActionController)이 끝까지 책임지므로 그대로 둔다(억제가 풀리면 그 값을 따른다).
-- 로딩 중 억제(W3-68): Start 에서 PlayerGui 직계 Loading 화면을 찾아 Enabled 가 true 인 동안 억제 이유 하나가 켜진 것과 똑같이 다룬다.
--   Loading 이 없으면 억제하지 않는다(기다리지 않는다. 늦게 생기면 ChildAdded 로 잡는다). LoadingController 는 이 모듈을 부르지 않는다.
-- setHeld·setSuppressed 는 Init 전에 불려도 값만 기억한다(방어용).
-- 시험용 이음매(Edit 자체 점검만 쓴다): MiningInput._deps = { playerGui, loadingGui }, _onInputBegan, _onInputEnded, _refresh, _setLoadingGui, _reset

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local MiningInput = {}
MiningInput.Name = "MiningInput"
MiningInput.Order = 30
MiningInput._deps = nil

-- Signal: :Connect(fn)이 :Disconnect()를 가진 표를 돌려준다. 핸들러마다 task.spawn(한 핸들러의 오류가 다른 핸들러를 막지 않는다). 본보기는 Core.UIState.
local function newSignal()
	local handlers = {}
	local signal = {}
	function signal:Connect(fn)
		local entry = { fn = fn }
		local connection = { Connected = true }
		handlers[#handlers + 1] = entry
		function connection:Disconnect()
			if not connection.Connected then
				return
			end
			connection.Connected = false
			local index = table.find(handlers, entry)
			if index then
				table.remove(handlers, index)
			end
		end
		return connection
	end
	local function fire(...)
		for _, entry in ipairs(table.clone(handlers)) do
			task.spawn(entry.fn, ...)
		end
	end
	return signal, fire
end

local changedSignal, fireChanged = newSignal()
MiningInput.changed = changedSignal

local raw = { Mouse = false, Gamepad = false, Touch = false }
local suppressors = {} -- 이유 -> true
local loadingGui = nil
local wasSuppressed = false
local lastHeld = false
local started = false
local connections = {}

-- 로딩 화면이 켜져 있나(W3-38 판정: Enabled == true). 읽을 때마다 다시 본다. 지워진 화면은 억제하지 않는다.
local function loadingOn()
	local gui = loadingGui
	if gui == nil then
		return false
	end
	local ok, on = pcall(function()
		return gui.Parent ~= nil and gui.Enabled == true
	end)
	return ok and on == true
end

local function suppressed()
	return next(suppressors) ~= nil or loadingOn()
end

local function clearRaw()
	raw.Mouse = false
	raw.Gamepad = false
	raw.Touch = false
end

local function pressedAny()
	return raw.Mouse or raw.Gamepad or raw.Touch
end

-- isHeld() 가 달라졌으면 changed 를 낸다. 억제가 막 시작됐으면 마우스·패드 눌림 기록을 먼저 비운다.
local function refresh()
	local sup = suppressed()
	if sup and not wasSuppressed then
		raw.Mouse = false
		raw.Gamepad = false
	end
	wasSuppressed = sup
	local held = pressedAny() and not sup
	if held ~= lastHeld then
		lastHeld = held
		fireChanged(held)
	end
end

function MiningInput.isHeld()
	return pressedAny() and not suppressed()
end

function MiningInput.setHeld(on, source)
	if source ~= "Touch" then
		return
	end
	raw.Touch = on == true
	refresh()
end

function MiningInput.setSuppressed(reason, on)
	if type(reason) ~= "string" or reason == "" then
		return
	end
	if on == true then
		suppressors[reason] = true
	else
		suppressors[reason] = nil
	end
	refresh()
end

-- 강제 해제: 창 포커스를 잃거나 메뉴가 열리면 눌림 기록을 모두 비운다(손을 뗀 입력이 안 올 수 있다).
function MiningInput.releaseAll(_why)
	clearRaw()
	refresh()
end

local function isMouseLeft(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1
end

local function isR2(input)
	return input.KeyCode == Enum.KeyCode.ButtonR2
end

-- UI 위에서 시작한 클릭(processed = true)은 채굴이 아니다. 억제 중에 시작한 눌림도 무시한다(억제가 풀린 뒤 다시 눌러야 한다).
local function onInputBegan(input, processed)
	if processed or suppressed() then
		return
	end
	if isMouseLeft(input) then
		raw.Mouse = true
		refresh()
	elseif isR2(input) then
		raw.Gamepad = true
		refresh()
	end
end

-- 손을 뗀 입력은 processed 와 상관없이 받는다(눌림을 시작한 입력이 UI 위에서 끝날 수 있다).
local function onInputEnded(input, _processed)
	if isMouseLeft(input) then
		raw.Mouse = false
		refresh()
	elseif isR2(input) then
		raw.Gamepad = false
		refresh()
	end
end

local function findPlayerGui()
	local d = MiningInput._deps
	if d ~= nil and d.playerGui ~= nil then
		return d.playerGui
	end
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end
	return player:FindFirstChildOfClass("PlayerGui")
end

local function adoptLoading(gui)
	if gui == loadingGui then
		return
	end
	loadingGui = gui
	if gui ~= nil then
		connections[#connections + 1] = gui:GetPropertyChangedSignal("Enabled"):Connect(refresh)
		connections[#connections + 1] = gui.AncestryChanged:Connect(refresh)
	end
	refresh()
end

local function bindLoading()
	local d = MiningInput._deps
	local playerGui = findPlayerGui()
	local existing = nil
	if d ~= nil and d.loadingGui ~= nil then
		existing = d.loadingGui
	elseif playerGui ~= nil then
		existing = playerGui:FindFirstChild("Loading")
	end
	if existing ~= nil then
		adoptLoading(existing)
	end
	if playerGui ~= nil then
		connections[#connections + 1] = playerGui.ChildAdded:Connect(function(child)
			if child.Name == "Loading" and child:IsA("ScreenGui") then
				adoptLoading(child)
			end
		end)
	end
end

function MiningInput.Init()
	-- 연결할 리모트·효과음이 없다. 값은 Init 전에도 기억하므로 준비할 것이 없다.
end

function MiningInput.Start()
	if started then
		return
	end
	started = true
	connections[#connections + 1] = UserInputService.InputBegan:Connect(onInputBegan)
	connections[#connections + 1] = UserInputService.InputEnded:Connect(onInputEnded)
	connections[#connections + 1] = UserInputService.WindowFocusReleased:Connect(function()
		MiningInput.releaseAll("Focus")
	end)
	connections[#connections + 1] = GuiService.MenuOpened:Connect(function()
		MiningInput.releaseAll("Menu")
	end)
	bindLoading()
	refresh()
end

-- 시험용 이음매 ---------------------------------------------------------------------------------
MiningInput._onInputBegan = onInputBegan
MiningInput._onInputEnded = onInputEnded
MiningInput._refresh = refresh

function MiningInput._setLoadingGui(gui)
	loadingGui = gui
	refresh()
end

function MiningInput._reset()
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	connections = {}
	clearRaw()
	suppressors = {}
	loadingGui = nil
	wasSuppressed = false
	lastHeld = false
	started = false
end

return MiningInput
