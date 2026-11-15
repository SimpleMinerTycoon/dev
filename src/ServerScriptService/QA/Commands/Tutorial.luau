--!nonstrict
-- ServerScriptService.QA.Commands.Tutorial  [T14]  (Studio 전용)
-- QA 명령 모듈 틀(Commands.Core와 같다): { [cmd] = fn(player, args) } 와 선택 state(player, args). QABootstrap이 폴더를 훑어 합친다.
-- 명령 3개: tutorialSet(stepIndex), questEvent(), tutorialSwitch(ladderId). 모두 Studio이고 DataService.getMode()가 Mock 또는 Dev일 때만 한다
--   (아니면 Denied, 활성 프로필이 없으면 NoProfile). 목표 상태를 바꾸는 일은 TutorialService의 qa 함수가 한다(프로필 쓰기 소유).
--   tutorialSet({ stepIndex })  StepIndex(와 Completed)만 옮긴다. Rewarded·RewardedCoins는 건드리지 않는다(같은 보상 두 번 시험용).
--   questEvent()                TutorialService.notify(player, "coins")만 부른다(재평가 신호).
--   tutorialSwitch({ ladderId }) "Base9" 또는 "Ladder14". 14단계는 Config.Package.ObjectiveLadder가 있을 때만 되고 없으면 Unavailable이다.
--                                바꾼 뒤 접속 때와 같은 표 전환 코드를 바로 돈다. 이 모듈에는 단계 표가 없다.
-- state는 quest = { stepIndex, claimed, rewardedCoins, ladder }만 낸다(프로필 Tutorial에서 읽는다. 다른 칸은 다른 모듈이 낸다).

local RunService = game:GetService("RunService")

local Server = script.Parent.Parent.Parent:FindFirstChild("Server")

local Commands = {}

local function late(folderName, moduleName)
	local folder = Server and Server:FindFirstChild(folderName)
	local module = folder and folder:FindFirstChild(moduleName)
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok then
			return result
		end
	end
	return nil
end

local function denied(code)
	return { ok = false, code = code }
end

-- Studio · Mock/Dev · 활성 프로필. 통과하면 nil, 거절이면 거절 표
local function guard(player)
	if not RunService:IsStudio() then
		return denied("Denied")
	end
	local dataService = late("Services", "DataService")
	if dataService == nil then
		return denied("Unavailable")
	end
	local okMode, mode = pcall(dataService.getMode)
	if not okMode or (mode ~= "Mock" and mode ~= "Dev") then
		return denied("Denied")
	end
	if dataService.getProfile(player) == nil then
		return denied("NoProfile")
	end
	return nil
end

-- 인자 표에서 이름 순서대로 처음 있는 값을 꺼낸다. 이름이 없으면 첫 칸(args[1])을 본다.
local function pick(args, first, second)
	if type(args) ~= "table" then
		return nil
	end
	if args[first] ~= nil then
		return args[first]
	end
	if args[second] ~= nil then
		return args[second]
	end
	return args[1]
end

local function tutorialService()
	return late("Services", "TutorialService")
end

function Commands.tutorialSet(player, args)
	local g = guard(player)
	if g then
		return g
	end
	local service = tutorialService()
	if service == nil or type(service.qaSetStep) ~= "function" then
		return denied("Unavailable")
	end
	return service.qaSetStep(player, pick(args, "stepIndex", "index"))
end

function Commands.questEvent(player, args)
	local g = guard(player)
	if g then
		return g
	end
	local service = tutorialService()
	if service == nil or type(service.notify) ~= "function" then
		return denied("Unavailable")
	end
	service.notify(player, "coins")
	return { ok = true }
end

function Commands.tutorialSwitch(player, args)
	local g = guard(player)
	if g then
		return g
	end
	local service = tutorialService()
	if service == nil or type(service.qaSwitchLadder) ~= "function" then
		return denied("Unavailable")
	end
	return service.qaSwitchLadder(player, pick(args, "ladderId", "id"))
end

-- state 조각: quest. 값은 속성이 아니라 프로필에서 읽는다. 프로필이 없으면 아무것도 내지 않는다.
function Commands.state(player, args)
	local dataService = late("Services", "DataService")
	if dataService == nil or type(dataService.getData) ~= "function" then
		return {}
	end
	local data = dataService.getData(player)
	if type(data) ~= "table" or type(data.Tutorial) ~= "table" then
		return {}
	end
	local t = data.Tutorial
	local claimed = {}
	if type(t.Rewarded) == "table" then
		for id, done in pairs(t.Rewarded) do
			if done == true then
				claimed[id] = true
			end
		end
	end
	return {
		quest = {
			stepIndex = t.StepIndex,
			claimed = claimed,
			rewardedCoins = t.RewardedCoins,
			ladder = t.Ladder,
		},
	}
end

return Commands
