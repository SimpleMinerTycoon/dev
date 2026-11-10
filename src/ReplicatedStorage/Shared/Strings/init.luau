--!strict
--[[
	Strings · 문구 엔진 (ReplicatedStorage/Shared/Strings, 부모 컨테이너 모듈)

	자식 모듈(Core, Items, Mining, Hud, Shop, Objective, Settings, Pkg_<Id> ...)은 { ko = { [키] = 문구 }, en = { [키] = 문구 } } 를
	돌려준다. 엔진은 처음 쓰일 때 자식을 이름 순으로 훑어 합친다(자동 발견). 새 문구는 자식 모듈을 더하기만 하고, 지우면
	그 문구만 빠진다. 키는 '영역.이름' 소문자(UI 스펙 §8). 자리표시 {name} 은 args 로 바꾼다. 서버는 문장을 만들지 않고 키만
	보낸다(킥 문구만 서버가 Strings.get 으로 플레이어 언어로 읽는다).

	API (계획 4.8)
	  Strings.get(key, args?, lang?)             -- lang 을 빼면 이 기기 플레이어의 언어(설정 Language, 자동이면 로케일)
	  Strings.resolveLang(localeId?, override?)  -- override: 0 또는 nil 자동, 1 한국어, 2 English. 자동이면 ko 로 시작하는 로케일은 한국어
	  Strings.has(key)                           -- ko 와 en 에 모두 있으면 true
	  Strings.duplicates()                       -- 두 모듈에 겹쳐 있는 키 목록(정렬). 겹치면 Studio 경고, BootCheck 는 실패로 센다
	없는 키는 ⟨key⟩ 로 보인다. 한쪽 언어에만 있는 키는 다른 언어 문구로 보인다.
	Strings._ 로 시작하는 필드는 Edit 자체 점검 전용이다(다른 모듈은 쓰지 않는다).
]]

local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Names = require(script.Parent:WaitForChild("Names") :: ModuleScript)

type Lang = "ko" | "en"

local MISSING_OPEN = "⟨"
local MISSING_CLOSE = "⟩"

local Strings = {}
Strings._forceLang = nil :: string? -- 시험 전용: 'ko' 또는 'en' 이면 lang 을 뺀 호출도 그 언어로 읽는다

local koTexts: { [string]: string } = {}
local enTexts: { [string]: string } = {}
local koOwner: { [string]: string } = {}
local enOwner: { [string]: string } = {}
local dupes: { [string]: boolean } = {}
local loaded = false

local function merge(set: any, texts: { [string]: string }, owner: { [string]: string }, moduleName: string)
	if type(set) ~= "table" then
		return
	end
	for key, text in set do
		if type(key) == "string" and type(text) == "string" then
			if owner[key] ~= nil then
				dupes[key] = true
				if RunService:IsStudio() then
					warn(string.format("[Strings] 키 '%s' 가 %s 와 %s 에 겹친다", key, owner[key], moduleName))
				end
			else
				owner[key] = moduleName
				texts[key] = text
			end
		end
	end
end

local function load()
	if loaded then
		return
	end
	loaded = true
	local children = script:GetChildren()
	table.sort(children, function(a: Instance, b: Instance): boolean
		return a.Name < b.Name
	end)
	for _, child in children do
		if child:IsA("ModuleScript") then
			local ok, data = pcall(require, child)
			if not ok or type(data) ~= "table" then
				warn(string.format("[Strings] %s 를 불러오지 못했다: %s", child.Name, tostring(data)))
			else
				merge(data.ko, koTexts, koOwner, child.Name)
				merge(data.en, enTexts, enOwner, child.Name)
			end
		end
	end
end

-- 시험 전용: 자식 모듈을 다시 훑는다.
function Strings._reload()
	koTexts, enTexts, koOwner, enOwner, dupes = {}, {}, {}, {}, {}
	loaded = false
	load()
end

function Strings.resolveLang(localeId: string?, override: number?): Lang
	if override == 1 then
		return "ko"
	elseif override == 2 then
		return "en"
	end
	if localeId ~= nil and string.sub(string.lower(localeId), 1, 2) == "ko" then
		return "ko"
	end
	return "en"
end

-- lang 을 빼고 부를 때의 언어: 이 기기 플레이어의 설정 Language 속성(없으면 자동)과 로블록스 로케일.
local function currentLang(): Lang
	local forced = Strings._forceLang
	if forced == "ko" or forced == "en" then
		return forced
	end
	local override: number? = nil
	local player = Players.LocalPlayer
	if player ~= nil then
		local value = player:GetAttribute(Names.Attr.SettingPrefix .. Names.Setting.Language)
		if type(value) == "number" then
			override = value
		end
	end
	local ok, localeId = pcall(function(): string
		return LocalizationService.RobloxLocaleId
	end)
	return Strings.resolveLang(if ok then localeId else nil, override)
end

local function fill(text: string, args: { [string]: any }?): string
	if args == nil then
		return text
	end
	local out = string.gsub(text, "{([%w_]+)}", function(name: string): string?
		local value = args[name]
		if value == nil then
			return nil
		end
		return tostring(value)
	end)
	return out
end

function Strings.get(key: string, args: { [string]: any }?, lang: string?): string
	load()
	local use: Lang
	if lang == "ko" or lang == "en" then
		use = lang :: Lang
	else
		use = currentLang()
	end
	local primary = if use == "ko" then koTexts else enTexts
	local secondary = if use == "ko" then enTexts else koTexts
	local text = primary[key]
	if text == nil then
		text = secondary[key]
	end
	if text == nil then
		return MISSING_OPEN .. tostring(key) .. MISSING_CLOSE
	end
	return fill(text, args)
end

function Strings.has(key: string): boolean
	load()
	return koTexts[key] ~= nil and enTexts[key] ~= nil
end

function Strings.duplicates(): { string }
	load()
	local list: { string } = {}
	for key in dupes do
		table.insert(list, key)
	end
	table.sort(list)
	return list
end

return Strings
