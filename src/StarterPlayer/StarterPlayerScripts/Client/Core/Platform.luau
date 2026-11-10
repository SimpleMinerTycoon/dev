--!nonstrict
-- StarterPlayer.StarterPlayerScripts.Client.Core.Platform  [T04]
-- 입력 장치 판정. inputMode()는 마지막 입력 장치로 정하고("Touch"|"MouseKeyboard"|"Gamepad"), 장치와 상관없는 입력
-- (창 포커스 등)은 무시해서 직전 값을 유지한다. start()는 입력 장치가 바뀔 때마다 UIState.inputMode를 갱신한다(Client.Main이 부른다).

local UserInputService = game:GetService("UserInputService")

local Platform = {}

local current = nil

-- 입력 종류 -> 모드. 장치 입력이 아니면 nil(순수 함수라 Edit에서 시험한다)
function Platform.classify(inputType)
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	end
	if
		inputType == Enum.UserInputType.Keyboard
		or inputType == Enum.UserInputType.MouseMovement
		or inputType == Enum.UserInputType.MouseWheel
		or string.find(inputType.Name, "^MouseButton") ~= nil
	then
		return "MouseKeyboard"
	end
	if string.find(inputType.Name, "^Gamepad%d") ~= nil then
		return "Gamepad"
	end
	return nil
end

local function initialMode()
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and not UserInputService.MouseEnabled then
		return "Touch"
	end
	if UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled and not UserInputService.MouseEnabled then
		return "Gamepad"
	end
	return "MouseKeyboard"
end

function Platform.inputMode()
	local mode = Platform.classify(UserInputService:GetLastInputType())
	if mode ~= nil then
		current = mode
	elseif current == nil then
		current = initialMode()
	end
	return current
end

local started = false

function Platform.start()
	if started then
		return
	end
	started = true
	local UIState = require(script.Parent.UIState)
	UIState.set("inputMode", Platform.inputMode())
	UserInputService.LastInputTypeChanged:Connect(function()
		UIState.set("inputMode", Platform.inputMode())
	end)
end

return Platform
