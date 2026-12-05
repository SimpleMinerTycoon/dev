--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Core.Sfx  [T04]
-- 클라이언트 효과음 표는 여기 하나다(UI 스펙 §3.7). 각 작업은 자기 키만 register한다:
--   T15 swing·hit·break·break_one, T16 sell_cha·bag_full, T17 ui_buy, 패키지 chain_snap·bag_pop·bag_relief·chime.
-- 같은 키를 두 번 register하면 Studio 경고를 내고 처음 것을 유지한다. 같은 키는 60ms 안에 다시 재생하지 않고, 피치를 +-5% 흔든다.
-- 플레이어 속성 Setting_Sfx가 0이면 재생하지 않는다. 임시음은 rbxasset://sounds/ 경로를 쓴다(예외: 깨지는 소리 에셋 하나, MiningFeedback 상수).
-- 4c(W4-44·W4-50): register 의 opts.fallback = { id, volume?, pitch? } 를 준 키(지금은 break·break_one 뿐)는 등록 때 풀의 첫 소리를 만들어
--   미리 불러온다(키마다 한 번, 다시 시도 없음). 못 불러오면(Success 가 아니고 IsLoaded 도 아니면, 오류 포함) 그 키를 fallback 소리로 한 번 바꾸고
--   Studio 에서만 경고 한 줄을 낸다. fallback 이 없는 키는 지금처럼 첫 재생 때 소리를 만든다. 풀(키마다 4개)과 같은 키 60ms 규칙은 그대로다.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContentProvider = game:GetService("ContentProvider")

local Sfx = {}

local POOL_SIZE = 4
local MIN_GAP_SECONDS = 0.06
local PITCH_JITTER = 0.05
local DEFAULT_VOLUME = 0.5
local FOLDER_NAME = "SmtSfx"

local entries = {}
local folder = nil
local settingAttr = nil
local warnedMissing = {}
local preloadEntry -- register 가 부른다(아래 nextSound 뒤에서 정한다)

local function studioWarn(message)
	if RunService:IsStudio() then
		warn("[SMT][Sfx] " .. message)
	end
end

-- 설정 속성 이름 = Names.Attr.SettingPrefix .. Names.Setting.Sfx
local function sfxAttribute()
	if settingAttr == nil then
		local ok, name = pcall(function()
			local Names = require(ReplicatedStorage.Shared.Names)
			return Names.Attr.SettingPrefix .. Names.Setting.Sfx
		end)
		if not ok then
			return "Setting_Sfx"
		end
		settingAttr = name
	end
	return settingAttr
end

function Sfx.register(key, soundId, opts)
	if type(key) ~= "string" or key == "" or type(soundId) ~= "string" then
		studioWarn("register 인자가 잘못됐다")
		return false
	end
	if entries[key] ~= nil then
		studioWarn("같은 키를 두 번 register했다: " .. key)
		return false
	end
	opts = if type(opts) == "table" then opts else {}
	local entry = {
		id = soundId,
		volume = if type(opts.volume) == "number" then opts.volume else DEFAULT_VOLUME,
		pitch = if type(opts.pitch) == "number" and opts.pitch > 0 then opts.pitch else 1,
		pool = {},
		nextIndex = 1,
		last = -math.huge,
	}
	local fb = opts.fallback
	if type(fb) == "table" and type(fb.id) == "string" and fb.id ~= "" and fb.id ~= soundId then
		entry.fallback = {
			id = fb.id,
			volume = if type(fb.volume) == "number" then fb.volume else entry.volume,
			pitch = if type(fb.pitch) == "number" and fb.pitch > 0 then fb.pitch else entry.pitch,
		}
	end
	entries[key] = entry
	if entry.fallback ~= nil and not pcall(preloadEntry, key, entry) then
		studioWarn("미리 불러오기를 시작하지 못했다: " .. key) -- 그 키는 지금처럼 첫 재생 때 소리를 만든다
	end
	return true
end

function Sfx.has(key)
	return entries[key] ~= nil
end

local function ensureFolder()
	if folder == nil or folder.Parent == nil then
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Parent = SoundService
	end
	return folder
end

local function newSound(entry)
	local sound = Instance.new("Sound")
	sound.SoundId = entry.id
	sound.Volume = entry.volume
	sound.Parent = ensureFolder()
	return sound
end

local function nextSound(entry)
	local index = entry.nextIndex
	entry.nextIndex = index % POOL_SIZE + 1
	local sound = entry.pool[index]
	if sound == nil or sound.Parent == nil then
		sound = newSound(entry)
		entry.pool[index] = sound
	end
	return sound
end

-- 못 불러온 키를 fallback 소리로 한 번 바꾼다. 이미 만든 풀 소리도 바꾼다.
local function useFallback(key, entry)
	local fb = entry.fallback
	if fb == nil or entry.id == fb.id then
		return
	end
	entry.id, entry.volume, entry.pitch = fb.id, fb.volume, fb.pitch
	for _, sound in pairs(entry.pool) do
		sound.SoundId = fb.id
		sound.Volume = fb.volume
	end
	studioWarn("소리를 못 불러와 대신할 소리로 바꿨다: " .. key)
end

-- 풀의 첫 소리를 지금 만들어 미리 불러온다(첫 재생이 늦거나 무음이 되지 않게). 기다림은 따로 도는 스레드가 한다(register 는 양보하지 않는다).
preloadEntry = function(key, entry)
	local sound = newSound(entry)
	entry.pool[1] = sound
	task.spawn(function()
		local status = nil
		local ok = pcall(function()
			ContentProvider:PreloadAsync({ sound }, function(_, fetched)
				status = fetched
			end)
		end)
		if ok and (status == Enum.AssetFetchStatus.Success or sound.IsLoaded) then
			return
		end
		useFallback(key, entry)
	end)
end

local function enabled()
	local player = Players.LocalPlayer
	return player == nil or player:GetAttribute(sfxAttribute()) ~= 0
end

function Sfx.play(key, opts)
	local entry = entries[key]
	if entry == nil then
		if not warnedMissing[key] then
			warnedMissing[key] = true
			studioWarn("register하지 않은 키: " .. tostring(key))
		end
		return
	end
	if not enabled() then
		return
	end
	local now = os.clock()
	if now - entry.last < MIN_GAP_SECONDS then
		return
	end
	entry.last = now
	local semitones = if type(opts) == "table" and type(opts.pitchSemitones) == "number" then opts.pitchSemitones else 0
	local sound = nextSound(entry)
	sound.PlaybackSpeed = entry.pitch * 2 ^ (semitones / 12) * (1 + (math.random() * 2 - 1) * PITCH_JITTER)
	sound:Play()
end

return Sfx
