--!nonstrict
-- ServerScriptService.Server.Net.RemoteDefs  [T04]
-- 리모트 정의 표(계획 4.1). 서버가 부팅 때 이 표 하나에서만 리모트를 만든다(SB-RM-01, 손으로 만든 리모트 금지).
-- 순수 데이터다: 이름은 Shared.Names.Remote에서 받고(build(Names)), 인자 검증기는 설명자로만 적는다.
-- Net.Remotes.init이 설명자를 RemoteGuard.V 검증기로 바꿔 연결한다. 속도 제한 숫자는 SecurityConfig.Rate.Remotes(서버 전용)에만 있다.
-- 인자 설명자: { "int", min, max } | { "oneOf", { 허용 값... } } | { "settingKey" }(Config.Play.Settings 키)
-- 테이블·Instance·Vector3 인자는 받지 않는다. ReportClientError·Telemetry 리모트는 만들지 않는다(SB-LG-06).

local RemoteDefs = {}

-- 클라이언트 -> 서버 (C2S, 5개). handler는 처리 서비스(문서용).
local C2S = {
	{ key = "MineStart", class = "RemoteEvent", args = { { "int", 1, 2147483647 } }, handler = "MiningService.startMining" },
	{ key = "MineStop", class = "RemoteEvent", args = {}, handler = "MiningService.stopMining" },
	{ key = "ShopBuy", class = "RemoteFunction", args = { { "oneOf", { "Pickaxe", "Bag" } }, { "int", 1, 64 } }, handler = "ShopService.buy" },
	{ key = "Sell", class = "RemoteEvent", args = {}, handler = "SellService.sell" },
	{ key = "SettingsSet", class = "RemoteEvent", args = { { "settingKey" }, { "int", 0, 9 } }, handler = "SettingsService.set" },
}

-- 서버 -> 클라이언트 (S2C, 6개). 서버는 OnServerEvent를 연결하지 않는다(허니팟 없음).
local S2C = {
	{ key = "MineState", class = "RemoteEvent" },
	{ key = "MineHit", class = "UnreliableRemoteEvent" },
	{ key = "NodeBroken", class = "RemoteEvent" },
	{ key = "OreGained", class = "RemoteEvent" },
	{ key = "SellResult", class = "RemoteEvent" },
	{ key = "Notify", class = "RemoteEvent" },
}

local function copyArgs(args)
	local out = {}
	for i, descriptor in ipairs(args) do
		out[i] = table.clone(descriptor)
		if type(descriptor[2]) == "table" then
			out[i][2] = table.clone(descriptor[2])
		end
	end
	return out
end

-- Names: Shared.Names (Names.Remote[키] = 키). 정의의 키가 Names에 없으면 오류.
-- 돌려주는 값: { C2S = {{ name, class, args, handler }}, S2C = {{ name, class }}, byName = { [이름] = 정의 }, names = { 정렬된 이름 } }
function RemoteDefs.build(Names)
	local remoteNames = Names and Names.Remote
	assert(type(remoteNames) == "table", "RemoteDefs: Names.Remote가 없다")
	local out = { C2S = {}, S2C = {}, byName = {}, names = {} }
	local function add(list, spec, direction)
		local name = remoteNames[spec.key]
		assert(type(name) == "string", "RemoteDefs: Names.Remote에 없는 리모트 " .. spec.key)
		local def = { name = name, class = spec.class, direction = direction }
		if direction == "C2S" then
			def.args = copyArgs(spec.args)
			def.handler = spec.handler
		end
		list[#list + 1] = def
		out.byName[name] = def
		out.names[#out.names + 1] = name
	end
	for _, spec in ipairs(C2S) do
		add(out.C2S, spec, "C2S")
	end
	for _, spec in ipairs(S2C) do
		add(out.S2C, spec, "S2C")
	end
	table.sort(out.names)
	return out
end

return RemoteDefs
