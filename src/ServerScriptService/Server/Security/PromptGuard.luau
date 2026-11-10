--!nonstrict
-- PromptGuard · ProximityPrompt 서버 규칙 (서버 전용, 계획 4.4 '보안', 기준서 SB-RM-12·§2.4)
--
-- 프롬프트의 서버 이벤트도 리모트와 같은 규칙으로 받는다. 공식 문서 기준으로 프롬프트는 어느 거리에서든 발동시킬 수 있고
-- Triggered 만 서버 거리 검사가 있으며 홀드 시작·끝 이벤트에는 없다. 그래서 서버가 직접 막는다.
-- bind 순서(Triggered 마다):
--   속도 제한 -> 프로필 활성 -> 서버가 아는 좌표까지 거리 -> verifyNow(false) -> 서버 기록 홀드 시간 >= minHold -> handler
-- 홀드 시간은 서버가 홀드 시작 이벤트를 받은 시각과 Triggered 를 받은 시각의 차로만 잰다(클라이언트 값은 쓰지 않는다).
-- 홀드 시작 기록이 없는 Triggered 는 거절한다. 홀드 기록은 Triggered, 홀드 끝, 퇴장 때 지운다
-- (한 번 시작한 홀드로 Triggered 를 여러 번 통과시키지 않는다).
-- 거절하면 신호를 보고하고 onReject(player, code)로 알린다. code:
--   "Rate"(속도 제한)  "Range"(거리)  "Reach"(verifyNow)  "Hold"(홀드 부족).  프로필이 없는 호출은 조용히 버린다.
-- 신호: Rate = REMOTE_RATELIMITED, Range = PROMPT_RANGE, Hold = PROMPT_FAST, Reach = MOVE_REACH(verifyNow 가 올린다).
-- 핸들러 오류는 RemoteGuard 와 같은 규칙이다: HANDLER_ERROR 를 매번 보고하고 d 에는 '이름 h=<오류 문자열 crc32>'만 싣는다(원문 금지).
--   [SEC] 줄은 SecLog 가 (sig, d)당 300초에 1줄로 줄이고, Studio 원문 warn 은 키 '이름|해시'당 300초에 1번이다(SB-LG-02·06).

local Players = game:GetService("Players")

local Security = script.Parent
local Enforcement = require(Security.Enforcement)
local MovementGuard = require(Security.MovementGuard)
local RemoteGuard = require(Security.RemoteGuard)

local PromptGuard = {}

-- 시험용 이음매 (Edit 자체 점검만 쓴다)
PromptGuard._clock = os.clock
PromptGuard._isStudio = function()
	return game:GetService("RunService"):IsStudio()
end
PromptGuard._warn = warn

local HANDLER_WARN_SECONDS = 300 -- 같은 (이름, 오류)의 Studio 원문 warn 간격 (SB-LG-02)
local HANDLER_WARN_KEYS_MAX = 64 -- 그 키 표의 상한: 넘으면 표를 비운다(그때는 warn 이 한 번씩 더 나올 뿐)
local ERR_HASH_BYTES = 1024 -- 오류 문자열 지문은 앞쪽 이 바이트로 만든다

-- 핸들러 오류 처리: 지문(crc32), Studio 원문 warn 한도. RemoteGuard 의 handlerFailed 와 같은 규칙이다.
local function cleanErr(s: string): string
	local str = string.gsub(s, '[%c"]', " ")
	if #str > 160 then
		str = string.sub(str, 1, 160)
		local cut = 0
		while cut < 3 and #str > 0 and utf8.len(str) == nil do
			str = string.sub(str, 1, #str - 1) -- UTF-8 한가운데서 잘렸으면 깨진 끝 바이트를 뗀다
			cut += 1
		end
	end
	return str
end

local crcTable: { number }? = nil
local function crc32hex(s: string): string
	local t = crcTable
	if t == nil then
		t = table.create(256, 0)
		for i = 0, 255 do
			local c = i
			for _ = 1, 8 do
				c = bit32.bxor(bit32.rshift(c, 1), if bit32.band(c, 1) == 1 then 0xEDB88320 else 0)
			end
			t[i + 1] = c
		end
		crcTable = t
	end
	local r = 0xFFFFFFFF
	for i = 1, math.min(#s, ERR_HASH_BYTES) do
		r = bit32.bxor(t[bit32.bxor(bit32.band(r, 0xFF), string.byte(s, i)) + 1], bit32.rshift(r, 8))
	end
	return string.format("%08x", bit32.bxor(r, 0xFFFFFFFF))
end

local warnedAt: { [string]: number } = {}
local warnedKeys = 0
local function shouldWarn(key: string): boolean
	local now = PromptGuard._clock()
	local last = warnedAt[key]
	if last ~= nil and now - last < HANDLER_WARN_SECONDS then
		return false
	end
	if last == nil then
		if warnedKeys >= HANDLER_WARN_KEYS_MAX then
			table.clear(warnedAt)
			warnedKeys = 0
		end
		warnedKeys += 1
	end
	warnedAt[key] = now
	return true
end

local function handlerFailed(player: any, name: string, err: any)
	local text = if type(err) == "string" then err else "<" .. typeof(err) .. ">" -- 문자열이 아닌 오류 값은 주소가 아니라 종류로 지문을 만든다
	local hash = crc32hex(text)
	Enforcement.signal(player, "HANDLER_ERROR", name .. " h=" .. hash) -- 카운트는 매번, d 에는 이름과 해시만
	if PromptGuard._isStudio() and shouldWarn(name .. "|" .. hash) then
		PromptGuard._warn("[SEC] prompt handler error " .. name .. " h=" .. hash .. ": " .. cleanErr(text)) -- Studio 전용 원문, 같은 오류는 300초에 1번
	end
end

local bindings: { [any]: any } = setmetatable({}, { __mode = "k" }) -- prompt -> 연결 상태
local hooked = false

local function ensureHooks()
	if hooked then
		return
	end
	hooked = true
	Players.PlayerRemoving:Connect(function(player)
		for _, b in bindings do
			b.holds[player] = nil
			b.last[player] = nil
		end
	end)
end

local function reject(b: any, player: any, code: string, sig: string?)
	if sig ~= nil then
		Enforcement.signal(player, sig, b.name)
	end
	local onReject = b.spec.onReject
	if onReject ~= nil then
		local ok = pcall(onReject, player, code)
		if not ok and PromptGuard._isStudio() then
			PromptGuard._warn("[SEC] onReject error " .. b.name)
		end
	end
end

local function rootPosition(player: any): Vector3?
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if root ~= nil and root:IsA("BasePart") then
		return root.Position
	end
	return nil
end

local function onHoldBegan(b: any, player: any)
	if b.holds[player] == nil then
		b.holds[player] = PromptGuard._clock() -- 서버 수신 시각. 이미 있으면 처음 시작을 유지한다
	end
end

local function onHoldEnded(b: any, player: any)
	b.holds[player] = nil
end

local function onTriggered(b: any, player: any)
	local spec = b.spec
	local now = PromptGuard._clock()
	local startedAt = b.holds[player]
	b.holds[player] = nil -- 이 홀드는 지금 소비한다(통과하든 거절되든 한 번뿐)

	-- 1) 속도 제한: 시도마다 시각을 갱신한다(연타하는 쪽이 통과할 수 없게)
	local lastAt = b.last[player]
	b.last[player] = now
	if lastAt ~= nil and now - lastAt < spec.rateSeconds then
		reject(b, player, "Rate", "REMOTE_RATELIMITED")
		return
	end

	-- 2) 프로필 활성: 로딩 중이거나 세션이 끝난 플레이어는 조용히 버린다
	if not RemoteGuard.hasProfile(player) then
		return
	end

	-- 3) 서버가 아는 좌표까지의 거리 (프롬프트의 MaxActivationDistance 와 클라이언트 값은 믿지 않는다)
	local pos = rootPosition(player)
	if pos == nil or (pos - spec.position).Magnitude > spec.maxDistance then
		reject(b, player, "Range", "PROMPT_RANGE")
		return
	end

	-- 4) 조치 시점 도달 가능성: 텔레포트 대시를 막는다. 신호는 verifyNow 가 올린다
	if not MovementGuard.verifyNow(player, false) then
		reject(b, player, "Reach", nil)
		return
	end

	-- 5) 서버 기록 홀드 시간. 홀드 시작 기록이 없으면 거절
	if startedAt == nil or now - startedAt < spec.minHold then
		reject(b, player, "Hold", "PROMPT_FAST")
		return
	end

	-- 6) 통과
	local ok, err = pcall(spec.handler, player)
	if not ok then
		handlerFailed(player, b.name, err)
	end
end

-- 프롬프트를 연결한다.
--   spec = { position: Vector3, maxDistance: number, minHold: number, rateSeconds: number,
--            handler: (Player) -> (), onReject: ((Player, code: string) -> ())? }
--   값(maxDistance, minHold, rateSeconds)은 SecurityConfig.Prompt 에서 호출하는 쪽이 가져온다.
function PromptGuard.bind(prompt: ProximityPrompt, name: string, spec: any)
	if bindings[prompt] ~= nil then
		error("PromptGuard: prompt already bound: " .. tostring(name), 2) -- 두 번 연결하면 핸들러가 두 번 돈다
	end
	if
		type(spec) ~= "table"
		or typeof(spec.position) ~= "Vector3"
		or type(spec.maxDistance) ~= "number"
		or type(spec.minHold) ~= "number"
		or type(spec.rateSeconds) ~= "number"
		or type(spec.handler) ~= "function"
	then
		error("PromptGuard: bad spec for " .. tostring(name), 2)
	end
	ensureHooks()
	local b = { name = name, spec = spec, holds = {}, last = {} }
	b.onHoldBegan = function(player)
		onHoldBegan(b, player)
	end
	b.onHoldEnded = function(player)
		onHoldEnded(b, player)
	end
	b.onTriggered = function(player)
		onTriggered(b, player)
	end
	bindings[prompt] = b
	prompt.PromptButtonHoldBegan:Connect(b.onHoldBegan)
	prompt.PromptButtonHoldEnded:Connect(b.onHoldEnded)
	prompt.Triggered:Connect(b.onTriggered)
end

-- 시험용: 프롬프트 이벤트는 서버에서 일으킬 수 없어서 연결된 처리 함수를 직접 부른다
function PromptGuard._binding(prompt: ProximityPrompt): any
	return bindings[prompt]
end

return PromptGuard
