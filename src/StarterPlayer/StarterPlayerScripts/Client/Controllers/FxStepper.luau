--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.FxStepper  [T16]
-- 30Hz 공용 연출 루프(계획 4.4, 결정 W3-31). 컨트롤러마다 Heartbeat 를 따로 잇지 않고 add(name, fn(dt))로 맡긴다.
--   add(name, fn)  같은 이름이면 바꾼다. fn(dt) 의 dt 는 지난 호출부터 흐른 초다. 오류가 난 fn 은 경고를 한 번 남기고 뺀다.
--   remove(name)   없는 이름이면 아무 일도 없다. 등록이 모두 사라지면 Heartbeat 연결을 끊는다.
-- Start 에서 Workspace.ClientFx 폴더를 만든다(결정 2.3의 10: 양보 없이 없을 때만 만들고 지우지 않는다. Edit 점검에서는 만들지 않는다).
-- 시험용 이음매: FxStepper._step(dt) 순수 누적 계산, FxStepper._deps = { fxRoot, edgeFps }.

local RunService = game:GetService("RunService")

local FxStepper = { Name = "FxStepper", Order = 10 }
FxStepper._deps = nil

local DEFAULT_FPS = 30 -- Config.Play.Ui.edgeFps 와 같은 값(읽지 못할 때만 쓴다)
local MAX_DT = 0.25 -- 한 번에 넘기는 dt 상한(탭 전환 뒤 몰아서 돌지 않게)

local stepSeconds = 1 / DEFAULT_FPS
local entries = {} -- 이름 -> { fn }
local order = {} -- 등록 순서(이름 목록)
local acc = 0
local started = false
local connection = nil

local function ensureFxFolder()
	local d = FxStepper._deps
	if d ~= nil and d.fxRoot ~= nil then
		return d.fxRoot
	end
	local folder = workspace:FindFirstChild("ClientFx")
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = "ClientFx"
		folder.Parent = workspace
	end
	return folder
end

local function drop(name)
	if entries[name] == nil then
		return
	end
	entries[name] = nil
	local index = table.find(order, name)
	if index ~= nil then
		table.remove(order, index)
	end
end

-- 한 번 누적해 stepSeconds 가 찼으면 등록된 fn 을 한 번씩 부른다(순서대로). 돌려주는 값: 부른 fn 의 수
function FxStepper._step(dt)
	if type(dt) ~= "number" or dt ~= dt or dt <= 0 then
		return 0
	end
	acc += math.min(dt, MAX_DT)
	if acc < stepSeconds then
		return 0
	end
	local elapsed = acc
	acc = 0
	local called = 0
	for _, name in ipairs(table.clone(order)) do
		local entry = entries[name]
		if entry ~= nil then
			called += 1
			local ok, err = pcall(entry.fn, elapsed)
			if not ok then
				warn("[SMT][FxStepper] " .. name .. " 오류로 뺀다: " .. tostring(err))
				drop(name)
			end
		end
	end
	return called
end

local function connect()
	if connection ~= nil or not started then
		return
	end
	connection = RunService.Heartbeat:Connect(FxStepper._step)
end

local function disconnectIfIdle()
	if connection ~= nil and next(entries) == nil then
		connection:Disconnect()
		connection = nil
		acc = 0
	end
end

function FxStepper.add(name, fn)
	if type(name) ~= "string" or type(fn) ~= "function" then
		return
	end
	if entries[name] == nil then
		order[#order + 1] = name
	end
	entries[name] = { fn = fn }
	connect()
end

function FxStepper.remove(name)
	drop(name)
	disconnectIfIdle()
end

function FxStepper._count()
	return #order
end

function FxStepper._reset()
	entries, order, acc = {}, {}, 0
end

function FxStepper.Init() end

function FxStepper.Start()
	local d = FxStepper._deps
	local fps = DEFAULT_FPS
	local ok, Config = pcall(function()
		return if d ~= nil and d.config ~= nil then d.config else require(game:GetService("ReplicatedStorage").Shared.Config)
	end)
	if ok and type(Config) == "table" and type(Config.Play.Ui.edgeFps) == "number" and Config.Play.Ui.edgeFps > 0 then
		fps = Config.Play.Ui.edgeFps
	end
	stepSeconds = 1 / fps
	started = true
	ensureFxFolder()
	if next(entries) ~= nil then
		connect()
	end
end

return FxStepper
