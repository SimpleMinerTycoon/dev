--!nonstrict
-- ReplicatedStorage.Shared.Format  [T04]
-- UI 스펙 §3.4 숫자 서식. 코인 표시는 이 모듈 하나만 쓴다(표시 쪽 단일 지점. 계산 쪽은 EconomyService).
-- 큰 수 표현(SB-P2-12)을 바꿀 때 고칠 곳 중 하나다. 순수 함수만 있고 서버 전용 코드는 없다(SB-SV-02).
--   coins(n)    10,000 미만은 천 단위 쉼표, 이상은 K·M·B·T로 유효숫자 3자리까지, 끝 0 제거
--   kg(x)       소수 1자리 반올림, .0 제거
--   pct(x)      정수 반올림(0.237 -> 24)
--   interval(s) 소수 2자리
--   dps(x)      정수 반올림, 10,000 이상은 coins 규칙
--   meters(studs) round(studs x metersPerStud) + "m"

local Format = {}

-- 1e3 단위 접미사. T 다음 이름(Qa, Qi)은 큰 수 표현을 정하기 전의 임시 값이다(코인 상한 9e15가 9Qa).
local SUFFIXES = { "K", "M", "B", "T", "Qa", "Qi" }

-- Config가 없을 때만 쓰는 대비 값. 원본은 Config.Play.Ui.metersPerStud다.
local FALLBACK_METERS_PER_STUD = 0.28

local function clean(x)
	if type(x) ~= "number" or x ~= x or x < 0 then
		return 0
	end
	return x
end

local function trimZeros(s)
	if string.find(s, ".", 1, true) then
		s = string.gsub(s, "0+$", "")
		s = string.gsub(s, "%.$", "")
	end
	return s
end

local function withCommas(n)
	local s = string.format("%d", n)
	local k
	repeat
		s, k = string.gsub(s, "^(-?%d+)(%d%d%d)", "%1,%2")
	until k == 0
	return s
end

-- 유효숫자 3자리로 쓴다. 반올림해서 1000이 되면 다음 접미사로 올린다(999,999 -> 1M).
local function abbreviate(n)
	local idx = 1
	while idx < #SUFFIXES and n >= 10 ^ (3 * (idx + 1)) do
		idx += 1
	end
	local text
	for _ = 1, 2 do
		local v = n / 10 ^ (3 * idx)
		if v >= 100 then
			local r = math.floor(v + 0.5)
			if r >= 1000 and idx < #SUFFIXES then
				idx += 1
				continue
			end
			text = string.format("%.0f", r)
		elseif v >= 10 then
			local r = math.floor(v * 10 + 0.5) / 10
			if r >= 100 then
				text = string.format("%.0f", r)
			else
				text = trimZeros(string.format("%.1f", r))
			end
		else
			local r = math.floor(v * 100 + 0.5) / 100
			if r >= 10 then
				text = trimZeros(string.format("%.1f", r))
			else
				text = trimZeros(string.format("%.2f", r))
			end
		end
		break
	end
	return text .. SUFFIXES[idx]
end

function Format.coins(n)
	n = clean(n)
	if n == math.huge then
		n = 1e300
	end
	local r = math.floor(n + 0.5)
	if r < 10000 then
		return withCommas(r)
	end
	return abbreviate(r)
end

function Format.kg(x)
	local v = math.floor(clean(x) * 10 + 0.5) / 10
	return trimZeros(string.format("%.1f", v))
end

function Format.pct(x)
	if type(x) ~= "number" or x ~= x then
		return "0"
	end
	return string.format("%d", math.floor(x * 100 + 0.5))
end

function Format.interval(s)
	if type(s) ~= "number" or s ~= s then
		return "0.00"
	end
	return string.format("%.2f", s)
end

function Format.dps(x)
	return Format.coins(math.floor(clean(x) + 0.5))
end

local metersPerStud = nil

local function readMetersPerStud()
	if metersPerStud ~= nil then
		return metersPerStud
	end
	local configModule = script.Parent:FindFirstChild("Config")
	if configModule then
		local ok, cfg = pcall(require, configModule)
		if ok and type(cfg) == "table" and type(cfg.Play) == "table" and type(cfg.Play.Ui) == "table" then
			local v = cfg.Play.Ui.metersPerStud
			if type(v) == "number" and v > 0 then
				metersPerStud = v
				return v
			end
		end
	end
	return FALLBACK_METERS_PER_STUD
end

function Format.meters(studs, perStud)
	local k = if type(perStud) == "number" then perStud else readMetersPerStud()
	return string.format("%dm", math.floor(clean(studs) * k + 0.5))
end

return Format
