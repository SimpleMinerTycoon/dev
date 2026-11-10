--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Core.Sfx  [T04]
-- 클라이언트 효과음 표는 여기 하나다(UI 스펙 §3.7). 각 작업은 자기 키만 register한다:
--   T15 swing·hit·break·break_one, T16 sell_cha·bag_full, T17 ui_buy, 패키지 chain_snap·bag_pop·bag_relief·chime.
-- 같은 키를 두 번 register하면 Studio 경고를 내고 처음 것을 유지한다. 같은 키는 60ms 안에 다시 재생하지 않고, 피치를 +-5% 흔든다.
-- 플레이어 속성 Setting_Sfx가 0이면 재생하지 않는다. 임시음은 rbxasset://sounds/ 경로를 쓴다.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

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
	entries[key] = {
		id = soundId,
		volume = if type(opts.volume) == "number" then opts.volume else DEFAULT_VOLUME,
		pitch = if type(opts.pitch) == "number" and opts.pitch > 0 then opts.pitch else 1,
		pool = {},
		nextIndex = 1,
		last = -math.huge,
	}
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

local function nextSound(entry)
	local index = entry.nextIndex
	entry.nextIndex = index % POOL_SIZE + 1
	local sound = entry.pool[index]
	if sound == nil or sound.Parent == nil then
		sound = Instance.new("Sound")
		sound.SoundId = entry.id
		sound.Volume = entry.volume
		sound.Parent = ensureFolder()
		entry.pool[index] = sound
	end
	return sound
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
