# Config 노트 · 개발팀 (balance/config)

| 항목 | 내용 |
|---|---|
| 대상 파일 | `src/ReplicatedStorage/Shared/Config.luau` (Studio에서는 ReplicatedStorage > Shared > Config, ModuleScript) |
| 숫자의 원본 | `docs/SimpleMinerTycoon_기획안.md` v0.1 (2026-11-08, @정민) |
| 교차 검증 대상 | `sim/balance.py`, `sim/rebirth.py`, `sim/stepup.py` |
| 작성 | 2026-11-09, 설계 단계. Studio는 건드리지 않았고 커밋도 하지 않았다 |

기획안이 바뀌면 이 노트의 3~5절을 같이 고친다.

## 1. 무엇을 만들었나

기획안의 모든 표·공식·규칙을 담은 ModuleScript 하나다. 서버와 클라이언트가 같이 읽고, 불러온 뒤에는 읽기 전용(깊은 동결)이다.

| Config 위치 | 담은 것 | 기획안 절 |
|---|---|---|
| `Meta` `Server` `Security` `Rules` `Save` `Analytics` `Accessibility` `StartingState` | 서버 8명·집 부지 8칸, 속도 허용 1.2배·1초 검사, "하지 않는다" 규칙 14개, 프로필에 담을 항목 16개, 분석 API 용도, 모바일 80%, 시작 상태 | 월드·포탈 구조(맵 배치), 기술 구조, 첫 15분 |
| `Rarities` `OreGrades` `DepthBands` `Zones` `ZoneGrowth` `Ores` `Mining` | 등급 7개, 광석 등급 배율·리스폰(15/30/60초), 깊이 3구간(거리·등급 구성), 존 8개(영문 id·한글 이름·포탈 비용·필요 총 Lv·권장 곡괭이), 광석 24종(가치/HP/무게), 존 성장 규칙(×8/×4/×1.25/×17.5), 채광 범위 10스터드·홀드 입력 | 코어 루프, 월드·포탈 구조 |
| `Pickaxes` `RarePickaxes` `RarePickaxeRules` | 곡괭이 16단계, 희귀 곡괭이 4등급(배율·더블 드롭·효과), 중복 +5%·최대 5회 | 곡괭이 |
| `Bags` `Movement` `Stats` | 가방 14단계, 이동 공식 상수와 표의 예시값, XP 곡선(20 XP·×1.12)·근력 +1%/Lv | 가방과 무게, 근력·스피드 |
| `Machines` `MachineBoosts` `Houses` | 기구 공식 상수(×1.3·×1.55)와 예시표, 기구 속도 배율 8단계, 집 8레벨 | 근력·스피드와 훈련 기구, 집 |
| `Pets` `CoinEggs` `Camp` | 펫 7등급(가방 보너스·자동 채광력·획득처·존 보정), 코인 알 가격(존별)·확률, 캠프 규칙 | 펫 |
| `StepUp` `GamePasses` `DevProducts` `Policy` `Business` `Ads` | 스텝업 2배너(단계·가격·확정 칸·확률·천장 50), 패스 6종, 개발자 상품, 정책·매출 숫자, 광고 규칙 | 가챠와 수익화 |
| `Rebirth` `Abyss` `Season` `LiveOps` | ★1~10 표·★11+ 규칙·토큰 트리 6노드·표시 방식, 끝없는 심연, 시즌 30단계, 운영 주기 | 장기 플레이 |
| `Retention` `Tutorial` `First15` `Benchmarks` | 출석·플레이타임·퀘스트·도감·리더보드, 튜토리얼 보상 100코인, 첫 15분 6단계, 시뮬레이션 기대값(무과금 존 진입 상태 등) | 리텐션 장치, 첫 15분, 밸런스 검증 |
| `Roadmap` `Rollout` `ById` `Formulas` | 5단계·게이트 4개·기능 스위치, id 조회표, 공식 21개 | 개발 로드맵과 리스크, 기술 구조 |

- 상품은 모두 33개다: 게임 패스 6, 기구 속도 배율 8, 스텝업 단계 10(펫 알 5·곡괭이 상자 5), 그 밖의 개발자 상품 9(시즌 패스·코인 부스트·훈련 터보·확정 구매 6). `assetId`는 전부 0(미생성)이다. `Config.listProducts()`로 목록을 본다.
- 내보낸 타입은 34개(`Zone`, `Ore`, `Pickaxe`, `Bag`, `House`, `StepUpBanner`, `GamePass`, `RebirthStar`, `Formulas` 등)다.
- 일부러 뺀 것: 레퍼런스 분석 표와 참고 자료(남의 게임 수치·링크), 매출 예시에서 파생되는 값(1,298로벅스, 약 4.9달러 등). 계산에 쓰는 값인 개발자 몫 70%와 DevEx 0.0038달러/로벅스는 `Business`에 있다.

## 2. 쓰는 법

```lua
local Config = require(game:GetService("ReplicatedStorage").Shared.Config)

Config.assertValid()                                  -- 서버 시작 시 1회. 문제가 있으면 목록과 함께 오류로 멈춘다
Config.assertValid({ requireProductIds = true })      -- 출시 점검용. asset ID가 0인 상품도 문제로 센다

local pickaxe = Config.Pickaxes[2]                    -- 단계·레벨·존 번호로 접근 (1부터)
local stone = Config.ById.Ore.Stone                   -- id로 접근
local damage = Config.Formulas.swingDamage(pickaxeTier, strLevel)
local hits = Config.Formulas.hitsToBreak(stone.hp, damage)
local speed = Config.Formulas.walkSpeed(spdLevel, strLevel, bagKg, capacityKg)

-- 확률 추첨 (서버): 굴림은 1~10000 정수, 표는 만분율(bp)
local roll = random:NextInteger(1, Config.Meta.oddsTotalBp)
local rarityId = Config.Formulas.drawFromOdds(Config.CoinEggs.odds, roll)
local label = Config.Formulas.formatBp(Config.CoinEggs.odds.Epic)   -- "3.5%"

if Config.isFeatureEnabled("Pets") then ... end       -- 지금 단계(Config.Rollout.currentPhase)에서 켜졌나
```

지켜야 할 것:

1. **숫자는 Config에만 둔다.** 다른 코드에 `15`, `10`, `1.2` 같은 숫자를 직접 쓰지 않는다.
2. **id는 저장 키다.** 영문 id와 단계 번호만 프로필에 저장하고, 이름·가격·수치는 저장하지 않는다. id는 바꾸거나 재사용하지 않고 새 항목은 뒤에 붙인다. 이렇게 하면 숫자를 바꿔도, 펫·환생 같은 2단계 시스템을 나중에 붙여도 세이브 이전이 필요 없다. `Config.Save.profileContents`의 항목은 처음부터 기본값으로 프로필 템플릿에 넣어 둔다.
3. **확률은 만분율 정수다.** 소스에는 `pct(2.7)`로 쓴다(소수 둘째 자리까지만 허용). 합이 정확히 10000이어야 하고 `validate()`가 막는다.
4. **기획안 표의 반올림 값을 다시 계산해서 덮어쓰지 않는다.** 파이썬 `round()`는 .5를 짝수로 반올림해서 Luau의 `math.round`와 다른 칸이 있다(3절 D3~D5).
5. **동결되어 있다.** 바꿔야 하는 표는 `table.clone`해서 쓴다.
6. 숫자를 바꿀 때는 `Config.Meta.configVersion`을 올리고 `Config.validate()`와 `Config.audit()`를 돌린다. `validate()`는 오류(필수 필드, 확률 합, 단조 증가, 참조 오류)를, `audit()`는 기획안 규칙에서 벗어난 곳(성장 배율, 예시값, 합계)을 경고로 돌려준다. `validate({ config = 후보표 })`로 밸런스 패치 후보를 미리 검사할 수 있다.

### 지금 단계(1주 차 프로토타입)에 필요한 값

| 쓰임 | Config |
|---|---|
| 존 1 광석 3종·리스폰·깊이 | `Zones[1]`, `Ores[1..3]`, `OreGrades[*].respawnSeconds`, `DepthBands` |
| 홀드 채광·서버 검사 | `Mining.rangeStuds`(10), `Mining.holdInputs`, `Formulas.swingDamage`, `Formulas.hitsToBreak`, 곡괭이 `swingInterval` |
| kg 가방·무게 감속 | `Bags[1..3]`, `Movement`, `Formulas.walkSpeed`, `Security.speedToleranceRatio`(1.2) |
| 판매·업그레이드 | `Pickaxes[2]`(25코인), `Bags[2..3]`(15·80코인), `Formulas.sellMultiplier({})` = 1 |
| 저장 | `StartingState`, `Save.profileContents` |
| 15분 테스트 | `First15` 1~3·5단계(`Roadmap`의 `Prototype` 기능) |

기구가 아직 없으면 근력·스피드는 시작 값에 머문다. 기획안과 시뮬레이터의 시작은 Lv 1(합 2, 가득 찬 가방 49% 감속)이고, 이때 데미지 배율은 ×1.01(공식 `1 + 0.01 × Lv`)이라 돌 곡괭이(8 × 1.01)는 돌(HP 8)을 한 방에 깨고 낡은 곡괭이(4 × 1.01)는 2타가 걸린다. 기획안의 "돌 곡괭이에서 한 방" 설명과 맞는다. (같은 폴더의 아키텍처 안 B는 1주 차에 0·0 고정을 제안한다. 7절 X6.)

## 3. 기획안 ↔ 시뮬레이터 교차 검증

### 3.1 방법

1. 기획안 마크다운의 표 22개를 파싱하고, `balance.py`·`rebirth.py`·`stepup.py`의 함수로 같은 표를 다시 계산해 서로 대조했다.
2. 시뮬레이터를 직접 돌려 문서의 결과 숫자를 재현했다(`python -I`). 문서 값과 모두 같았다: 마지막 포탈 무과금 15h05m·라이트 7h41m·헤비 3h11m·기구 위 10% 16h15m, 첫 환생 3.4h·존 8 첫 도달 21.8h·★8 92.7h·★10 271.1h(라이트 137.2h), 한 바퀴 377/485로벅스·평균 299/488·중앙값 198/485·최악 754/970. 무과금 존 진입 상태 표는 시드 7개 중앙값과 같다.
3. 파이썬의 짝수 반올림이 만든 값을 찾으려고 `round`를 "올림(half-up)"으로 바꿔 모든 표를 다시 계산했다. 값이 바뀐 칸은 3개뿐이다(D3~D5).
4. 이 PC에는 Luau 실행기가 없어서, `Config.luau`를 읽어 실행하는 작은 Luau 해석기(파이썬)를 임시로 만들어 모듈을 직접 돌렸다. `validate()`·`audit()`·공식 21개를 실행하고 결과를 기획안·시뮬레이터와 대조했다.

### 3.2 결과

- 기획안 표·공식 대조 6,988건이 모두 일치한다(광석 24종의 값·HP·무게, 곡괭이 16·가방 14·집 8·기구 8단계·펫 7·알 가격 8·스텝업 10단계·환생 10단계·상품 가격, 그리고 공식 21개를 시뮬레이터 함수 또는 기획안의 예시값과 수천 개 입력으로 비교). 3.3의 차이는 일치 판정에서 따로 뺀 칸이다.
- 일부러 값을 깨뜨리는 변이 테스트 105건(확률 합 ±0.01%, 단계 역전, 필드 누락, 참조 오류, 중복 id·asset ID 등 93건, 표 구조가 통째로 사라진 경우 12건)을 `validate()`와 `audit()`가 모두 잡았다. 구조가 깨져도 오류를 던지지 않고 문제 목록의 한 줄로 돌려준다.
- 지금 `Config.validate()`는 `{}`, `Config.audit()`는 `{}`다. `validate({ requireProductIds = true })`는 상품 33개의 asset ID 미설정 33건이다(정상).
- 정적 점검: 정의되지 않은 전역, `string.format` 자리 수 불일치, 중복 키, 타입 선언과 다른 필드 이름 모두 없음(타입 붙은 항목 176개).

### 3.3 불일치 목록

"사용한 값"의 기본은 기획안 표다. 기획안 표와 시뮬레이터 계산이 갈린 곳만 적었다.

| # | 항목 | 기획안 | sim | Config에 쓴 값 | 이유·영향 |
|---|---|---|---|---|---|
| D1 | 곡괭이 상자 3단계 확정 칸 확률 | 영웅 71.1% / 전설 24.4% / 신화 4.4% (합 99.9%) | `stepup.py`의 재정규화: 71.111 / 24.444 / 4.444 (합 100) | 71.1 / 24.5 / 4.4 (합 100.0) | 정책상 표시 확률의 합은 정확히 100%여야 하고 `validate()`가 막는다. 0.1%p를 전설에 붙여 기획안의 신화 4.4%는 그대로 두었다(상위 등급 확률을 부풀리지 않음). 신화는 정확값보다 0.044%p 낮다. 나머지 확정 칸 3개(펫 3·4단계, 곡괭이 4단계)는 기획안 값이 이미 합 100%다 |
| D2 | 캠프 자동 채광 기준 DPS(존 진입 권장 곡괭이) | 표의 1회 데미지 ÷ 스윙 간격: 존 4(7단계) 500, 존 5(9단계) 2,054, 존 6(11단계) 8,182, 존 7(13단계) 32,667, 존 8(15단계) 129,630 | `pick_dps(2z−1)` = 8×2^(2z−2): 512, 2,048, 8,192, 32,768, 131,072 (존 1~3은 8/32/128로 같음) | 기획안(데미지 ÷ 간격). `Formulas.pickaxeDps` | 차이는 존 4에서 −2.3%가 최대다. 캠프 수입 계산에만 영향. 곡괭이 표의 "초당 데미지" 열도 같은 이유로 `pick_dps(t)`와 다르다(2단계 17 vs 16, 7단계 500 vs 512, 10단계 4,000 vs 4,096 등). Config는 이 열을 저장하지 않고 계산한다 |
| D3 | 존 2 코인 알 가격 | 280 | `round_nice(285.0)` = 280(짝수 반올림). 올림이면 290 | 280 | 표를 다시 계산하면 290이 나온다. 표를 그대로 쓴다 |
| D4 | 사암(존 2 일반) 무게 | 1.2 | 정확값 1.25. `round(1.25, 1)` = 1.2. 올림이면 1.3 | 1.2 | 위와 같다 |
| D5 | 가방 12 해금 존 | 7 | `candidates()`의 `int(round(1.75×6))+1`에서 `round(10.5)` = 10(짝수 반올림) → 존 6에서 가방 11까지. 올림이면 12까지(존 6) | 7(기획안 = sim) | 기획안과 sim은 같다. 다시 계산할 때만 어긋나는 함정이라 적어 둔다 |
| D6 | 환생 비용 ★5~★10 | 138B / 344B / 859B / 2.15T / 5.37T / 13.4T | `rebirth.py` 정확값 137.5B / 343.75B / 859.375B / 2,148.4375B / 5,371.09B / 13,427.73B | 기획안 값(반올림). ★11+는 ★10 값 13.4T에 ×2.5씩 | 최대 0.36%(★5) 차이. `audit()`가 비용 규칙(요구 존 포탈 비용 × 5, ★4 이후 ×2.5)과 0.5% 안에서 맞는지 본다. ★11 비용은 33.5T(기획안 값 기준)이고 정확값 기준은 33.57T다 |
| D7 | 펫 가방 보너스 "존 8 알" | +14% / +28% / +96% / +413% | 정확값 13.75 / 27.5 / 96.25 / 412.5 | 계산은 공식(`Formulas.petBagBonus`)의 정확값. 기획안의 정수 값은 `docBagBonusZone8Pct`로 저장 | 기획안은 정수 %로 반올림해 표기했다. `audit()`가 ±0.5%p 안인지 본다 |
| D8 | 광석 표 반올림 | 가치·HP는 유효숫자 2자리, 무게는 소수 1자리 | 정확 공식값. 최대 차이: 미스릴 HP 110,000 vs 114,688(−4.1%), 금 가치 1,500 vs 1,536(−2.3%), 사암 무게 1.2 vs 1.25(−4%) | 기획안 표 그대로(`sig2`와 같은 규칙) | `audit()`가 존 성장 규칙(×8/×4/×1.25)에서 6% 넘게 벗어나면 경고한다 |
| D9 | 트립 시간 모델 | "광석 수 × (타수 × 스윙 간격 + 0.5초) + 왕복 거리 ÷ 이동속도(복귀 시 무게 감속) + 판매 2초" | 광석 사이 이동 0.5초를 `0.5 ÷ (1 − 0.5 × 감속)`로 늘리고(근력 Lv 1에서 약 0.66초), 나갈 때는 빈 가방 속도·돌아올 때만 가득 찬 감속을 쓴다 | 상수(0.5초, 2초)만 `Benchmarks.tripModel`에 저장. 트립 시뮬레이션 공식은 구현하지 않음 | 게임 규칙이 아니라 시뮬레이터 모델이다. 시뮬레이션을 재현하려면 balance.py의 `trip()`을 따른다 |
| D10 | 무과금 진입 상태 표의 "기구 Lv" 열 | 존 4: 9 | 시드 7개 중앙값: 벤치프레스(근력) 9, 러닝머신(스피드) 10 | 9(기획안). 열은 벤치프레스 기준으로 읽었다 | 문서에 열 정의가 없다 |

실행 메모: `python -I sim/rebirth.py`는 `ModuleNotFoundError: No module named 'balance'`로 실패한다. `-I`가 스크립트 폴더를 `sys.path`에서 빼기 때문이다. `sys.path.insert(0, "<sim 폴더>")`를 먼저 넣는 얇은 실행 스크립트로 돌리면 된다(`balance.py`·`stepup.py`는 `-I`로 그대로 돈다).

### 3.4 기획안 안의 모순과 오탈자 (데이터는 표를 따랐다)

| # | 내용 | 쓴 값 |
|---|---|---|
| I1 | 리스크 표는 "5로벅스 첫 결제 상품 3종(기구 x2, 펫 알 1단계, 곡괭이 1단계)"이라고 하고, 핵심 요약은 스텝업 가챠 2종이 "5로벅스에서 시작"한다고 한다. 그런데 곡괭이 상자 1단계는 가격 표와 `stepup.py` 모두 9로벅스다 | 9로벅스. `Business.firstPurchaseProductIds`에는 세 상품을 그대로 적고 주석으로 표시 |
| I2 | 자동 채광 비중: 핵심 요약은 "수입의 10~23%", 진입 상태 표는 존 6이 9% | 표의 값(9~23%) |
| I3 | "필요 총 Lv은 … 무과금 유저가 포탈 비용을 모을 때쯤 갖는 레벨의 약 80%": 진입 상태 표와 비교하면 존 2는 62%, 존 3은 66%, 존 4는 76%, 존 5~8은 81~83% | 필요 총 Lv 표의 값(10/25/50/80/105/135/160) |
| I4 | 오탈자: "테트"(집 Lv 1 외형, 텐트로 읽음), "때쥐"(때까지), "쾔"(캔) | 집 Lv 1 이름은 `텐트`(id `Tent`) |
| I5 | 스텝업 5단계 "신화 확률 2배": 펫 알은 비밀도 2배(0.3% → 0.6%), 곡괭이 상자는 신화만 2배(2% → 4%) | 확률표 그대로 |
| I6 | "신화 이상 천장"이 확정 시 비밀까지 줄 수 있는지 적혀 있지 않다. `stepup.py`는 천장 칸에서 신화를 정확히 준다 | 신화 정확히(`StepUp.banners[*].pity.resolvesTo`) |

## 4. 기획안에 값이 없어 정한 것 (가정)

코드에서는 `가정` 주석으로 표시했다. 확인되면 Config 값만 바꾸면 된다.

| # | Config 위치 | 가정 | 근거 |
|---|---|---|---|
| A1 | `Server.maxPlayers` | 서버 8명. 현재 Studio 설정은 50명이라 맞춰야 한다 | 기획안 맵 배치, GAME_DESIGN §4 |
| A2 | `DepthBands` | 거리 50/130/240은 대표값이다. 구간 경계·노드 수·밀도는 정하지 않았다 | 레벨 디자인(디자인팀)이 정할 일 |
| A3 | `Mining.doubleDropAddsWeight` | 더블 드롭은 가치만 늘리고 가방 무게는 늘리지 않는다 | `balance.py trip()` |
| A4 | `RarePickaxeRules`, `Formulas.rarePickaxeMultiplier` | 중복 +5%는 등급 배율에 `(1 + 0.05 × 횟수)`를 곱한다(합연산), 최대 5회 | 문서에 합산 방식이 없다 |
| A5 | `CoinEggs.luckTakesFromRarity` | "행운의 알"이 올린 영웅 확률(+0.5%p/Lv)만큼 일반 확률에서 뺀다 | 표시 확률의 합이 100%여야 한다 |
| A6 | `Camp.minedOreGrade`, `Camp.appliesSellMultiplier` | 캠프 펫은 그 존의 일반 광석만 캐고, 수레 정산에도 판매 배율이 붙는다 | `balance.py passive_rate()` |
| A7 | `StepUp.banners[*].pity` | 천장 칸은 신화를 정확히 주고, 신화 이상을 얻으면 카운터가 0이 된다 | `stepup.py` |
| A8 | `Formulas.sellMultiplier` | 판매 배율은 (2배 코인) × (VIP 1.2) × (환생 `1 + 0.3★ + 0.02×토큰`) × (`1 + 집 보너스`) 곱연산. 코인 부스트와 그룹·좋아요 보너스도 곱연산으로 붙인다 | 앞의 4개는 `sell_mult()`와 `rebirth.py`. 뒤의 2개는 기획안에 합성 규칙이 없다 |
| A9 | `Rebirth.tokenTree` | 캠프 확장 외 노드는 레벨당 토큰 1개 | `rebirth.py`: 토큰 1개 = 판매 +2% |
| A10 | `Tutorial.startingPets` | 튜토리얼 펫은 일반 등급, 존 1 부화 | `balance.py` 시작 상태 |
| A11 | `Abyss.perFloor.weightGrowth` | "무게 +3%"는 층별 복리(×1.03). 기준 광석은 존 8, 첫 층의 배율(×1인지 ×2.2인지)은 미정 | ×2.2·×2와 같은 층별 표기 |
| A12 | `Abyss.pickaxeEnhancement` | "비용 ×3"의 기본 비용이 기획안에 없어 값을 넣지 않았다. 심연 결정 지급량도 없다 | 구현 전 확정 필요 |
| A13 | `Retention.attendance`, `playtimeRewardMinutes` | 1~6일차의 일차별 배정과 플레이타임 보상의 세부 내용은 미정. 보상 종류 목록만 넣었다 | 디자인 확인 필요 |
| A14 | `Formulas.strDamageMultiplier` | 근력 Lv 1의 데미지 배율은 ×1.01 | 표(Lv 25 ×1.25 …)와 `1 + 0.01 × Lv`가 맞는다 |
| A15 | `Formulas.effectiveBagCapacity` | 도감 +2%·환생 "큰 주머니"도 `(1 + 펫 합 + 가방 패스 + …)`에 합산 | 기획안 공식은 펫과 가방 패스까지만 적었다 |
| A16 | `Roadmap.phases[*].features`, `Rollout.currentPhase` | 어느 기능이 어느 단계에서 켜지는지는 로드맵 그림과 본문에서 읽었다. 튜토리얼은 프로토타입, 리텐션 장치·일일/주간 퀘스트·코드는 단계 미배정 | 로드맵 그림, "출시 빌드에서 빠지는 것" |
| A17 | `First15.milestones[*].step` | 온보딩 퍼널 단계 번호 1~6은 마일스톤 순서대로 붙였다 | LogOnboardingFunnelStepEvent |
| A18 | 영문 id 전부 | 영문 id는 개발팀이 정했다. 저장 키가 되므로 확정 전에 검토가 필요하다. 존 6 `CrystalChasm`은 "끝없는 심연(Abyss)"과 헷갈리지 않게 골랐다 | 이름 규칙: PascalCase, 한글 이름은 `name` |
| A19 | `Business.targetAgeGroup` 등 | 기획안의 결정 사항(타깃 10대, 박리다매)을 값으로 옮겼다 | 결정 사항 |
| A20 | 영어 표시 | Config에는 한글 `name`과 영문 id만 있다. 영어 표시는 id를 키로 한 번역표로 붙인다 | "한국어·영어 동시 출시" |

## 5. 확인이 필요한 질문 (PM·CEO)

1. D1: 곡괭이 상자 3단계 확정 칸을 71.1 / 24.5 / 4.4로 정했다. 71.11 / 24.44 / 4.45처럼 소수 둘째 자리로 표시하는 쪽이 좋은가?
2. I1: 5로벅스 첫 결제 상품을 "기구 x2, 펫 알 1단계, 곡괭이 1단계" 3종으로 둘 것인가? 곡괭이 상자 1단계를 5로벅스로 내릴지, 문구를 고칠지 정해야 한다.
3. 프로토타입은 존 1만 있는데 첫 15분 흐름의 마지막 단계는 "포탈 2 해금(400코인, 총 Lv 10)"이다. 존 2가 없으니 해금 연출까지만 넣을지 정해야 한다. 기구·펫·상품이 나오는 4단계도 같은 문제다(`First15.milestones[*].feature`가 아직 꺼진 기능을 가리킨다).
4. A1: 플레이스의 서버 인원을 50명에서 8명으로 바꾸는 시점(Studio 작업이라 디자인 단계에서는 하지 않았다).
5. A11·A12: 끝없는 심연의 첫 층 배율, 곡괭이 강화의 기본 비용, 심연 결정 지급량.
6. A13·A16: 출석·플레이타임·퀘스트·코드를 어느 단계에 넣을 것인가. 일차별 보상표가 필요하다.
7. A18: 영문 id 목록(특히 저장 키가 되는 것) 승인.
8. A2: 깊이 구간 경계와 광석 노드 수·밀도는 디자인팀 레벨 설계와 맞춰야 한다.

## 6. 한계와 다음 단계

- **실제 Luau 컴파일러와 타입 검사기는 돌리지 못했다.** Studio를 건드리지 않는 단계라 파이썬 해석기로만 실행했다. 구문은 해석기가 통과했지만 Studio의 Script Analysis(`--!strict`)가 경고를 낼 수 있다. 첫 작업으로 Studio에 이 파일을 ReplicatedStorage > Shared > Config로 옮겨 `require`하고 `Config.assertValid()`와 `Config.audit()`가 빈 결과인지, Script Analysis에 오류가 없는지 확인한다. 숫자는 기획안·시뮬레이터와의 대조 6,988건을 통과했으니, Studio에서 문제가 나면 구문·타입 경고부터 본다.
- 임시 검증 스크립트(해석기, 기획안 표 파서, 대조·변이 테스트)는 세션 임시 폴더에 있다. 저장소에는 넣지 않았다. 기획안이 계속 바뀌므로 필요하면 `departments/dev/tools/`로 옮겨 다시 돌릴 수 있게 정리한다.
- 파일이 크다(2,411줄, 약 110,000자). 그중 검사 구간(`validate`·`audit`, 약 46,000자)은 클라이언트가 쓰지 않는다. Studio 입력 도구가 한 번에 못 받거나 크기가 부담되면 검사 구간을 `ConfigCheck` 모듈로 분리한다(7절 X1과 같은 방향).
- 확률·가격·상품 ID는 출시 점검 게이트(`Config.assertValid({ requireProductIds = true })`)에서 다시 확인한다. 게임 패스·개발자 상품을 Creator Hub에서 만든 뒤 `assetId`를 채운다.
- 기획안이 바뀌면: Config의 해당 칸 수정 → `configVersion` 증가 → `validate()`·`audit()` → 3~5절 갱신 순서로 한다.

## 7. 아키텍처 안 B(`architecture-B.md`)와의 정합

작업 중에 같은 폴더에 올라온 `architecture-B.md`(1주 차 프로토타입 아키텍처, 안 B)를 읽고 대조했다. 어느 안으로 갈지는 PM이 정한다. 숫자는 일치하고(곡괭이 16·가방 14 표, 채광 범위 10, 속도 허용 1.2배·1초 검사, 광석 3종 값, 깊이 거리 50/130/240, 리스폰 15/30/60초, 튜토리얼 보상 합 100, 기구 레벨 시작 1), 모양과 규약이 다르다.

| # | 안 B | 이 Config | 맞추는 방법 |
|---|---|---|---|
| X1 | `Shared.Config`는 집계 모듈 + 영역별 자식 6개(Core·Player·World·Items·Tutorial·Ui). 자식은 데이터만(함수 없음), 공식은 `Shared.Formulas`, 검사는 `SelfTest.config()` | 단일 모듈. 데이터 + `Formulas`(순수 함수) + `validate`·`audit`·`assertValid` | 기계적으로 쪼갤 수 있다. Items ← `Pickaxes`·`Bags`, World ← `OreGrades`·`DepthBands`·`Zones`·`Ores`·`Mining`, Player ← `StartingState`·`Movement`·`Security`, Tutorial ← `Tutorial`·`First15`, Core ← `Save`·`Analytics`·`Server`. 함수는 `Shared.Formulas`와 `SelfTest`로 옮긴다. 공식·검사 로직은 이 파일에서 검증을 마쳤으니 그대로 옮기면 된다 |
| X2 | 필드 이름이 PascalCase(`Damage`, `Interval`, `Price`, `Capacity`, `Zone`) | camelCase(`damage`, `swingInterval`, `priceCoins`, `capacityKg`, `unlockZone`) | 이름 규칙을 하나로 정해야 한다. 규칙만 정하면 일괄 치환이다 |
| X3 | 이름은 `NameKey`만 두고 Config에 한국어 이름을 쓰지 않는다(§12.5). 문구는 `Strings`(ko/en) | 한글 `name` + 영문 `id`(PM 지시) | `Strings` 키를 id로 만들 수 있다(`ore_Stone` ↔ `ById.Ore.Stone`). 이 Config의 `name`을 `Strings.ko` 시드로 옮기면 된다 |
| X4 | 확률을 소수로 적는다(`Shares = { Common = 0.60, … }`, 합 1) | 만분율 정수(합 10000) | 소수는 `0.6 + 0.4` 같은 합 검사에 부동소수점 오차가 생기고, 서버 추첨(정수 굴림)과 표시가 어긋날 수 있다. 정수 방식을 권한다 |
| X5 | 깊이 구간 id가 `Entrance`·`Mid`·`Deep` | 같다(`Mid`로 맞췄다) | `Band` 속성값이 되므로 하나로 고정한다 |
| X6 | 1주 차 근력·스피드 0·0 고정(`Week1Stats`). 가득 찬 가방 속도 8.0(−50%) | 기획안·시뮬레이터의 시작은 Lv 1(합 2). 가득 찬 가방 49% 감속(스피드 Lv 1이면 속도 약 8.30), 데미지 ×1.01 | PM 결정(안 B §17-2). 공식은 Lv 0도 받는다(`walkSpeed(0, 0, 10, 10)` = 8.0, `strDamageMultiplier(0)` = 1). `StartingState.strLevel/spdLevel`은 기획안대로 1로 두었으니 0 고정은 안 B의 `Modifiers`가 덮어쓰면 된다 |
| X7 | 튜토리얼 단계별 보상 5/10/10/15/25/35 = 100 | `Tutorial.rewardCoins = 100`(합계만) | 합계는 같다. 분배표는 안 B의 `Config.Tutorial`이 갖는다 |
| X8 | 기획안에 없는 엔지니어링 값을 Config에 둔다: 리모트 이름·레이트 리밋, 속성·태그 이름, 저장 설정, UI 토큰, 채광 구현 상수(`RangeSlack` 등), 노드 최소 개수 | 기획안에 없는 값은 넣지 않았다 | 안 B의 자식 모듈이 갖는다. 이름이 겹치지 않는다 |
| X9 | 시작 상태 `Player.Start = { Coins, PickaxeTier, BagTier, ZoneMax }`, 기구 `MachineLevels = { Str = 1, Spd = 1 }` | `StartingState`(필드 이름이 다름), `machineLevels = { BenchPress = 1, Treadmill = 1 }` | 값은 같다. 이름 규칙(X2)에 맞춰 하나로 한다 |
