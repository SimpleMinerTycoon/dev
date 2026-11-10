--!nonstrict
-- QA 명령: 보안 라이브러리 (Studio 전용. 계획 4.9 표의 T02 몫)
--
-- QA 폴더는 라이브에서 스스로 사라진다(QABootstrap). 이 모듈은 { [명령] = fn(player, args) } 와 선택 state(player)를 돌려주고
-- 브리지(T04)가 명령을 자동 발견해 합친다. state(player)가 돌려주는 최상위 키(move, sec, remote, join)는 브리지가
-- state 스냅샷(계획 4.9 스키마)에 합친다. 대상 플레이어 선택과 Denied 판정은 브리지가 한다.
-- 데이터를 바꾸는 명령(persistScore, restoreScore)은 DataService.getMode() 가 Mock 또는 Dev 일 때만 한다(SB-QA-06).
-- 보안 모듈은 이 파일 위치에서 상대 경로로 찾는다(ServerScriptService.Server.Security).
--
-- 명령
--   setStrikes { score }            점수를 맞춘다(킥 후보 시험용)
--   setMode { mode }                log | revert | kick
--   persistScore                    지금 점수를 프로필 Data.Security 에 쓴다(퇴장 저장 모사)
--   restoreScore { elapsed? }       프로필 점수를 감쇠해 이어 간다(입장 복원 모사). elapsed 초만큼 시간이 지난 것으로 본다
--   joinProbe { userId, n }         입장 토큰 버킷에 n 번 묻는다. 대상 선택에는 쓰지 않는 합성 UserId(-100 이하 권장)
--   promptProbe { action }          "create" 임시 파트와 프롬프트를 만들어 PromptGuard 로 연결, "destroy" 제거.
--                                   선택 parent(Instance)는 시험에서 놓을 곳을 바꿀 때만 쓴다

local Root = script.Parent.Parent.Parent -- ServerScriptService (시험에서는 그 사본 뿌리)

local Commands = {}

local function folder(parent: Instance?, name: string): Instance?
	if parent == nil then
		return nil
	end
	return parent:FindFirstChild(name)
end

local function lib(name: string): any
	local m = folder(folder(Root, "Server") :: Instance?, "Security")
	local mod = folder(m, name)
	if mod == nil or not mod:IsA("ModuleScript") then
		error("security module missing: " .. name)
	end
	return require(mod)
end

local function optionalModule(path: { string }): any
	local node: Instance? = Root
	for _, name in path do
		node = folder(node, name)
	end
	if node ~= nil and node:IsA("ModuleScript") then
		local ok, mod = pcall(require, node)
		if ok then
			return mod
		end
	end
	return nil
end

-- DataService.getMode() 가 Mock 또는 Dev 일 때만 데이터를 바꾼다 (SB-QA-06)
local function mayChangeData(): boolean
	local DataService = optionalModule({ "Server", "Services", "DataService" })
	if type(DataService) ~= "table" or type(DataService.getMode) ~= "function" then
		return false
	end
	local ok, mode = pcall(DataService.getMode)
	return ok and (mode == "Mock" or mode == "Dev")
end

local function securityRecord(player: any): any
	local DataService = optionalModule({ "Server", "Services", "DataService" })
	if type(DataService) ~= "table" or type(DataService.getProfile) ~= "function" then
		return nil
	end
	local ok, profile = pcall(DataService.getProfile, player)
	if ok and type(profile) == "table" and type(profile.Data) == "table" and type(profile.Data.Security) == "table" then
		return profile.Data.Security
	end
	return nil
end

-- 입장 토큰 버킷은 DataService 와 같은 시계(Core.Clock.now)로 묻는다
local function clockNow(): number
	local Clock = optionalModule({ "Server", "Core", "Clock" })
	if type(Clock) == "table" and type(Clock.now) == "function" then
		local ok, t = pcall(Clock.now)
		if ok and type(t) == "number" then
			return t
		end
	end
	return os.clock()
end

local function toNumber(v: any): number?
	local n = tonumber(v)
	if n == nil or n ~= n or n == math.huge or n == -math.huge then
		return nil
	end
	return n
end

-- ── 명령 ─────────────────────────────────────────────────────

function Commands.setStrikes(player: any, args: any)
	local a = args or {}
	local n = toNumber(a.score or a.n or a.strikes)
	if n == nil or n < 0 or n > 1000 then
		return { ok = false, code = "BadArgs" }
	end
	local Enf = lib("Enforcement")
	Enf.qaSetScore(player, n)
	return { ok = true, score = Enf.score(player), mode = Enf.mode() }
end

function Commands.setMode(player: any, args: any)
	local a = args or {}
	local mode = a.mode
	if mode ~= "log" and mode ~= "revert" and mode ~= "kick" then
		return { ok = false, code = "BadArgs" }
	end
	local Enf = lib("Enforcement")
	Enf.qaSetMode(mode)
	return { ok = Enf.mode() == mode, mode = Enf.mode() }
end

function Commands.persistScore(player: any, _args: any)
	if not mayChangeData() then
		return { ok = false, code = "Denied" }
	end
	local Enf = lib("Enforcement")
	local score = Enf.score(player)
	Enf.persist(player)
	local rec = securityRecord(player)
	return { ok = rec ~= nil, score = score, saved = if rec ~= nil then rec.Score else nil }
end

function Commands.restoreScore(player: any, args: any)
	if not mayChangeData() then
		return { ok = false, code = "Denied" }
	end
	local a = args or {}
	local rec = securityRecord(player)
	if rec == nil then
		return { ok = false, code = "Unavailable" }
	end
	local elapsed = toNumber(a.elapsed)
	if elapsed ~= nil and elapsed > 0 and elapsed < 1e7 and type(rec.ScoreAt) == "number" then
		rec.ScoreAt -= elapsed -- 경과 시간을 모사한다
	end
	local Enf = lib("Enforcement")
	Enf.restore(player)
	return { ok = true, score = Enf.score(player), stored = rec.Score }
end

function Commands.joinProbe(_player: any, args: any)
	local a = args or {}
	local uid = toNumber(a.userId)
	local n = toNumber(a.n) or 1
	if uid == nil or uid % 1 ~= 0 or n < 1 or n > 200 or n % 1 ~= 0 then
		return { ok = false, code = "BadArgs" }
	end
	local JoinLimit = lib("JoinLimit")
	local now = clockNow()
	local allowed = 0
	for _ = 1, n do
		if JoinLimit.allow(uid, now) then
			allowed += 1
		end
	end
	return { ok = true, allowed = allowed, denied = n - allowed, tokens = JoinLimit.tokens(uid) }
end

-- PromptGuard 시험용 임시 프롬프트 (Z5 숨은 상자가 승인되지 않았을 때 RT-46·103을 돌리는 입구)
local probe: any = nil

function Commands.promptProbe(player: any, args: any)
	local a = if type(args) == "table" then args else {}
	local action = a.action or a[1]
	if action == "create" then
		if probe ~= nil then
			return { ok = true, existed = true }
		end
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
		if root == nil or not root:IsA("BasePart") then
			return { ok = false, code = "NoCharacter" }
		end
		local PromptCfg = lib("SecurityConfig").Prompt
		local PromptGuard = lib("PromptGuard")
		local part = Instance.new("Part")
		part.Name = "PromptProbe"
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Transparency = 0.5
		part.Size = Vector3.new(2, 2, 2)
		part.Position = root.Position + root.CFrame.LookVector * 6 -- 위치는 Position 으로 놓는다 (4.10)
		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = "Probe"
		prompt.HoldDuration = 1.0
		prompt.MaxActivationDistance = PromptCfg.CACHE_SERVER_DISTANCE
		prompt.RequiresLineOfSight = false
		prompt.Parent = part
		local mine = { part = part, prompt = prompt, handled = 0, rejects = { Rate = 0, Range = 0, Reach = 0, Hold = 0 } }
		probe = mine
		PromptGuard.bind(prompt, "PromptProbe", {
			position = part.Position,
			maxDistance = PromptCfg.CACHE_SERVER_DISTANCE,
			minHold = PromptCfg.CACHE_MIN_HOLD,
			rateSeconds = PromptCfg.CACHE_RATE_SECONDS,
			handler = function(_p)
				mine.handled += 1
			end,
			onReject = function(_p, code)
				mine.rejects[code] = (mine.rejects[code] or 0) + 1
			end,
		})
		local parent = a.parent
		part.Parent = if typeof(parent) == "Instance" then parent else workspace
		local p = part.Position
		return { ok = true, created = true, position = { x = p.X, y = p.Y, z = p.Z } }
	elseif action == "destroy" then
		if probe == nil then
			return { ok = true, existed = false }
		end
		probe.part:Destroy() -- 연결도 함께 끊어진다
		probe = nil
		return { ok = true, existed = true }
	end
	return { ok = false, code = "BadArgs" }
end

-- state 스냅샷에 합쳐질 조각 (계획 4.9 스키마의 move, sec, remote, join)
function Commands.state(player: any)
	local out: { [string]: any } = {}
	local okMove, move = pcall(function()
		return lib("MovementGuard").qaState(player)
	end)
	if okMove then
		out.move = move
	end
	local okSec, sec = pcall(function()
		return lib("Enforcement").qaSnapshot(player)
	end)
	if okSec then
		if probe ~= nil then
			sec.promptProbe = { handled = probe.handled, rejects = table.clone(probe.rejects) }
		end
		out.sec = sec
	end
	local okRemote, remote = pcall(function()
		return lib("RemoteGuard").stats(player)
	end)
	if okRemote then
		out.remote = remote
	end
	local okJoin, tokens = pcall(function()
		return lib("JoinLimit").tokens(player.UserId)
	end)
	if okJoin then
		out.join = { tokens = tokens }
	end
	return out
end

return Commands
