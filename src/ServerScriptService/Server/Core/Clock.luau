--!nonstrict
-- ServerScriptService.Server.Core.Clock  [T04]
-- 서버 시계. 채광·노드·튜토리얼·Enforcement·JoinLimit이 쓴다(MovementGuard는 os.clock 그대로).
-- QA 시간 앞당기기는 Studio에서만 동작한다(PR-08). 라이브에서는 오프셋이 늘 0이다.

local RunService = game:GetService("RunService")

local Clock = {}

local offset = 0

-- 값(isStudio)을 인자로 받는 순수 판정이라 Edit에서 비 Studio 사례를 시험할 수 있다.
local function advance(isStudio, seconds)
	if not isStudio then
		return false
	end
	if type(seconds) ~= "number" or seconds ~= seconds or math.abs(seconds) == math.huge then
		return false
	end
	offset += seconds
	return true
end
Clock._advance = advance -- 시험용 이음매(다른 모듈은 쓰지 않는다)

function Clock.now()
	return os.clock() + offset
end

function Clock.qaAdvance(seconds)
	if not RunService:IsStudio() then
		return
	end
	advance(true, seconds)
end

-- 읽기 전용: 지금까지 앞당긴 초(QA state가 보여 준다)
function Clock.offset()
	return offset
end

return Clock
