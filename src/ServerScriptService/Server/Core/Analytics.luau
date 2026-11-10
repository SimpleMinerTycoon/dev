--!nonstrict
-- ServerScriptService.Server.Core.Analytics  [T04]
-- 분석 이벤트 입구. 1주 차에는 아무것도 보내지 않는다(no-op). 디버그 로그만 남긴다.
-- 이후 AnalyticsService를 붙일 때 호출하는 쪽 코드는 그대로다. 서버에서만 부른다(SB-LG-05).
-- 문자열은 서버가 정한 이름만 받는다. 클라이언트가 보낸 문자열은 넘기지 않는다(SB-LG-06).

local Analytics = {}

local logger = nil

local function debugLog(msg, player, fields)
	if logger == nil then
		local ok, Log = pcall(require, script.Parent.Log)
		if not ok then
			return
		end
		logger = Log.get("Analytics")
	end
	local out = fields or {}
	out.uid = player and player.UserId or 0
	logger:debug(msg, out)
end

function Analytics.LogOnboardingFunnelStepEvent(player, step, stepName, customFields)
	debugLog("onboarding", player, { step = step, stepName = stepName })
end

function Analytics.LogEconomyEvent(player, flow, currency, amount, endingBalance, transactionType, itemSku, customFields)
	debugLog("economy", player, {
		flow = flow,
		currency = currency,
		amount = amount,
		balance = endingBalance,
		kind = transactionType,
		sku = itemSku,
	})
end

function Analytics.LogFunnelStepEvent(player, funnelName, funnelSessionId, step, stepName, customFields)
	debugLog("funnel", player, { funnel = funnelName, step = step, stepName = stepName })
end

return Analytics
