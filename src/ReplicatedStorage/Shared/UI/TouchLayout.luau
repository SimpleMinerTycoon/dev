--!nonstrict
-- ReplicatedStorage.Shared.UI.TouchLayout  [T16]
-- 터치 화면의 채굴 버튼·사이드 메뉴·입력 힌트를 Roblox 기본 점프 버튼 기준으로 상대 배치한다(UI 스펙 2.4, 결정 W3-32).
--   compute(canvasW, canvasH, s, jump, k, viewportX, viewportY)  순수 함수. 모든 값은 캔버스 dp. jump = { pos = Vector2, size = Vector2 } 또는 nil(못 찾음 -> 대체 상수).
--                              버튼·히트·사이드 메뉴·힌트·깊이 칩의 값은 UDim 오프셋(정수)에 그대로 쓰이도록 정수(크기는 짝수)로 돌려준다.
--   apply(hud, source, opts?)  hud = Hud ScreenGui. 점프 버튼을 PlayerGui:FindFirstChild('JumpButton', true)로 찾고(우리 트리가 아니라 재귀 검색),
--                              생기거나 움직일 때·캔버스 크기·입력 모드·설정 ButtonScale 이 바뀔 때 다시 놓는다. 입력 모드가 Touch 가 아니면 쓰지 않는다.
--   refresh()  지금 값으로 다시 놓는다.
-- 이 모듈이 쓰는 속성: ActionButton 의 Size·Position·AnchorPoint 와 그 HitArea 의 Size, SideMenu 와 TouchHint 의 AnchorPoint·Position, DepthChip 의 Position(가로 비킴만)(입력 모드가 Touch 일 때만).
-- PC·패드의 SideMenu 위치는 HudController 가 놓는다. 읽는 설정 속성은 Setting_ButtonScale 하나뿐이다(결정 W3-33의 예외).

local Players = game:GetService("Players")

local TouchLayout = {}

-- 시험용 이음매(Edit 자체 점검만 쓴다): names
TouchLayout._deps = nil

-- UI 스펙 2.4·4.1: 점프 버튼 기준 상대 배치. 값은 모두 dp.
local ACTION_VISUAL, ACTION_HIT = 104, 128
local ACTION_GAP_X, ACTION_GAP_Y = 12, 6 -- 시각 가장자리와 점프 버튼 왼쪽 12, 아래 가장자리는 점프 버튼 아래 - 6
local SIDE_W, SIDE_H, SIDE_RIGHT, SIDE_GAP = 56, 132, 12, 16
local HINT_W, HINT_H, HINT_GAP = 130, 30, 16
local DEPTH_W, DEPTH_H, DEPTH_BOTTOM = 200, 24, 10 -- 4.1 DepthChip(가운데 아래). k = 1.2 에서 히트와 겹치면 왼쪽으로 비킨다
-- 점프 버튼을 못 찾았을 때의 대체 상수(px). 큰 화면 판정은 min(뷰포트 X, Y) >= 500 (UI 스펙 2.4, 10.5의 가정)
local SMALL = { size = 70, offR = 95, offB = 90 }
local BIG = { size = 120, offR = 170, offB = 210 }
local BIG_MIN_SIDE = 500
-- 설정 ButtonScale 정수 코드 -> 배율 (UI 스펙 5.9: 0 보통 1.0, 1 크게 1.2)
local SCALE_BY_CODE = { [0] = 1.0, [1] = 1.2 }

function TouchLayout.scaleFor(code)
	return SCALE_BY_CODE[code] or 1.0
end

function TouchLayout.compute(canvasW, canvasH, s, jump, k, viewportX, viewportY)
	k = if type(k) == "number" and k > 0 then k else 1
	local jx, jy, jw, jh
	local fallback = false
	if jump ~= nil and jump.pos ~= nil and jump.size ~= nil then
		jx, jy, jw, jh = jump.pos.X, jump.pos.Y, jump.size.X, jump.size.Y
	else
		fallback = true
		local c = if math.min(viewportX or 0, viewportY or 0) >= BIG_MIN_SIDE then BIG else SMALL
		jw, jh = c.size / s, c.size / s
		jx, jy = canvasW - c.offR / s, canvasH - c.offB / s
	end
	-- UDim 의 오프셋은 정수라서 소수 값은 0 쪽으로 잘린다. 겹침 계산이 실제로 쓰이는 값과 같도록 크기는 짝수 정수, 위치는 정수로 미리 맞춘다.
	local visual = 2 * math.floor(ACTION_VISUAL * k / 2 + 1e-6)
	local cx = math.floor(jx - ACTION_GAP_X - visual / 2 + 1e-6)
	local cy = math.floor(jy + jh - ACTION_GAP_Y - visual / 2 + 1e-6)
	-- 히트가 점프 버튼 쪽으로 넘치지 않게 한다(k = 1.0은 그대로 128, k = 1.2는 문서 식이면 점프 버튼과 겹쳐서 좌우를 같이 줄인다)
	local hit = math.max(visual, 2 * math.floor(math.min(ACTION_HIT * k, 2 * (jx - cx)) / 2 + 1e-6))
	-- 깊이 칩(상시 요소)과 히트가 겹치면 칩을 겹치지 않을 만큼 왼쪽으로 민다(작은 캔버스에서 k = 1.2 일 때만 생긴다). 정수 아래쪽으로 맞춰 겹침이 남지 않게 한다.
	local depthR = canvasW / 2 + DEPTH_W / 2
	local depthT, depthB = canvasH - DEPTH_BOTTOM - DEPTH_H, canvasH - DEPTH_BOTTOM
	local hitL = cx - hit / 2
	local depthDx = 0
	if hitL < depthR and cx + hit / 2 > canvasW / 2 - DEPTH_W / 2 and cy + hit / 2 > depthT and cy - hit / 2 < depthB then
		depthDx = math.floor(hitL - depthR)
	end
	return {
		k = k,
		fallback = fallback,
		jump = { x = jx, y = jy, w = jw, h = jh },
		action = { cx = cx, cy = cy, visual = visual, hit = hit },
		side = { right = canvasW - SIDE_RIGHT, bottom = math.floor(jy - SIDE_GAP + 1e-6), w = SIDE_W, h = SIDE_H },
		hint = { cx = cx, bottom = cy - hit / 2 - HINT_GAP, w = HINT_W, h = HINT_H },
		depth = { dx = depthDx },
	}
end

-- ── 실제 배치 ──────────────────────────────────────────────
local state = nil -- { canvas, action, side, hint, source, playerGui, player, attrName }
local conns = {}
local jumpWatch = nil

local function finiteVec(v)
	return v.X == v.X and v.Y == v.Y and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6
end

local function currentScaleOf(canvas)
	local scaleObj = canvas:FindFirstChild("Scale")
	local s = if scaleObj ~= nil and scaleObj:IsA("UIScale") then scaleObj.Scale else 1
	return if s > 0 then s else 1
end

function TouchLayout.refresh()
	local st = state
	if st == nil or st.canvas.Parent == nil then
		return
	end
	if st.source.get("inputMode") ~= "Touch" then
		if st.depth ~= nil then
			st.depth.Position = UDim2.new(0.5, 0, 1, -DEPTH_BOTTOM) -- 터치가 아니면 칩은 가운데로 돌려놓는다
		end
		return
	end
	local canvas = st.canvas
	local s = currentScaleOf(canvas)
	local size = canvas.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then
		return
	end
	local canvasW, canvasH = size.X / s, size.Y / s
	local jump = nil
	local button = st.playerGui:FindFirstChild("JumpButton", true)
	if button ~= nil and button:IsA("GuiObject") and button.AbsoluteSize.X > 0 then
		local pos = (button.AbsolutePosition - canvas.AbsolutePosition) / s
		local jsize = button.AbsoluteSize / s
		if finiteVec(pos) and finiteVec(jsize) then
			jump = { pos = pos, size = jsize }
		end
	end
	local camera = workspace.CurrentCamera
	local vx = if camera ~= nil then camera.ViewportSize.X else 0
	local vy = if camera ~= nil then camera.ViewportSize.Y else 0
	local code = if st.player ~= nil then st.player:GetAttribute(st.attrName) else nil
	local r = TouchLayout.compute(canvasW, canvasH, s, jump, TouchLayout.scaleFor(code), vx, vy)

	st.action.AnchorPoint = Vector2.new(0.5, 0.5)
	st.action.Size = UDim2.fromOffset(r.action.visual, r.action.visual)
	st.action.Position = UDim2.fromOffset(r.action.cx, r.action.cy)
	local hitArea = st.action:FindFirstChild("HitArea")
	if hitArea ~= nil then
		hitArea.Size = UDim2.fromOffset(r.action.hit, r.action.hit)
	end
	st.side.AnchorPoint = Vector2.new(1, 1)
	st.side.Position = UDim2.new(1, -SIDE_RIGHT, 0, r.side.bottom)
	st.hint.AnchorPoint = Vector2.new(0.5, 1)
	st.hint.Position = UDim2.fromOffset(r.hint.cx, r.hint.bottom)
	if st.depth ~= nil then
		st.depth.Position = UDim2.new(0.5, r.depth.dx, 1, -DEPTH_BOTTOM)
	end
end

local function watchJump(button)
	if jumpWatch ~= nil then
		for _, c in ipairs(jumpWatch) do
			c:Disconnect()
		end
	end
	jumpWatch = {
		button:GetPropertyChangedSignal("AbsolutePosition"):Connect(TouchLayout.refresh),
		button:GetPropertyChangedSignal("AbsoluteSize"):Connect(TouchLayout.refresh),
	}
end

function TouchLayout.apply(hud, source, opts)
	if state ~= nil then
		TouchLayout.refresh()
		return
	end
	local canvas = hud:FindFirstChild("Canvas")
	local action = if canvas ~= nil then canvas:FindFirstChild("ActionButton") else nil
	local side = if canvas ~= nil then canvas:FindFirstChild("SideMenu") else nil
	local hint = if canvas ~= nil then canvas:FindFirstChild("TouchHint") else nil
	local depth = if canvas ~= nil then canvas:FindFirstChild("DepthChip") else nil
	if action == nil or side == nil or hint == nil then
		warn("[SMT][TouchLayout] Hud 요소를 찾지 못했다")
		return
	end
	local player = if opts ~= nil and opts.player ~= nil then opts.player else Players.LocalPlayer
	local playerGui = if opts ~= nil and opts.playerGui ~= nil then opts.playerGui else hud.Parent
	local names = if TouchLayout._deps ~= nil and TouchLayout._deps.names ~= nil then TouchLayout._deps.names else require(script.Parent.Parent.Names)
	local attrName = names.Attr.SettingPrefix .. names.Setting.ButtonScale
	state = {
		canvas = canvas,
		action = action,
		side = side,
		hint = hint,
		depth = depth,
		source = source,
		playerGui = playerGui,
		player = player,
		attrName = attrName,
	}
	conns[#conns + 1] = canvas:GetPropertyChangedSignal("AbsoluteSize"):Connect(TouchLayout.refresh)
	conns[#conns + 1] = canvas:GetPropertyChangedSignal("AbsolutePosition"):Connect(TouchLayout.refresh)
	local scaleObj = canvas:FindFirstChild("Scale") -- UIScaler 가 쓰는 캔버스 배율. 바뀌면 다시 놓는다(화면 크기만 바뀔 때 신호 순서와 상관없이 맞춘다, W4-71)
	if scaleObj ~= nil and scaleObj:IsA("UIScale") then
		conns[#conns + 1] = scaleObj:GetPropertyChangedSignal("Scale"):Connect(TouchLayout.refresh)
	end
	conns[#conns + 1] = source.changed("inputMode"):Connect(TouchLayout.refresh)
	conns[#conns + 1] = source.changed("userScale"):Connect(TouchLayout.refresh)
	if player ~= nil then
		conns[#conns + 1] = player:GetAttributeChangedSignal(attrName):Connect(TouchLayout.refresh)
		conns[#conns + 1] = player.CharacterAdded:Connect(function()
			task.defer(TouchLayout.refresh) -- 리스폰 뒤 터치 UI 가 다시 만들어질 수 있어 한 박자 늦게 다시 놓는다
		end)
	end
	conns[#conns + 1] = playerGui.DescendantAdded:Connect(function(d)
		if d.Name == "JumpButton" and d:IsA("GuiObject") then
			watchJump(d)
			TouchLayout.refresh()
		end
	end)
	local existing = playerGui:FindFirstChild("JumpButton", true)
	if existing ~= nil and existing:IsA("GuiObject") then
		watchJump(existing)
	end
	TouchLayout.refresh()
end

function TouchLayout.stop()
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	conns = {}
	if jumpWatch ~= nil then
		for _, c in ipairs(jumpWatch) do
			c:Disconnect()
		end
		jumpWatch = nil
	end
	state = nil
end

return TouchLayout
