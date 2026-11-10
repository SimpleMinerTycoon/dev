--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Core.UIState  [T04]
-- 클라이언트 로컬 UI 상태 한 곳(UI 스펙 §7.6). 같은 값이 여러 곳에서 바뀌는 상태는 여기서만 쓰고 다른 곳은 구독한다.
--   get(field) / set(field, value) / changed(field): Signal   (Signal은 :Connect(fn)이 :Disconnect()를 가진 연결을 돌려준다)
-- 필드: inputMode("Touch"|"MouseKeyboard"|"Gamepad"), modal(nil|"Shop"|"Settings"), lowFx, locale("ko"|"en"), userScale, guideOn,
--       actionMode("Mine"|"Sell"|"Full"|"Shop"|"Hidden", ActionController만 쓴다).
-- 값이 같으면 신호를 내지 않는다. 핸들러는 (새 값, 옛 값)을 받고 각자 task.spawn으로 돈다(한 핸들러의 오류가 다른 핸들러를 막지 않는다).

local LocalizationService = game:GetService("LocalizationService")

local UIState = {}

local KNOWN = {
	inputMode = true,
	modal = true,
	lowFx = true,
	locale = true,
	userScale = true,
	guideOn = true,
	actionMode = true,
}

local values = {
	lowFx = false,
	userScale = 1,
	guideOn = true,
	actionMode = "Hidden",
}
local lazyDone = {}
local signals = {}
local warned = {}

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

local function signalFor(field)
	local s = signals[field]
	if s == nil then
		local signal, fire = newSignal()
		s = { signal = signal, fire = fire }
		signals[field] = s
	end
	return s
end

-- 시작 값이 다른 모듈에 달린 필드는 처음 읽을 때 정한다(순환 require를 피한다)
local function lazyDefault(field)
	if lazyDone[field] then
		return
	end
	lazyDone[field] = true
	if field == "inputMode" and values.inputMode == nil then
		local ok, Platform = pcall(require, script.Parent.Platform)
		values.inputMode = if ok then Platform.inputMode() else "MouseKeyboard"
	elseif field == "locale" and values.locale == nil then
		local ok, resolved = pcall(function()
			local Strings = require(game:GetService("ReplicatedStorage").Shared.Strings)
			return Strings.resolveLang(LocalizationService.RobloxLocaleId, nil)
		end)
		values.locale = if ok and (resolved == "ko" or resolved == "en") then resolved else "ko"
	end
end

function UIState.get(field)
	lazyDefault(field)
	return values[field]
end

function UIState.set(field, value)
	if not KNOWN[field] and not warned[field] then
		warned[field] = true
		warn("[SMT][UIState] 알 수 없는 필드: " .. tostring(field))
	end
	local old = UIState.get(field)
	if old == value then
		return
	end
	values[field] = value
	signalFor(field).fire(value, old)
end

function UIState.changed(field)
	return signalFor(field).signal
end

return UIState
