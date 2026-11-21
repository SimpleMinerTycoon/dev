--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.ModalManager  [T17]
-- 모달 하나만 여는 곳(UI 스펙 5.7.1, 6.1). Order 14. 이름은 'Shop'·'Settings'(UIState.modal 값과 같다).
--   열 때: ModalDim 켜기(어둡게), 해당 ScreenGui 켜기, UIState.modal 쓰기, MiningInput.setSuppressed('Modal', true).
--   닫을 때: 반대로. 오류가 나도 Destroying 이어도 반드시 setSuppressed('Modal', false)를 부른다(조건 T17-3).
--   다른 모달이 열려 있으면 먼저 닫고 연다(억제는 켠 채로 둔다). 로딩 화면(PlayerGui.Loading.Enabled)이 켜진 동안은 열지 않는다(W3-38).
--   닫기 입력: 패널의 X(CloseButton.HitArea), 딤 탭, 키보드 B, 패드 B. 키보드 B는 모달이 있으면 닫고 없으면 ShopController.open()을 부른다.
--   패드 Y는 상점 열기다. B·Y 키는 이 모듈만 잡는다(T16은 잡지 않는다, W3-35). gameProcessedEvent 가 true 면 키보드·패드 Y는 무시한다.
--   패드 B는 모달이 열려 있는 동안만 ContextActionService 로 잡는다(선택을 풀며 먼저 처리되는 경우에도 닫히게).
--   GuiService.AutoSelectGuiEnabled 는 이 모듈만 다룬다: 평소 끄고, 모달이 열린 동안 패드 모드이면 켜서 첫 선택 대상을 고른다.
--   UIState.actionMode 는 쓰지 않는다(ActionController 가 modal 을 보고 Hidden 으로 정한다). Hud.Canvas.SideMenu 는 건드리지 않는다.
--   남의 컨트롤러(MiningInput, ShopController)는 맨 위에서 require 하지 않고 부를 때 늦게 찾는다(W3-31). 없으면 그 기능만 건너뛴다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)
local Sfx = require(Core.Sfx)

local Controller = {}
Controller.Name = "ModalManager"
Controller.Order = 14

-- 시험용 이음매(Edit 자체 점검만 쓴다): player, playerGui, sharedRoot, lib, sfx, peers, noTween, cas, guiService
Controller._deps = nil

local MODALS = { Shop = true, Settings = true }
local BACK_ACTION = "SmtModalBack"
local WAIT_GUI_SECONDS = 20
-- 패널이 떠오르는 높이(UI 스펙 3.6 PopIn 의 이동 버전. 배율은 패널의 Fit 을 상점이 쓰므로 위치로만 한다)
local POP_RISE_DP = 18
-- 패드로 열었을 때 처음 선택할 곳을 찾는 순서(화면 안의 경로): 카드 목록 > 설정 줄 > 탭. 닫기 단추는 맨 마지막이다(VT17-3)
local PAD_FIRST = {
	{ "Canvas", "Panel", "Face", "CardScroller" },
	{ "Canvas", "Panel", "Face", "Rows" },
	{ "Canvas", "Panel", "Face", "TabRail" },
}

local libs = nil
local current = nil
local refs = { playerGui = nil, dim = nil, dimmer = nil, guis = {}, panels = {}, panelPos = {} }
local connections = {}
local peerCache = {}
local warnedPeer = {}
local backBound = false
local dimTween = nil
local popTween = nil

-- ── 이음매·공통 도우미 ──────────────────────────────────────────────
local function deps()
	return Controller._deps
end

local function sharedModule(path)
	local d = deps()
	local node = (d and d.sharedRoot) or ReplicatedStorage:FindFirstChild("Shared") or ReplicatedStorage:WaitForChild("Shared", 10)
	for part in string.gmatch(path, "[^.]+") do
		node = node:FindFirstChild(part) or node:WaitForChild(part, 10)
	end
	return require(node)
end

local function L()
	if libs ~= nil then
		return libs
	end
	local d = deps()
	if d and d.lib then
		libs = d.lib
		return libs
	end
	libs = { Theme = sharedModule("UI.Theme") }
	return libs
end

local function thePlayerGui()
	local d = deps()
	if d and d.playerGui then
		return d.playerGui
	end
	local player = (d and d.player) or Players.LocalPlayer
	return player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui", WAIT_GUI_SECONDS)
end

local function theSfx()
	local d = deps()
	return (d and d.sfx) or Sfx
end

local function theCas()
	local d = deps()
	return (d and d.cas) or ContextActionService
end

local function theGuiService()
	local d = deps()
	return (d and d.guiService) or GuiService
end

-- 남의 컨트롤러는 쓸 때 늦게 찾는다: _deps.peers[이름]이 있으면 그것, 없으면 Controllers 폴더의 같은 이름을 pcall(require). 없으면 nil.
local function peer(name)
	local d = deps()
	if d and d.peers then
		return d.peers[name]
	end
	local cached = peerCache[name]
	if cached ~= nil then
		return cached
	end
	local module = script.Parent:FindFirstChild(name)
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and type(result) == "table" then
		peerCache[name] = result
		return result
	end
	if not warnedPeer[name] then
		warnedPeer[name] = true
		warn("[SMT][Modal] 컨트롤러를 불러오지 못했다 " .. name .. " " .. tostring(result))
	end
	return nil
end

local function path(root, ...)
	local node = root
	for _, name in ipairs({ ... }) do
		if node == nil then
			return nil
		end
		node = node:FindFirstChild(name)
	end
	return node
end

local function waitChild(parent, name)
	return parent:FindFirstChild(name) or parent:WaitForChild(name, WAIT_GUI_SECONDS)
end

local function lowFx()
	return UIState.get("lowFx") == true
end

local function animate()
	local d = deps()
	return not (d and d.noTween) and not lowFx()
end

-- ── 억제와 로딩 ────────────────────────────────────────────────────
local function suppress(on)
	local mining = peer("MiningInput")
	if mining ~= nil and type(mining.setSuppressed) == "function" then
		local ok, err = pcall(mining.setSuppressed, "Modal", on)
		if not ok then
			warn("[SMT][Modal] 채굴 억제 설정 오류 " .. tostring(err))
		end
		return ok
	end
	return false
end

local function isLoading()
	local pg = refs.playerGui
	local loadingGui = pg and pg:FindFirstChild("Loading")
	return loadingGui ~= nil and loadingGui:IsA("ScreenGui") and loadingGui.Enabled == true
end

-- ── 패드: 선택 ─────────────────────────────────────────────────────
local function isShownIn(object, root)
	local node = object
	while node ~= nil and node ~= root do
		if node:IsA("GuiObject") and node.Visible == false then
			return false
		end
		if node.Name == "Templates" then
			return false
		end
		node = node.Parent
	end
	return true
end

-- root 아래에서 보이고 Selectable 인 첫 GuiObject. 카드는 Selectable 인 Frame 이라 GuiButton 만 고르면 빠진다. skipClose 이면 닫기 단추는 건너뛴다.
local function findSelectable(root, gui, skipClose)
	for _, inst in ipairs(root:GetDescendants()) do
		if inst:IsA("GuiObject") and inst.Selectable and isShownIn(inst, gui) then
			local isClose = inst.Name == "HitArea" and inst.Parent ~= nil and inst.Parent.Name == "CloseButton"
			if not (skipClose and isClose) then
				return inst
			end
		end
	end
	return nil
end

local function firstSelectable(gui)
	for _, route in ipairs(PAD_FIRST) do
		local root = path(gui, table.unpack(route))
		if root ~= nil then
			local found = findSelectable(root, gui, true)
			if found ~= nil then
				return found
			end
		end
	end
	return findSelectable(gui, gui, true) or findSelectable(gui, gui, false)
end

local function padSelect(gui)
	if UIState.get("inputMode") ~= "Gamepad" or gui == nil then
		return false
	end
	local service = theGuiService()
	local ok = pcall(function()
		service.AutoSelectGuiEnabled = true
		service.SelectedObject = firstSelectable(gui)
	end)
	return ok
end

local function padRelease()
	local service = theGuiService()
	pcall(function()
		service.SelectedObject = nil
		service.AutoSelectGuiEnabled = false
	end)
end

-- ── 패드 B(모달이 열린 동안만) ─────────────────────────────────────
local function bindBack()
	if backBound then
		return
	end
	local ok = pcall(function()
		theCas():BindActionAtPriority(BACK_ACTION, function(_, state)
			if state == Enum.UserInputState.Begin then
				Controller.close()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)
	end)
	backBound = ok
end

local function unbindBack()
	if not backBound then
		return
	end
	backBound = false
	pcall(function()
		theCas():UnbindAction(BACK_ACTION)
	end)
end

-- ── 열기와 닫기 ────────────────────────────────────────────────────
local function cancelTweens()
	if dimTween ~= nil then
		dimTween:Cancel()
		dimTween = nil
	end
	if popTween ~= nil then
		popTween:Cancel()
		popTween = nil
	end
end

local function showVisuals(name)
	local Theme = L().Theme
	local gui = refs.guis[name]
	local panel = refs.panels[name]
	local dim = refs.dim
	local dimmer = refs.dimmer
	cancelTweens()
	if dimmer ~= nil then
		local target = Theme.Shape.DimTransparency
		local fade = if lowFx() then Theme.Motion.Modal.LowFxFade else Theme.Motion.Modal.DimFade
		-- 이펙트 줄이기에서도 딤 페이드는 한다(LowFxFade 0.1초, UI 스펙 5.9). 패널 떠오름만 아래에서 animate()일 때 한다(VT17-7)
		local d = deps()
		local tweenAllowed = not (d and d.noTween)
		if tweenAllowed and not (dim ~= nil and dim.Enabled) then
			dimmer.BackgroundTransparency = 1
			dimTween = TweenService:Create(dimmer, TweenInfo.new(fade, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = target })
		else
			dimmer.BackgroundTransparency = target
		end
	end
	if dim ~= nil then
		dim.Enabled = true
	end
	if panel ~= nil and refs.panelPos[name] ~= nil then
		panel.Position = refs.panelPos[name]
	end
	if gui ~= nil then
		gui.Enabled = true
	end
	if dimTween ~= nil then
		dimTween:Play()
	end
	if panel ~= nil and animate() and refs.panelPos[name] ~= nil then
		local home = refs.panelPos[name]
		local info = Theme.Motion.PopIn.Tween
		panel.Position = UDim2.new(home.X.Scale, home.X.Offset, home.Y.Scale, home.Y.Offset + POP_RISE_DP)
		popTween = TweenService:Create(panel, TweenInfo.new(info.Time, info.Style, info.Direction), { Position = home })
		popTween:Play()
	end
end

local function hideVisuals(name, keepDim)
	cancelTweens()
	local gui = refs.guis[name]
	local panel = refs.panels[name]
	if panel ~= nil and refs.panelPos[name] ~= nil then
		panel.Position = refs.panelPos[name]
	end
	if gui ~= nil then
		gui.Enabled = false
	end
	if not keepDim and refs.dim ~= nil then
		refs.dim.Enabled = false
	end
end

-- 닫는다. keepSuppressed 는 다른 모달로 바꿀 때만 true(억제를 껐다 켜지 않는다). 그 밖에는 오류가 나도 반드시 억제를 푼다.
local function closeInternal(keepSuppressed)
	local name = current
	if name == nil then
		return false
	end
	current = nil
	local ok, err = pcall(hideVisuals, name, keepSuppressed)
	if not ok then
		warn("[SMT][Modal] 닫는 중 오류 " .. tostring(err))
	end
	local okState = pcall(UIState.set, "modal", nil)
	if not okState then
		warn("[SMT][Modal] modal 상태를 지우지 못했다")
	end
	if not keepSuppressed then
		suppress(false)
		unbindBack()
		padRelease()
	end
	return true
end

function Controller.close()
	if current == nil then
		return false
	end
	local closed = closeInternal(false)
	if closed then
		theSfx().play("ui_close")
	end
	return closed
end

function Controller.open(name)
	if MODALS[name] ~= true then
		return false
	end
	if refs.guis[name] == nil then
		return false -- Start 가 아직 화면을 못 찾았다
	end
	if isLoading() then
		return false
	end
	if current == name then
		return true
	end
	local switching = current ~= nil
	if switching then
		closeInternal(true)
	end
	current = name
	local ok, err = pcall(showVisuals, name)
	if not ok then
		warn("[SMT][Modal] 여는 중 오류 " .. tostring(err))
	end
	UIState.set("modal", name)
	if not switching then
		suppress(true) -- 모달을 바꿀 때는 억제를 켠 채로 두었으니 다시 부르지 않는다
		theSfx().play("ui_open")
	end
	bindBack()
	padSelect(refs.guis[name])
	return true
end

-- ── 입력 ───────────────────────────────────────────────────────────
local function openShop()
	local shop = peer("ShopController")
	if shop ~= nil and type(shop.open) == "function" then
		local ok, err = pcall(shop.open)
		if not ok then
			warn("[SMT][Modal] 상점 열기 오류 " .. tostring(err))
		end
	end
end

-- 키보드 B / 패드 Y. 채팅·텍스트 입력 중(gameProcessedEvent)에는 무시한다.
local function onKey(input, gameProcessed)
	if gameProcessed then
		return false
	end
	local code = input.KeyCode
	if code == Enum.KeyCode.B then
		if current ~= nil then
			Controller.close()
		else
			openShop()
		end
		return true
	elseif code == Enum.KeyCode.ButtonY then
		if current ~= "Shop" then
			openShop()
		end
		return true
	end
	return false
end

local function onDimActivated()
	if current ~= nil then
		Controller.close()
	end
end

-- ── 화면 찾기(Start) ───────────────────────────────────────────────
function Controller._bind(playerGui)
	refs.playerGui = playerGui
	refs.dim = waitChild(playerGui, "ModalDim")
	refs.dimmer = path(refs.dim, "Dimmer")
	if refs.dimmer ~= nil then
		table.insert(connections, refs.dimmer.Activated:Connect(onDimActivated))
	end
	for name in pairs(MODALS) do
		local gui = waitChild(playerGui, name)
		if gui ~= nil then
			refs.guis[name] = gui
			local panel = path(gui, "Canvas", "Panel")
			refs.panels[name] = panel
			if panel ~= nil then
				refs.panelPos[name] = panel.Position
				panel.Active = true -- 패널 안쪽 빈 곳을 눌러도 딤 탭(닫기)으로 새지 않게 입력을 먹는다
			end
			local closeHit = path(panel, "Face", "Header", "CloseButton", "HitArea")
			if closeHit ~= nil then
				table.insert(connections, closeHit.Activated:Connect(Controller.close))
			end
			table.insert(
				connections,
				gui.Destroying:Connect(function()
					if current == name then
						closeInternal(false)
					end
				end)
			)
		else
			warn("[SMT][Modal] 화면을 찾지 못했다 " .. name)
		end
	end
	if refs.dim ~= nil then
		table.insert(
			connections,
			refs.dim.Destroying:Connect(function()
				if current ~= nil then
					closeInternal(false)
				end
			end)
		)
	end
end

function Controller._refs()
	return refs
end

Controller._onKey = onKey
Controller._onDimActivated = onDimActivated
Controller._closeInternal = closeInternal

-- ── 수명 주기 ──────────────────────────────────────────────────────
function Controller.Init()
	-- 모달 상태는 UIState 하나에 있다. 여기서 할 준비가 없다(남의 컨트롤러를 부르지 않는다).
end

function Controller.Start()
	pcall(function()
		theGuiService().AutoSelectGuiEnabled = false -- 평소에는 패드가 HUD 를 멋대로 고르지 않게 한다
	end)
	Controller._bind(thePlayerGui())
	-- 모달이 열려 있는 동안 입력 방식이 패드로 바뀌면(열 때 아직 패드로 알려지지 않았거나 마우스를 건드렸다 돌아온 경우) 선택이 이 화면 안에 없을 때만 첫 대상을 고른다(VT17-3)
	table.insert(
		connections,
		UIState.changed("inputMode"):Connect(function(mode)
			if mode ~= "Gamepad" or current == nil then
				return
			end
			local gui = refs.guis[current]
			local selected = nil
			pcall(function()
				selected = theGuiService().SelectedObject
			end)
			if gui ~= nil and not (selected ~= nil and selected:IsDescendantOf(gui)) then
				padSelect(gui)
			end
		end)
	)
	table.insert(connections, UserInputService.InputBegan:Connect(onKey))
end

return Controller
