--!nonstrict
-- ServerScriptService.Server.Data.Migrations  [T03]
-- 스키마 마이그레이션 틀(계획 4.4 Data.Migrations, SB-DT-04·08).
--
-- run(copy, target): (boolean, any)
--   copy   프로필 데이터의 깊은 사본. 호출한 쪽(DataService.loadAsync)이 사본을 만들어 넘기고, 이 함수는 받은 사본만 바꾼다.
--          실패하면 호출한 쪽이 사본을 버리고 원본 프로필 표는 그대로 둔 채 일반 문구로 킥한다(원본 불변).
--   target 서버가 아는 최신 스키마 번호(ProfileTemplate.SCHEMA_VERSION).
--   반환   (true, 적용한 단계 수) 또는 (false, 사유 코드). 사유 코드는 짧은 고정 문자열이다:
--          not_table, bad_target, bad_version(숫자가 아니거나 NaN·음수·비정수), newer(서버보다 높은 번호), missing_step, step_failed_<번호>
--
-- 새 스키마를 만들 때(보안 검토 대상, SB-DT-08): ① STEPS[N]에 'N -> N+1' 함수를 더한다 ② ProfileTemplate.SCHEMA_VERSION을 올린다
-- ③ 바꾸기 전에 사본 프로필로 시험하고 DataStore 버전 보존을 확인한다. 필드 이름 변경·재구성은 여기서만 한다
-- (새 필드를 더하는 것은 템플릿 + Reconcile이 한다).
local Migrations = {}

-- STEPS[v] = 버전 v 데이터를 v + 1로 바꾸는 함수(받은 사본을 직접 고친다). 오류를 던지면 이 마이그레이션은 실패다.
local STEPS = {
	-- 0 -> 1: 버전 표시가 없거나 0인 옛 데이터. 구조는 같고 빠진 필드는 Reconcile이 채우므로 바꿀 것이 없다.
	[0] = function(_copy) end,
}

local function isIntegerVersion(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v == math.floor(v) and v >= 0
end

function Migrations.run(copy, target)
	if type(copy) ~= "table" then
		return false, "not_table"
	end
	if not isIntegerVersion(target) or target < 1 then
		return false, "bad_target"
	end
	local version = copy.SchemaVersion
	if version == nil then
		version = 0 -- 버전 표시가 없는 데이터는 0으로 본다
	end
	if not isIntegerVersion(version) then
		return false, "bad_version"
	end
	if version > target then
		return false, "newer" -- 더 새 서버가 저장한 데이터: 이 서버는 만지지 않는다
	end
	local steps = 0
	while version < target do
		local step = STEPS[version]
		if type(step) ~= "function" then
			return false, "missing_step"
		end
		local ok = pcall(step, copy)
		if not ok then
			return false, "step_failed_" .. tostring(version)
		end
		version += 1
		copy.SchemaVersion = version
		steps += 1
	end
	return true, steps
end

return Migrations
