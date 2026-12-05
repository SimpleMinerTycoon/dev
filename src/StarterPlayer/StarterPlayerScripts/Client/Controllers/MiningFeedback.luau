--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Controllers.MiningFeedback  [T15]
-- 채광 연출(계획 4.4, UI 스펙 5.3.2·5.4, 결정 W3 T15 (가)10~13·18). 서버에는 아무것도 보내지 않고 화면·소리만 만든다(표시만, 조건 T15-3).
--   onSwing(nodeId)                스윙 한 번: 기본 도구 슬래시(Tool 에 StringValue toolanim = Slash), 스윙 소리, ActionButton 링 펄스, F2 예측 타격 예약
--   playHit(nodeId, damage?, hpAfter?)   타격 연출: 소리·조각(칩)·노드 흔들림, damage 가 있으면 떠오르는 숫자
--   playBreak(nodeId, info)        깨짐 연출. info = { oneShot, mine, full, ordinal, position, oreId }
--   setBreakPitch(source, fn?)     파괴음 반음 오프셋 제공자(Z7). nil 이면 해제. 여러 개이면 더한다
--   setPressing(on)                MiningController 가 '대상이 있고 누르는 동안'을 알린다 → ActionButton 의 Ring 만 켜고 맥동. 끄면 아직 안 난 예측 타격을 모두 취소한다
--   impactDelay                    스윙 시작 → 곡괭이가 닿는 순간(초). MiningController 가 스윙 박자를 서버 타격 박자에 맞출 때 읽는다
-- F2(예측 타격): 스윙 프레임에 소리·칩·흔들림을 먼저 내고(IMPACT_DELAY 뒤) 내 MineHit 과 ±matchWindowMs 로 맞춘다.
--   맞으면 숫자만 더하고, 안 맞으면 그 MineHit 에서 연출을 낸다. MineHit 이 유실돼도 예측 연출은 한 번 났으니 중복·누락이 없다.
--   타격 순간 전에 손을 떼거나(setPressing(false)) 같은 노드가 아닌 쪽으로 다시 휘두르면 아직 안 난 예측은 취소한다(서버는 치지 않는다).
--   스윙보다 먼저 온 MineHit 은 연출을 내면서 기록(noteEarly)해 두고, 이어지는 스윙이 같은 타격의 예측을 또 내지 않게 맞춘다(takeEarly, VT15-12).
--   NodeBroken 보다 늦게 온 같은 노드의 내 MineHit 은 BROKEN_IGNORE_SECONDS 안이면 버린다. 한 방 컷의 숫자는 평범한 숫자가 없으면 노드 속성 MaxHp 를 쓴다(VT15-13).
--   마지막 일격(NodeBroken, 내 것)의 히트스톱은 hitStopMaxMs 이하이고 캐릭터 물리를 멈추지 않는다(재생 중인 애니메이션 속도만 잠깐 0).
-- F3(한 방 풀 연출): 속성 OneHitCount 와 NodeBroken 의 도착 순서에 기대지 않고 로컬로 센다. 순서 번호 = max(내가 센 수 + 1, 속성값).
--   번호가 Config.Play.Fx.oneHitFullCount(3) 이하이면 풀 연출(화면 플래시 HudFx.ScreenFlash 포함), 아니면 짧은 팝. 첫 한 번은 토스트도 띄운다.
--   풀 연출의 떠오르는 글자는 UI 스펙 5.4 대로 '-8'(Display 26 Gold) + '한 방!'(Bold 16)이다. 같은 일격의 평범한 숫자는 걷어 내고 이 글자 하나만 남긴다.
-- ActionButton 은 직계 자식 Ring 하나만 만진다(W3-37). 월드 GUI World_FloatText 풀 8개는 PlayerGui 직속 BillboardGui 이고 BillboardGui 바로 아래에
--   Scale(UIScale)을 두기만 한다(UIScaler 가 그 값을 쓴다). Root 는 오프셋 크기라 배율이 가운데에서 커지고 오프셋(좌우 흔들림·떠오르는 거리)도 같이 커진다.
-- 연출 파트(떠오르는 숫자의 닻)는 Workspace.ClientFx 안에만 두고 물리를 모두 끈다. 난수는 math.random.
-- 시험용 이음매(Edit 자체 점검만 쓴다): MiningFeedback._deps = { names, config, theme, strings, format, net, sfx, player, playerGui, fxRoot, tweenService, now, delay, peers },
--   _newMatcher, _newOneHit, _buildFloatPool, _hitStopSeconds

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Core = script.Parent.Parent.Core
local UIState = require(Core.UIState)
local DebrisPool = require(script.Parent.DebrisPool)
local TargetSelector = require(script.Parent.TargetSelector)

local MiningFeedback = {}
MiningFeedback.Name = "MiningFeedback"
MiningFeedback.Order = 36
MiningFeedback._deps = nil

-- 연출 상수. Config 에 없는 값이라 여기 지역 상수로 둔다(UI 스펙 절 번호를 적는다).
local IMPACT_DELAY = 0.15 -- 스윙 시작 → 곡괭이가 닿는 순간(초). 서버 첫 타격 지연과 같은 박자다(계획 T12 절 14).
MiningFeedback.impactDelay = IMPACT_DELAY
local SHAKE_STEP = 0.03 -- 노드 흔들림 한 걸음(초), 4걸음 (UI 스펙 5.4 '흔들림')
local SHAKE_HIT = 0.12 -- 흔들림 크기(스터드)
local SHAKE_BREAK = 0.2
local HIT_CHIPS = 2 -- 타격 한 번에 튀는 조각 수
local BREAK_CHIPS = 6
local FULL_CHIPS = 10
local HIT_STOP_MS = 80 -- 마지막 일격 히트스톱(상한은 Config.Play.Feel.hitStopMaxMs)
local FLASH_FROM = 0.55 -- 한 방 풀 연출의 화면 플래시 시작 투명도 → 1 (UI 스펙 5.4)
local FLASH_SECONDS = 0.25
local FLOAT_JITTER = 8 -- 좌우 ±8dp (UI 스펙 5.4)
local FLOAT_FULL_SECONDS = 0.9 -- 한 방 컷 숫자는 0.9초 (UI 스펙 5.4)
local FULL_MAIN_SIZE = 26 -- 한 방 컷의 '-8' 은 Display 26 Gold (UI 스펙 5.4)
local NUMBER_REPLACE_SECONDS = 0.5 -- 마지막 일격의 평범한 숫자를 한 방 컷 글자로 바꿔 줄 수 있는 시간(MineHit 과 NodeBroken 은 같은 프레임에 온다)
local BROKEN_IGNORE_SECONDS = 1 -- 깨짐 연출이 난 노드의 늦은 MineHit(NodeBroken 보다 늦게 온 UnreliableRemoteEvent)을 버리는 시간(VT15-13)
local BROKEN_KEEP_SECONDS = 2 -- 깨진 노드 기록을 지우는 시간(노드 id 는 다시 쓰지 않아서 창이 지나면 필요 없다)
local BROKEN_KEEP_MAX = 32 -- 깨진 노드 기록(brokenAt)의 건수 상한(W4-25, 조건 4a-C09). 시간으로 지운 뒤에도 넘으면 방금 적은 노드는 두고 가장 오래된 것을 지운다
local EARLY_KEEP_MAX = 8 -- 스윙보다 먼저 온 내 MineHit 기록(matcher.early)의 건수 상한(W4-25). 시간으로 지운 뒤에도 넘으면 가장 오래된 것(앞)부터 버린다
local FLOAT_GUI_SIZE = Vector2.new(180, 70)
local OTHERS_BREAK_NEAR = 30 -- 남이 깬 노드는 이 거리 안에서만 소리를 낸다(스터드)
local ANCHOR_SIZE = Vector3.new(0.2, 0.2, 0.2)
local SOUND_ROOT = "rbxasset://sounds/"
-- 임시 효과음: Studio 설치본에 있는 rbxasset://sounds/ 파일만 쓴다(조건 T15-7). 길이는 이 PC 의 설치본 실측이다.
-- 예외 하나(W4-44·W4-50, T15-7 개정): break·break_one 은 CEO 가 고른 크리에이터 스토어 소리(1.2초)다. 주소는 아래 상수 한 줄에만 둔다.
--   이 줄은 RT-57 digits8 에 걸리는 알려진 예외다(4c 정보보안 조건 C4-A07). 숫자를 쪼개거나 바꿔 쓰지 않는다. 크기·높이는 확인 Play 에서 CEO 가 듣고 정한다.
local BREAK_SOUND_ID = "rbxassetid://9118587493"
-- 이 소리를 못 불러오면 Sfx 가 두 키를 타격음 파일의 낮은 음으로 바꾼다(옛 폭발음으로 돌아가지 않는다. W4-66 ⑧, 조건 C4-A04)
local BREAK_FALLBACK_FILE = "action_jump_land.mp3"
local BREAK_FALLBACK_PITCH = 0.9 -- 타격음(hit 1)보다 낮게, 같은 파일을 쓰는 ui_deny(0.7)·bag_full(0.6)과는 떨어지게
local SFX = {
	{ key = "swing", file = "action_get_up.mp3", volume = 0.35, pitch = 1.4 }, -- 0.58초 천 스치는 소리를 빠르게
	{ key = "hit", file = "action_jump_land.mp3", volume = 0.5, pitch = 1 }, -- 0.26초 둔탁한 착지음
	{ key = "break", id = BREAK_SOUND_ID, volume = 0.3, pitch = 1, fallback = true }, -- 1.2초 바위가 떨어져 깨지는 소리(원음 높이)
	{ key = "break_one", id = BREAK_SOUND_ID, volume = 0.45, pitch = 1, fallback = true }, -- 같은 소리를 조금 크게(한 방 컷 강조)
	{ key = "bag_add", file = "volume_slider.ogg", volume = 0.25, pitch = 1.5 }, -- 0.85초 눈금 소리를 짧고 높게
}
-- 조각 색: 노드의 Body 색을 먼저 쓰고, 없으면 광석 id 로 정한 Theme 색 이름
local ORE_CHIP_COLOR = { Stone = "Gray", Coal = "InkSoft", Copper = "Orange" }

local function dep(key, loader)
	local d = MiningFeedback._deps
	if d ~= nil and d[key] ~= nil then
		return d[key]
	end
	return loader()
end

local function names()
	return dep("names", function()
		return require(ReplicatedStorage.Shared.Names)
	end)
end

local function config()
	return dep("config", function()
		return require(ReplicatedStorage.Shared.Config)
	end)
end

local function theme()
	return dep("theme", function()
		return require(ReplicatedStorage.Shared.UI.Theme)
	end)
end

local function strings()
	return dep("strings", function()
		return require(ReplicatedStorage.Shared.Strings)
	end)
end

local function formatter()
	return dep("format", function()
		return require(ReplicatedStorage.Shared.Format)
	end)
end

local function net()
	return dep("net", function()
		return require(Core.NetClient)
	end)
end

local function sfx()
	return dep("sfx", function()
		return require(Core.Sfx)
	end)
end

local function tweenService()
	return dep("tweenService", function()
		return TweenService
	end)
end

local function localPlayer()
	return dep("player", function()
		return Players.LocalPlayer
	end)
end

local function nowSeconds()
	local d = MiningFeedback._deps
	if d ~= nil and d.now ~= nil then
		return d.now()
	end
	return os.clock()
end

-- task.delay 의 이음매(F2 타격 예약만 쓴다). 시험은 가짜 시계에 맞춘 대기열을 넣는다.
local function after(seconds, fn)
	local d = MiningFeedback._deps
	if d ~= nil and d.delay ~= nil then
		return d.delay(seconds, fn)
	end
	return task.delay(seconds, fn)
end

local function playerGui()
	local d = MiningFeedback._deps
	if d ~= nil and d.playerGui ~= nil then
		return d.playerGui
	end
	local player = localPlayer()
	if player == nil then
		return nil
	end
	return player:FindFirstChildOfClass("PlayerGui")
end

-- 남의 컨트롤러는 쓰는 자리에서 늦게 찾는다(W3-31). 없으면 nil 이고 그 기능만 건너뛴다. 기다리지 않는다.
local function peer(name)
	local d = MiningFeedback._deps
	if d ~= nil and d.peers ~= nil and d.peers[name] ~= nil then
		return d.peers[name]
	end
	local inst = script.Parent:FindFirstChild(name)
	if inst ~= nil and inst:IsA("ModuleScript") then
		local ok, module = pcall(require, inst)
		if ok then
			return module
		end
	end
	return nil
end

local function lowFx()
	return UIState.get("lowFx") == true
end

local function locale()
	return UIState.get("locale")
end

local function feel()
	local ok, value = pcall(function()
		return config().Play.Feel
	end)
	if ok and type(value) == "table" then
		return value
	end
	return { predictedImpact = true, hitStopMaxMs = 100, matchWindowMs = 250 }
end

-- ── 순수 함수: F2 맞춤, F3 세기, 히트스톱 ───────────────────────────────────────────────────

-- 예측 타격 목록. add({ nodeId, at }) 로 넣고 take(nodeId, t) 로 t 에 가장 가까운(±window 안) 안 맞춘 것 하나를 꺼내 맞춘 표시를 한다.
function MiningFeedback._newMatcher(windowSeconds)
	local matcher = { list = {} }
	function matcher.add(entry)
		entry.matched = false
		entry.played = entry.played == true
		matcher.list[#matcher.list + 1] = entry
		return entry
	end
	function matcher.take(nodeId, t)
		local best, bestGap
		for _, entry in ipairs(matcher.list) do
			if not entry.matched and entry.nodeId == nodeId then
				local gap = math.abs(entry.at - t)
				if gap <= windowSeconds and (best == nil or gap < bestGap) then
					best, bestGap = entry, gap
				end
			end
		end
		if best ~= nil then
			best.matched = true
		end
		return best
	end
	-- 오래된 항목 정리: 예측 시각에서 window 가 지난 것은 더 맞을 일이 없다
	function matcher.expire(now)
		local kept = {}
		for _, entry in ipairs(matcher.list) do
			if not entry.matched and now - entry.at <= windowSeconds then
				kept[#kept + 1] = entry
			end
		end
		matcher.list = kept
	end
	-- 아직 안 난 예측(타격 순간 전)을 모두 취소한다. 손을 떼거나 대상이 없어졌으면 서버는 치지 않는다. exceptNodeId 가 있으면 그 노드의 예측은 남긴다.
	-- 이미 난 예측(played)은 곧 올 MineHit 과 맞춰야 하므로 건드리지 않는다. 취소한 개수를 돌려준다.
	function matcher.cancelUnplayed(exceptNodeId)
		local kept = {}
		local cancelled = 0
		for _, entry in ipairs(matcher.list) do
			if not entry.played and not entry.matched and (exceptNodeId == nil or entry.nodeId ~= exceptNodeId) then
				entry.cancelled = true
				entry.matched = true
				cancelled += 1
			else
				kept[#kept + 1] = entry
			end
		end
		matcher.list = kept
		return cancelled
	end
	-- 노드가 깨졌으면 그 노드의 남은 예측은 깨짐 연출이 대신한다: 아직 안 난 예측은 취소 표시를 한다.
	function matcher.clearNode(nodeId)
		local kept = {}
		for _, entry in ipairs(matcher.list) do
			if entry.nodeId ~= nodeId then
				kept[#kept + 1] = entry
			else
				entry.matched = true
				if not entry.played then
					entry.cancelled = true
				end
			end
		end
		matcher.list = kept
	end
	-- 맞는 예측 없이 낸 내 MineHit 의 기록(VT15-12). 스윙이 시작되기 전에 MineHit 이 오면 맞출 예측 항목이 아직 없어 그 자리에서 연출을 낸다.
	-- 곧 이어지는 스윙은 같은 타격의 예측을 또 내므로, 그 MineHit 을 기록해 두었다가 스윙에서 맞춘다(noteEarly → takeEarly). 창(windowSeconds)을 지난 기록은 버린다.
	matcher.early = {}
	function matcher.noteEarly(nodeId, t)
		local kept = {}
		for _, e in ipairs(matcher.early) do
			if t - e.at <= windowSeconds then
				kept[#kept + 1] = e
			end
		end
		kept[#kept + 1] = { nodeId = nodeId, at = t }
		-- W4-25: 시간으로 지운 뒤에도 EARLY_KEEP_MAX 를 넘으면 앞(가장 오래된 것)부터 버린다. 새 기록은 늘 끝에 붙는다
		for _ = 1, #kept - EARLY_KEEP_MAX do
			table.remove(kept, 1)
		end
		matcher.early = kept
	end
	-- predictedAt 의 ±window 안이고 같은 노드인 기록 하나를 꺼내 true 를 돌려준다(없으면 false). 창을 지난 기록은 이때도 버린다.
	function matcher.takeEarly(nodeId, predictedAt)
		local kept = {}
		local found = false
		for _, e in ipairs(matcher.early) do
			if math.abs(predictedAt - e.at) <= windowSeconds then
				if not found and e.nodeId == nodeId then
					found = true
				else
					kept[#kept + 1] = e
				end
			end
		end
		matcher.early = kept
		return found
	end
	return matcher
end

-- F3: 시작 값(Start 때 OneHitCount 속성)에서 센다. 순서 번호 = max(센 수 + 1, 속성값)이라 속성이 이벤트보다 먼저 와도 늦게 와도 같다.
function MiningFeedback._newOneHit(startValue, fullCount)
	local start = if type(startValue) == "number" then startValue else 0
	local counter = { count = start, attr = start, fullCount = fullCount }
	function counter.onAttribute(value)
		if type(value) == "number" then
			counter.attr = math.max(counter.attr, value)
		end
	end
	function counter.onOneShot()
		local ordinal = math.max(counter.count + 1, counter.attr)
		counter.count = ordinal
		return ordinal, ordinal <= counter.fullCount
	end
	return counter
end

-- 히트스톱 길이(초): 요청(ms)을 Config.Play.Feel.hitStopMaxMs 로 자른다.
function MiningFeedback._hitStopSeconds(requestMs, maxMs)
	local limit = if type(maxMs) == "number" and maxMs > 0 then maxMs else 0
	local ms = math.clamp(tonumber(requestMs) or 0, 0, limit)
	return ms / 1000
end

-- ── 상태 ────────────────────────────────────────────────────────────────────────────────

local matcher = nil
local oneHit = nil
local myUserId = nil
local breakPitch = {} -- source -> fn
local floatPool = {}
local floatNext = 1
local ringTween = nil
local ringPressing = false
local pulseDone = false
local lastNumber = nil -- 마지막으로 낸 평범한 타격 숫자 { nodeId, damage, at, item, token }. 같은 일격이 한 방 컷이면 이 숫자를 걷어 내고 '-8 + 한 방!' 하나를 띄운다
local brokenAt = {} -- [nodeId] = 깨짐 연출을 낸 시각(남이 깬 노드도). 같은 노드의 늦은 내 MineHit 을 버리는 데 쓴다(VT15-13). BROKEN_KEEP_SECONDS 가 지난 것은 지운다
local frozen = nil
local started = false
local connections = {}

local function matchWindow()
	return (tonumber(feel().matchWindowMs) or 250) / 1000
end

local function getMatcher()
	if matcher == nil then
		matcher = MiningFeedback._newMatcher(matchWindow())
	end
	return matcher
end

-- ── 월드 GUI 도우미 ─────────────────────────────────────────────────────────────────────────

local function newLabel(parent, name, size, fontFace, color)
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Text = ""
	label.TextSize = size
	label.FontFace = fontFace
	label.TextColor3 = color
	label.TextWrapped = false
	label.Active = false
	label.AutoLocalize = false -- 글자는 Strings 엔진이 정한다(UI 스펙 3.4). 엔진의 자동 번역이 덮어쓰지 않게 한다
	label.Parent = parent
	return label
end

local function textStroke(label, thickness, color)
	local stroke = Instance.new("UIStroke")
	stroke.Name = "Stroke"
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Parent = label
	return stroke
end

-- 연출 파트 하나(떠오르는 숫자가 붙는 닻). 만들 때 부모 지정 전에 물리를 모두 끈다(조건 T15-5).
local function makeAnchor(root)
	local part = Instance.new("Part")
	part.Name = "FloatAnchor"
	part.Size = ANCHOR_SIZE
	part.Transparency = 1
	part.CastShadow = false
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Massless = true
	part.Parent = root
	return part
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

-- World_FloatText 풀(8개, 모두 같은 이름). PlayerGui 직속 BillboardGui + 닻 파트. BillboardGui 바로 아래에 Scale(UIScale)을 두고 값은 쓰지 않는다(UIScaler 몫, VT15-2).
-- Root 는 오프셋 크기(가운데 기준)라 배율 s 가 들어가면 Root·글자·좌우 흔들림·떠오르는 거리가 모두 가운데에서 s 배가 된다.
local function buildFloat(guiParent, anchorRoot)
	local T = theme()
	local anchor = makeAnchor(anchorRoot)
	local gui = Instance.new("BillboardGui")
	gui.Name = "World_FloatText"
	gui.Size = UDim2.fromOffset(FLOAT_GUI_SIZE.X, FLOAT_GUI_SIZE.Y)
	gui.AlwaysOnTop = true
	gui.MaxDistance = 90
	gui.LightInfluence = 0
	gui.Active = false
	gui.AutoLocalize = false
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.Adornee = anchor
	local scale = Instance.new("UIScale")
	scale.Name = "Scale"
	scale.Parent = gui
	local root = Instance.new("Frame")
	root.Name = "Root"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromOffset(FLOAT_GUI_SIZE.X, FLOAT_GUI_SIZE.Y)
	root.BackgroundTransparency = 1
	root.Active = false
	root.Parent = gui
	local main = newLabel(root, "Main", T.Type.Number.Size, T.Font.Display, T.Colors.White)
	main.AnchorPoint = Vector2.new(0.5, 0.5)
	main.Position = UDim2.fromScale(0.5, 0.4)
	main.Size = UDim2.new(1, 0, 0, 34)
	local mainStroke = textStroke(main, T.Shape.TextStrokeBig, T.Colors.Ink)
	local sub = newLabel(root, "Sub", T.Type.Label.Size, T.Font.Bold, T.Colors.Gold)
	sub.AnchorPoint = Vector2.new(0.5, 0.5)
	sub.Position = UDim2.new(0.5, 0, 0.4, 28)
	sub.Size = UDim2.new(1, 0, 0, 22)
	sub.Visible = false
	local subStroke = textStroke(sub, T.Shape.TextStroke, T.Colors.Ink)
	gui.Parent = guiParent
	return {
		gui = gui,
		anchor = anchor,
		root = root,
		scale = scale,
		main = main,
		mainStroke = mainStroke,
		sub = sub,
		subStroke = subStroke,
		busy = false,
		token = 0,
		tweens = nil,
	}
end

function MiningFeedback._buildFloatPool(guiParent, anchorRoot, count)
	local pool = {}
	for i = 1, count do
		pool[i] = buildFloat(guiParent, anchorRoot)
	end
	return pool
end

local function cancelTweens(list)
	if list == nil then
		return
	end
	for _, tween in ipairs(list) do
		pcall(function()
			tween:Cancel()
		end)
	end
end

local function acquireFloat()
	local count = #floatPool
	if count == 0 then
		return nil
	end
	for offset = 0, count - 1 do
		local index = (floatNext - 1 + offset) % count + 1
		local item = floatPool[index]
		if not item.busy then
			floatNext = index % count + 1
			return item
		end
	end
	-- 동시에 풀 크기를 넘지 않는다(UI 스펙 5.4): 가장 오래된 것을 다시 쓴다
	local item = floatPool[floatNext]
	floatNext = floatNext % count + 1
	return item
end

-- 떠오르는 숫자 한 개(쓴 풀 항목을 돌려준다. 풀이 비었으면 nil).
-- style: 'hit'(일반 타격), 'one'(한 방 컷: Main = '-8' Display 26 Gold, Sub = '한 방!' Bold 16), 'oneText'(한 방 컷인데 데미지를 모를 때: '한 방!' Bold 26 Gold만),
--   'pop'(짧은 한 방), 'kg'(획득)
local function showFloat(worldPosition, text, subText, style)
	local item = acquireFloat()
	if item == nil then
		return nil
	end
	local T = theme()
	local M = T.Motion.Float
	local low = lowFx()
	local scaleTime = if low then T.Motion.LowFxTimeScale else 1
	local fullCut = style == "one" or style == "oneText"
	local seconds = (if fullCut then FLOAT_FULL_SECONDS else M.Tween.Time) * scaleTime
	local rise = (if low then M.Rise * 0.5 else M.Rise)
	local fade = M.FadeTime * scaleTime
	cancelTweens(item.tweens)
	item.token += 1
	local token = item.token
	item.busy = true
	local jitter = math.random(-FLOAT_JITTER, FLOAT_JITTER)
	item.anchor.CFrame = CFrame.new(worldPosition)
	item.root.Position = UDim2.new(0.5, jitter, 0.5, 0)
	local mainColor, mainSize, mainFont = T.Colors.White, T.Type.Number.Size, T.Font.Display
	if style == "one" then
		mainColor, mainSize = T.Colors.Gold, FULL_MAIN_SIZE
	elseif style == "oneText" then
		mainColor, mainSize, mainFont = T.Colors.Gold, FULL_MAIN_SIZE, T.Font.Bold -- 글자는 Display(숫자·영문 전용)로 그리지 않는다
	elseif style == "pop" then
		mainColor, mainSize, mainFont = T.Colors.Gold, T.Type.Label.Size, T.Font.Bold
	elseif style == "kg" then
		mainSize, mainFont = 14, T.Font.Bold
	elseif style == "hit" then
		mainSize = 18
	end
	item.main.Text = text
	item.main.TextColor3 = mainColor
	item.main.TextSize = mainSize
	item.main.FontFace = mainFont
	item.main.TextTransparency = 0
	item.mainStroke.Transparency = 0
	if subText ~= nil and subText ~= "" then
		item.sub.Text = subText
		item.sub.TextTransparency = 0
		item.subStroke.Transparency = 0
		item.sub.Visible = true
	else
		item.sub.Visible = false
	end
	item.gui.Enabled = true
	local ts = tweenService()
	local move = ts:Create(item.root, TweenInfo.new(seconds, M.Tween.Style, M.Tween.Direction), {
		Position = UDim2.new(0.5, jitter, 0.5, -rise),
	})
	local fadeInfo = TweenInfo.new(fade, Enum.EasingStyle.Linear, Enum.EasingDirection.Out, 0, false, math.max(0, seconds - fade))
	local fadeMain = ts:Create(item.main, fadeInfo, { TextTransparency = 1 })
	local fadeMainStroke = ts:Create(item.mainStroke, fadeInfo, { Transparency = 1 })
	item.tweens = { move, fadeMain, fadeMainStroke }
	if item.sub.Visible then
		item.tweens[#item.tweens + 1] = ts:Create(item.sub, fadeInfo, { TextTransparency = 1 })
		item.tweens[#item.tweens + 1] = ts:Create(item.subStroke, fadeInfo, { Transparency = 1 })
	end
	for _, tween in ipairs(item.tweens) do
		tween:Play()
	end
	task.delay(seconds + 0.05, function()
		if item.token == token then
			item.busy = false
			item.gui.Enabled = false
		end
	end)
	return item
end

-- 쓰고 있던 풀 항목을 바로 거둔다(token 이 같을 때만: 그 사이 다른 숫자가 이 항목을 다시 썼으면 건드리지 않는다).
local function hideFloat(item, token)
	if item == nil or item.token ~= token then
		return
	end
	cancelTweens(item.tweens)
	item.token += 1
	item.busy = false
	item.gui.Enabled = false
end

-- 평범한 타격 숫자('-4', Display 18 White)를 띄우고 기억한다. 같은 일격이 한 방 컷이면 playBreak 가 이 숫자를 걷어 내고 '-8 + 한 방!' 하나를 띄운다.
local function showHitNumber(position, record, nodeId, damage)
	local halfY = if record ~= nil and record.half ~= nil then record.half.Y else 1
	local item = showFloat(position + Vector3.new(0, halfY + 0.8, 0), "-" .. formatter().dps(damage), nil, "hit")
	lastNumber = {
		nodeId = nodeId,
		damage = damage,
		at = nowSeconds(),
		item = item,
		token = if item ~= nil then item.token else nil,
	}
end

-- 방금 낸 평범한 숫자가 이 노드의 마지막 일격이면 걷어 내고 그 데미지를 돌려준다(없으면 nil).
local function takeLastNumber(nodeId)
	local last = lastNumber
	lastNumber = nil
	if last == nil or last.nodeId ~= nodeId or nowSeconds() - last.at > NUMBER_REPLACE_SECONDS then
		return nil
	end
	hideFloat(last.item, last.token)
	return last.damage
end

-- ── 효과 하나하나 ───────────────────────────────────────────────────────────────────────────

local function character()
	local player = localPlayer()
	return player and player.Character
end

local function humanoid()
	local char = character()
	return char and char:FindFirstChildOfClass("Humanoid")
end

-- 기본 Animate 가 읽는 스윙 신호: 장착한 Tool 에 StringValue(toolanim = Slash). Animate 가 읽고 치운다(남으면 1초 뒤 지운다). 새 애니메이션 에셋은 없다.
local function triggerSlash()
	local char = character()
	local tool = char and char:FindFirstChild("Pickaxe")
	if tool == nil or not tool:IsA("Tool") or tool:FindFirstChild("Handle") == nil then
		return false
	end
	local signal = Instance.new("StringValue")
	signal.Name = "toolanim"
	signal.Value = "Slash"
	signal.Parent = tool
	Debris:AddItem(signal, 1)
	return true
end

local function chipColor(record, oreId)
	local T = theme()
	if record ~= nil and record.chipColor ~= nil then
		return record.chipColor
	end
	local color = nil
	if record ~= nil and record.model ~= nil then
		local body = record.model:FindFirstChild("Body")
		if body ~= nil and body:IsA("BasePart") then
			color = body.Color
		end
	end
	if color == nil then
		local key = ORE_CHIP_COLOR[oreId] or "Gray"
		color = T.Colors[key] or T.Colors.Gray
	end
	if record ~= nil then
		record.chipColor = color
	end
	return color
end

local function nodePosition(nodeId, fallback)
	local record = TargetSelector.getRecord(nodeId)
	if record ~= nil and record.cframe ~= nil then
		return record.cframe.Position, record
	end
	return fallback, record
end

local function shakeNode(record, strength)
	if record == nil or record.basePivot == nil or lowFx() then
		return
	end
	local model = record.model
	if model.Parent == nil then
		return
	end
	record.shakeToken = (record.shakeToken or 0) + 1
	local token = record.shakeToken
	local base = record.basePivot
	local dir = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5)
	if dir.Magnitude < 0.1 then
		dir = Vector3.new(1, 0, 0)
	end
	dir = dir.Unit * strength
	local offsets = { dir, dir * -0.7, dir * 0.4, Vector3.zero }
	for i, offset in ipairs(offsets) do
		task.delay((i - 1) * SHAKE_STEP, function()
			if record.shakeToken ~= token or model.Parent == nil then
				return
			end
			pcall(function()
				model:PivotTo(base + offset)
			end)
		end)
	end
end

local function pitchOffset()
	local total = 0
	for _, fn in pairs(breakPitch) do
		local ok, value = pcall(fn)
		if ok and type(value) == "number" then
			total += value
		end
	end
	return total
end

local function restoreFrozen()
	local f = frozen
	frozen = nil
	if f == nil then
		return
	end
	for track, speed in pairs(f) do
		pcall(function()
			track:AdjustSpeed(speed)
		end)
	end
end

-- 히트스톱: 재생 중인 애니메이션 속도만 잠깐 0 으로 한다. 위치·속도·Anchored 같은 캐릭터 물리는 건드리지 않는다(조건 T15-4).
local function hitStop(requestMs)
	if lowFx() then
		return
	end
	local seconds = MiningFeedback._hitStopSeconds(requestMs, feel().hitStopMaxMs)
	if seconds <= 0 then
		return
	end
	local hum = humanoid()
	local animator = hum and hum:FindFirstChildOfClass("Animator")
	if animator == nil then
		return
	end
	restoreFrozen()
	local saved = {}
	local ok = pcall(function()
		for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
			saved[track] = track.Speed
			track:AdjustSpeed(0)
		end
	end)
	if not ok then
		restoreFrozen()
		return
	end
	frozen = saved
	task.delay(seconds, function()
		if frozen == saved then
			restoreFrozen()
		end
	end)
end

local function screenFlash()
	if lowFx() then
		return
	end
	local gui = playerGui()
	local hudFx = gui and gui:FindFirstChild("HudFx")
	local canvas = hudFx and hudFx:FindFirstChild("Canvas")
	local flash = canvas and canvas:FindFirstChild("ScreenFlash")
	if flash == nil then
		return
	end
	flash.BackgroundTransparency = FLASH_FROM
	local tween = tweenService():Create(flash, TweenInfo.new(FLASH_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})
	tween:Play()
end

-- ── ActionButton 의 Ring(직계 자식만, W3-37) ────────────────────────────────────────────────

local function findRing()
	local gui = playerGui()
	local hud = gui and gui:FindFirstChild("Hud")
	local canvas = hud and hud:FindFirstChild("Canvas")
	local button = canvas and canvas:FindFirstChild("ActionButton")
	return button and button:FindFirstChild("Ring")
end

local function cancelRingTween()
	local tween = ringTween
	ringTween = nil
	if tween ~= nil then
		pcall(function()
			tween:Cancel()
		end)
	end
end

local function ringBase(ring)
	-- 가운데를 기준으로 크기가 변하게 한다(Ring 은 T15 소유라 이 두 줄을 바꿔도 된다).
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.fromScale(0.5, 0.5)
end

local function startPulse(ring)
	cancelRingTween()
	ring.Size = UDim2.fromScale(1, 1)
	if lowFx() then
		return -- 이펙트 줄이기: 맥동 없이 정적 강조
	end
	local M = theme().Motion.Pulse
	-- Pulse 는 1→1.06→1 이 1.0초이므로 한 방향 0.5초 + 되돌림으로 만들고, 3번 뒤 정적 강조로 남긴다.
	local tween = tweenService():Create(
		ring,
		TweenInfo.new(M.Tween.Time * 0.5, M.Tween.Style, M.Tween.Direction, (M.Repeats or 3) - 1, true),
		{ Size = UDim2.fromScale(M.Scale, M.Scale) }
	)
	ringTween = tween
	tween:Play()
end

function MiningFeedback.setPressing(on)
	ringPressing = on == true
	if not ringPressing and matcher ~= nil then
		-- 손을 뗐거나 대상이 없어졌다: 타격 순간 전의 예측은 서버가 치지 않는다(MineStop 이 먼저 간다). 이미 난 예측은 곧 올 MineHit 과 맞춘다.
		matcher.cancelUnplayed()
	end
	local ring = findRing()
	if ring == nil then
		return
	end
	if ringPressing then
		ringBase(ring)
		ring.Visible = true
		startPulse(ring)
	else
		cancelRingTween()
		ring.Visible = false
		ring.Size = UDim2.fromScale(1, 1)
	end
end

-- 스윙마다 Ring 만 1.0 → 1.12 → 1.0 (시간·이징은 Theme.Motion.Tap 의 Press·Release)
local function ringSwingPulse()
	if not ringPressing or lowFx() then
		return
	end
	local ring = findRing()
	if ring == nil then
		return
	end
	local Tap = theme().Motion.Tap
	local ts = tweenService()
	cancelRingTween()
	ring.Size = UDim2.fromScale(1, 1)
	local up = ts:Create(ring, TweenInfo.new(Tap.Press.Time, Tap.Press.Style, Tap.Press.Direction), { Size = UDim2.fromScale(1.12, 1.12) })
	local down = ts:Create(ring, TweenInfo.new(Tap.Release.Time, Tap.Release.Style, Tap.Release.Direction), { Size = UDim2.fromScale(1, 1) })
	ringTween = up
	up:Play()
	task.delay(Tap.Press.Time, function()
		if ringTween == up then
			ringTween = down
			down:Play()
		end
	end)
end

-- ── 공개 연출 ───────────────────────────────────────────────────────────────────────────────

function MiningFeedback.playHit(nodeId, damage, _hpAfter)
	local S = sfx()
	local position, record = nodePosition(nodeId, nil)
	S.play("hit")
	if position ~= nil then
		DebrisPool.burst(position, HIT_CHIPS, chipColor(record, nil))
		shakeNode(record, SHAKE_HIT)
		if type(damage) == "number" then
			showHitNumber(position, record, nodeId, damage)
		end
	end
end

-- info = { oneShot, mine, full, ordinal, position, oreId }
function MiningFeedback.playBreak(nodeId, info)
	info = info or {}
	local S = sfx()
	local position, record = nodePosition(nodeId, info.position)
	getMatcher().clearNode(nodeId)
	-- VT15-13: 깨졌음을 적는다(남이 깬 노드도). 위치를 모를 때도 늦은 MineHit 을 막으려고 position 검사보다 앞에 둔다. 오래된 기록은 지운다.
	if nodeId ~= nil and nodeId == nodeId then -- W4-27 ①(VFA-1): nil·NaN 은 표 키가 될 수 없어 기록만 건너뛴다. 아래 정리·상한과 연출은 그대로 돈다
		brokenAt[nodeId] = nowSeconds()
	end
	local count, oldestId, oldestAt = 0, nil, nil
	for id, at in pairs(brokenAt) do
		if nowSeconds() - at > BROKEN_KEEP_SECONDS then
			brokenAt[id] = nil
		else
			count += 1
			if id ~= nodeId and (oldestAt == nil or at < oldestAt) then
				oldestId, oldestAt = id, at
			end
		end
	end
	-- W4-25: 시간으로 지운 뒤에도 BROKEN_KEEP_MAX 를 넘으면 방금 적은 노드는 두고 가장 오래된 기록 하나를 지운다(기록은 위 한 줄에서만 하나씩 늘어 한 번이면 상한 안으로 돌아온다. nodeId 가 nil·NaN 이면 늘지 않아 지우지 않는다)
	if count > BROKEN_KEEP_MAX and oldestId ~= nil then
		brokenAt[oldestId] = nil
	end
	if position == nil then
		return
	end
	local mine = info.mine == true
	local full = mine and info.oneShot == true and info.full == true
	if not mine then
		-- 남이 깬 노드: 가까울 때만 소리를 내고 조각만 튀긴다
		local char = character()
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if hrp ~= nil and (hrp.Position - position).Magnitude <= OTHERS_BREAK_NEAR then
			S.play("break", { pitchSemitones = pitchOffset() })
		end
		DebrisPool.burst(position, BREAK_CHIPS // 2, chipColor(record, info.oreId))
		return
	end
	S.play(if full then "break_one" else "break", { pitchSemitones = pitchOffset() })
	DebrisPool.burst(position, if full then FULL_CHIPS else BREAK_CHIPS, if full then theme().Colors.Gold else chipColor(record, info.oreId))
	shakeNode(record, SHAKE_BREAK)
	hitStop(HIT_STOP_MS)
	if info.oneShot == true then
		local up = Vector3.new(0, (if record ~= nil and record.half ~= nil then record.half.Y else 1) + 1.2, 0)
		local oneHitText = strings().get("mine.one_hit", nil, locale())
		if full then
			-- UI 스펙 5.4: '-8'(Display 26 Gold) + '한 방!'(Bold 16) 하나. 같은 일격의 평범한 숫자는 걷어 낸다. 데미지를 모르면 글자만(Bold).
			local damage = takeLastNumber(nodeId)
			-- VT15-13: MineHit 이 NodeBroken 보다 늦게 와서 평범한 숫자가 아직 없으면 노드 속성 MaxHp 를 쓴다(한 방이면 준 데미지 = MaxHp, 서버 applied 와 같다).
			if damage == nil and record ~= nil and record.model ~= nil then
				local ok, maxHp = pcall(function()
					return record.model:GetAttribute(names().Attr.MaxHp)
				end)
				if ok and type(maxHp) == "number" and maxHp > 0 then
					damage = maxHp
				end
			end
			if damage ~= nil then
				showFloat(position + up, "-" .. formatter().dps(damage), oneHitText, "one")
			else
				showFloat(position + up, oneHitText, nil, "oneText")
			end
			screenFlash()
		else
			showFloat(position + up, oneHitText, nil, "pop")
		end
		if info.ordinal == 1 then
			local toast = peer("ToastController")
			if toast ~= nil and type(toast.show) == "function" then
				pcall(toast.show, "info", "mine.one_hit")
			end
		end
	end
end

-- 스윙 한 번. 스윙 프레임에 소리·애니메이션을 먼저 내고, 곡괭이가 닿는 순간(IMPACT_DELAY 뒤)의 타격 연출을 예약한다(F2).
function MiningFeedback.onSwing(nodeId)
	triggerSlash()
	sfx().play("swing")
	ringSwingPulse()
	if feel().predictedImpact ~= true then
		return
	end
	local m = getMatcher()
	local now = nowSeconds()
	m.expire(now)
	m.cancelUnplayed(nodeId) -- 다른 노드를 향한 아직 안 난 예측은 서버가 치지 않는다
	local entry = m.add({ nodeId = nodeId, at = now + IMPACT_DELAY, played = false, cancelled = false })
	if m.takeEarly(nodeId, entry.at) then
		-- 이 스윙의 타격이 스윙보다 먼저 온 MineHit 으로 이미 났다(VT15-12): 예측을 또 내지 않는다
		entry.matched = true
		entry.cancelled = true
	end
	after(IMPACT_DELAY, function()
		if entry.cancelled then
			return -- 그 사이 MineHit 이 와서 거기서 연출을 냈거나, 노드가 깨져 깨짐 연출이 대신했다, 손을 뗐다
		end
		entry.played = true
		MiningFeedback.playHit(nodeId)
	end)
end

function MiningFeedback.setBreakPitch(source, fn)
	if type(source) ~= "string" then
		return
	end
	if type(fn) == "function" then
		breakPitch[source] = fn
	else
		breakPitch[source] = nil
	end
end

-- ── 서버 이벤트 ─────────────────────────────────────────────────────────────────────────────

-- 내 MineHit: 예측 연출과 맞으면 숫자만 더하고, 맞는 예측이 없으면 지금 연출을 낸다.
local function onMineHit(nodeId, damage, hpAfter, byUserId)
	if byUserId ~= myUserId then
		return -- 남의 타격은 HP 바(NodeUi)와 조준 벌점(TargetSelector)만 쓴다
	end
	-- VT15-13: 방금 깨져 깨짐 연출이 난 노드의 늦은 MineHit(NodeBroken 보다 늦게 온 것)은 버린다. 소리·조각·숫자가 두 번 나지 않게 한다.
	local brokenTime = brokenAt[nodeId]
	if brokenTime ~= nil and nowSeconds() - brokenTime < BROKEN_IGNORE_SECONDS then
		return
	end
	local entry = nil
	if feel().predictedImpact == true then
		entry = getMatcher().take(nodeId, nowSeconds())
	end
	if entry ~= nil and entry.played then
		local position, record = nodePosition(nodeId, nil)
		if position ~= nil and type(damage) == "number" and record ~= nil and record.half ~= nil then
			showHitNumber(position, record, nodeId, damage)
		end
	else
		-- 예측이 아직 안 났거나(예약을 취소한다) 맞는 예측이 없다: 지금 낸다
		if entry ~= nil then
			entry.cancelled = true
		elseif feel().predictedImpact == true then
			-- VT15-12: 맞는 예측 없이 낸 MineHit 이다. 곧 오는 스윙의 예측이 같은 타격을 또 내지 않게 기록한다(onSwing 의 takeEarly).
			getMatcher().noteEarly(nodeId, nowSeconds())
		end
		MiningFeedback.playHit(nodeId, damage, hpAfter)
	end
end

local function onNodeBroken(nodeId, oreId, _grade, oneShot, byUserId, position)
	local mine = byUserId == myUserId
	local ordinal, full = nil, false
	if mine and oneShot == true and oneHit ~= nil then
		ordinal, full = oneHit.onOneShot()
	end
	MiningFeedback.playBreak(nodeId, {
		oneShot = oneShot == true,
		mine = mine,
		full = full,
		ordinal = ordinal,
		position = position,
		oreId = oreId,
	})
end

local function onOreGained(oreId, count, _bagKg, _bagCapacity)
	sfx().play("bag_add")
	local ok, weight = pcall(function()
		return config().ById.Ore[oreId].weight
	end)
	local char = character()
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if ok and type(weight) == "number" and type(count) == "number" and hrp ~= nil then
		showFloat(hrp.Position + Vector3.new(0, 3.6, 0), "+" .. formatter().kg(weight * count) .. "kg", nil, "kg")
	end
end

function MiningFeedback.Init()
	local Names = names()
	local S = sfx()
	local N = net()
	for _, def in ipairs(SFX) do
		local fallback = nil
		if def.fallback == true then
			fallback = { id = SOUND_ROOT .. BREAK_FALLBACK_FILE, volume = def.volume, pitch = BREAK_FALLBACK_PITCH }
		end
		S.register(def.key, def.id or (SOUND_ROOT .. def.file), { volume = def.volume, pitch = def.pitch, fallback = fallback })
	end
	N.on(Names.Remote.MineHit, onMineHit)
	N.on(Names.Remote.NodeBroken, onNodeBroken)
	N.on(Names.Remote.OreGained, onOreGained)
end

function MiningFeedback.Start()
	if started then
		return
	end
	started = true
	local Names = names()
	local player = localPlayer()
	myUserId = if player ~= nil then player.UserId else nil
	local fullCount = config().Play.Fx.oneHitFullCount
	local startValue = if player ~= nil then player:GetAttribute(Names.Attr.OneHitCount) else 0
	oneHit = MiningFeedback._newOneHit(startValue, fullCount)
	if player ~= nil then
		connections[#connections + 1] = player:GetAttributeChangedSignal(Names.Attr.OneHitCount):Connect(function()
			oneHit.onAttribute(player:GetAttribute(Names.Attr.OneHitCount))
		end)
	end
	local gui = playerGui()
	if gui ~= nil then
		floatPool = MiningFeedback._buildFloatPool(gui, fxRoot(), config().Play.Fx.floatTextPool)
	end
	-- 이펙트 줄이기를 켜면 돌고 있는 링 맥동을 정적으로 바꾼다
	connections[#connections + 1] = UIState.changed("lowFx"):Connect(function()
		if ringPressing then
			MiningFeedback.setPressing(true)
		end
	end)
end

-- 시험용 이음매 ---------------------------------------------------------------------------------
MiningFeedback._onMineHit = onMineHit
MiningFeedback._onNodeBroken = onNodeBroken
MiningFeedback._onOreGained = onOreGained
MiningFeedback._triggerSlash = triggerSlash
MiningFeedback._showFloat = showFloat

function MiningFeedback._setState(state)
	myUserId = state.myUserId
	oneHit = state.oneHit
	floatPool = state.floatPool or floatPool
end

function MiningFeedback._reset()
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	connections = {}
	cancelRingTween()
	restoreFrozen()
	matcher, oneHit, myUserId, lastNumber = nil, nil, nil, nil
	brokenAt = {}
	breakPitch, floatPool, floatNext = {}, {}, 1
	ringPressing, started = false, false
end

return MiningFeedback
