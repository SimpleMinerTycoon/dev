# Config 노트 · 개발팀 (balance/config)

| 항목 | 내용 |
|---|---|
| 대상 파일 | `src/ReplicatedStorage/Shared/Config.luau` (Studio에서는 ReplicatedStorage > Shared > Config, ModuleScript). 서버 전용 짝: `src/ServerScriptService/Server/Security/SecurityConfig.luau`(8절). **2026-11-10부터 이 한 파일은 `Config/init.luau`(집계) + 자식 모듈로 나뉘었고 검사 함수는 `Server/Core/ConfigCheck.luau`로 옮겼다. `SecurityConfig`의 경로도 `Server/Security/`로 정해졌다(9절).** 아래 1~8절은 나누기 전의 기록이다 |
| 숫자의 원본 | `docs/SimpleMinerTycoon_기획안.md` **v0.3** (2026-11-09, @정민). 1~7절은 v0.1 기준으로 쓴 기록이고, v0.3에서 바뀐 것은 8절에 있다 |
| 교차 검증 대상 | `sim/balance.py`, `sim/rebirth.py`, `sim/stepup.py` |
| 작성 | 2026-11-09, 설계 단계. 같은 날 v0.3 동기화(8절). Studio는 건드리지 않았고 커밋도 하지 않았다 |

기획안이 바뀌면 이 노트의 3~5절을 같이 고친다. v0.3 동기화의 변경 목록은 8절, 3절의 교차 검증 수치는 v0.1 기준이다.

## 1. 무엇을 만들었나

기획안의 모든 표·공식·규칙을 담은 ModuleScript 하나다. 서버와 클라이언트가 같이 읽고, 불러온 뒤에는 읽기 전용(깊은 동결)이다.

| Config 위치 | 담은 것 | 기획안 절 |
|---|---|---|
| `Meta` `Server` `Security` `Rules` `Save` `Analytics` `Privacy` `Accessibility` `StartingState` | 서버 5명·광장 포탈 8개·집 부지 임시 8칸(미정), 공개 보안 표는 `serverAuthoritative` 하나(허용 속도 비율·검사 주기는 서버 전용 모듈로 이동), "하지 않는다" 규칙 15개, 프로필에 담을 항목 16개, 분석 API 용도, 개인정보 원칙, 모바일 80%, 시작 상태 | 월드·포탈 구조(맵 배치), 기술 구조, 첫 15분 |
| `Rarities` `OreGrades` `DepthBands` `Zones` `ZoneGrowth` `Ores` `Mining` | 등급 7개, 광석 등급 배율·리스폰(15/30/60초), 깊이 3구간(거리·등급 구성), 존 8개(영문 id·한글 이름·포탈 비용·필요 총 Lv·권장 곡괭이), 광석 24종(가치/HP/무게), 존 성장 규칙(×8/×4/×1.25/×17.5), 채광 범위 10스터드·홀드 입력 | 코어 루프, 월드·포탈 구조 |
| `Pickaxes` `RarePickaxes` `RarePickaxeRules` | 곡괭이 16단계, 희귀 곡괭이 4등급(배율·더블 드롭·효과), 중복 +5%·최대 5회 | 곡괭이 |
| `Bags` `Movement` `Stats` | 가방 14단계, 이동 공식 상수와 표의 예시값, XP 곡선(20 XP·×1.12)·근력 +1%/Lv | 가방과 무게, 근력·스피드 |
| `Machines` `MachineBoosts` `Houses` | 기구 공식 상수(×1.3·×1.55)와 예시표, 기구 속도 배율 8단계, 집 8레벨 | 근력·스피드와 훈련 기구, 집 |
| `Pets` `CoinEggs` `Camp` | 펫 7등급(가방 보너스·자동 채광력·획득처·존 보정), 코인 알 가격(존별)·확률, 캠프 규칙 | 펫 |
| `StepUp` `GamePasses` `DevProducts` `Policy` `Business` `Ads` | 스텝업 랜덤 상자 2배너(단계·가격·확정 칸·확률·천장 50), 패스 6종, 개발자 상품, 정책·매출 숫자, 광고 규칙(보상형 광고는 출시 빌드 제외) | 랜덤 상자(유료 랜덤 아이템)와 수익화 |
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
7. **보안 임계값은 Config에 넣지 않는다.** 이 파일은 모든 클라이언트로 복제된다. 이동 검사의 허용 비율·검사 주기와 앞으로 생길 슬랙·유예·점수·킥 기준은 서버 전용 모듈(8.3절)에 둔다. `validate()`가 `Config.Security`에 허용 목록 밖의 키가 생기면 막는다. 코드 목록처럼 서버만 알아야 하는 값도 같다.

### 지금 단계(1주 차 프로토타입)에 필요한 값

| 쓰임 | Config |
|---|---|
| 존 1 광석 3종·리스폰·깊이 | `Zones[1]`, `Ores[1..3]`, `OreGrades[*].respawnSeconds`, `DepthBands` |
| 홀드 채광·서버 검사 | `Mining.rangeStuds`(10), `Mining.holdInputs`, `Formulas.swingDamage`, `Formulas.hitsToBreak`, 곡괭이 `swingInterval` |
| kg 가방·무게 감속 | `Bags[1..3]`, `Movement`, `Formulas.walkSpeed`, 서버 전용 `SecurityConfig.Move.SPEED_MULT`(1.2, 8.3절) |
| 판매·업그레이드 | `Pickaxes[2]`(25코인), `Bags[2..3]`(15·80코인), `Formulas.sellMultiplier({})` = 1 |
| 저장 | `StartingState`, `Save.profileContents` |
| 15분 테스트 | `First15` 1~3·5단계(`Roadmap`의 `Prototype` 기능) |

기구가 아직 없으면 근력·스피드는 시작 값에 머문다. 기획안과 시뮬레이터의 시작은 Lv 1(합 2, 가득 찬 가방 49% 감속)이고, 이때 데미지 배율은 ×1.01(공식 `1 + 0.01 × Lv`)이라 돌 곡괭이(8 × 1.01)는 돌(HP 8)을 한 방에 깨고 낡은 곡괭이(4 × 1.01)는 2타가 걸린다. 기획안의 "돌 곡괭이에서 한 방" 설명과 맞는다. (같은 폴더의 아키텍처 안 B는 1주 차에 0·0 고정을 제안한다. 7절 X6.)

## 3. 기획안 ↔ 시뮬레이터 교차 검증

> v0.1 기획안 기준으로 한 검증 기록이다(이 PC의 임시 Luau 해석기로 돌렸다). v0.3 동기화 뒤의 검증은 8.5절.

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
| A1 | `Server.maxPlayers` | ~~서버 8명~~ → v0.3에서 **5명**으로 확정(8.1절 C1). 플레이스 설정(크리에이터 허브)도 5명으로 확인됨 | 기획안 v0.3 맵 배치, GAME_DESIGN §4 |
| A2 | `DepthBands` | 거리 50/130/240은 대표값이다. 구간 경계·노드 수·밀도는 정하지 않았다 | 레벨 디자인(디자인팀)이 정할 일 |
| A3 | `Mining.doubleDropAddsWeight` | 더블 드롭은 가치만 늘리고 가방 무게는 늘리지 않는다 | `balance.py trip()` |
| A4 | `RarePickaxeRules`, `Formulas.rarePickaxeMultiplier` | 중복 +5%는 등급 배율에 `(1 + 0.05 × 횟수)`를 곱한다(합연산), 최대 5회 | 문서에 합산 방식이 없다 |
| A5 | `CoinEggs.luckTakesFromRarity` | "행운의 알"이 올린 영웅 확률(+0.5%p/Lv)만큼 일반 확률에서 뺀다 | 표시 확률의 합이 100%여야 한다 |
| A6 | `Camp.minedOreGrade`, `Camp.appliesSellMultiplier` | 캠프 펫은 그 존의 일반 광석만 캐고, 수레 정산에도 판매 배율이 붙는다 | `balance.py passive_rate()` |
| A7 | `StepUp.banners[*].pity` | 천장 칸은 신화를 정확히 주고, 신화 이상을 얻으면 카운터가 0이 된다 | `stepup.py` |
| A8 | `Formulas.sellMultiplier` | 판매 배율은 (2배 코인) × (VIP 1.2) × (환생 `1 + 0.3★ + 0.02×토큰`) × (`1 + 집 보너스`) 곱연산. 코인 부스트와 그룹 가입 보너스도 곱연산으로 붙인다 | 앞의 4개는 `sell_mult()`와 `rebirth.py`. 뒤의 2개는 기획안에 합성 규칙이 없다 |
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
| A19 | `Business.targetAgeGroup` 등 | 기획안의 결정 사항(타깃 10대, 저가 상품 중심의 가격 정책)을 값으로 옮겼다 | 결정 사항 |
| A20 | 영어 표시 | Config에는 한글 `name`과 영문 id만 있다. 영어 표시는 id를 키로 한 번역표로 붙인다 | "한국어·영어 동시 출시" |
| A21 | `Server.homePlots`, `homePlotsDecided` | 집 부지 수는 정해지지 않았다. 8은 모양을 지키려는 임시 값이고 `homePlotsDecided = false`. 조건은 `homePlots >= maxPlayers` | 기획안 v0.3 '맵 배치'(CEO 검토 중, 2주 차 집 작업 전에 결정) |
| A22 | `Ads.rewardedVideo.enabledAtLaunch`, `hiddenBelowMinAge` | 출시 빌드에는 보상형 광고가 없다(false). 출시 후에 켜는 방법은 기획안에 없어, 켤 때 값과 `validate()`의 검사를 함께 바꾸게 했다 | 기획안 v0.2 '광고' |
| A23 | `Policy.koreaDisclosureScopeConfirmed` | 한국 확률 공개 의무의 적용 범위는 확인 전(false). 확인되면 true | 기획안 v0.2 |
| A24 | `Privacy` | 개인정보 처리 원칙을 불리언 둘과 대외 문구 하나로 옮겼다 | 기획안 v0.2 |
| A25 | `StepUp.displayName`, `paidRandomItemName` | 화면 이름은 '스텝업 랜덤 상자'·'랜덤 상자'. 배너 이름('프리미엄 펫 알', '곡괭이 상자')은 기획안 표 그대로 | 기획안 v0.2 |
| A26 | 서버 전용 `SecurityConfig.Move` | `SPEED_MULT`·`WINDOW` 이름은 보안 기준서 §4.3을 따랐다. 기획안의 '1초마다 검사'를 검사 창과 주기가 같은 1초로 읽었다 | 보안 기준서 §4.3, 안 A D9 |

## 5. 확인이 필요한 질문 (PM·CEO)

1. D1: 곡괭이 상자 3단계 확정 칸을 71.1 / 24.5 / 4.4로 정했다. 71.11 / 24.44 / 4.45처럼 소수 둘째 자리로 표시하는 쪽이 좋은가?
2. I1: 5로벅스 첫 결제 상품을 "기구 x2, 펫 알 1단계, 곡괭이 1단계" 3종으로 둘 것인가? 곡괭이 상자 1단계를 5로벅스로 내릴지, 문구를 고칠지 정해야 한다.
3. 프로토타입은 존 1만 있는데 첫 15분 흐름의 마지막 단계는 "포탈 2 해금(400코인, 총 Lv 10)"이다. 존 2가 없으니 해금 연출까지만 넣을지 정해야 한다. 기구·펫·상품이 나오는 4단계도 같은 문제다(`First15.milestones[*].feature`가 아직 꺼진 기능을 가리킨다).
4. ~~A1: 플레이스의 서버 인원을 50명에서 8명으로 바꾸는 시점~~ → 해결: v0.3에서 5명으로 정해졌고 CEO가 크리에이터 허브에서 바꿨다(GAME_DESIGN §4). 새 질문은 8.6절.
5. A11·A12: 끝없는 심연의 첫 층 배율, 곡괭이 강화의 기본 비용, 심연 결정 지급량.
6. A13·A16: 출석·플레이타임·퀘스트·코드를 어느 단계에 넣을 것인가. 일차별 보상표가 필요하다.
7. A18: 영문 id 목록(특히 저장 키가 되는 것) 승인.
8. A2: 깊이 구간 경계와 광석 노드 수·밀도는 디자인팀 레벨 설계와 맞춰야 한다.

## 6. 한계와 다음 단계

- **실제 Luau 컴파일러와 타입 검사기는 돌리지 못했다.** Studio를 건드리지 않는 단계라 파이썬 해석기로만 실행했다. 구문은 해석기가 통과했지만 Studio의 Script Analysis(`--!strict`)가 경고를 낼 수 있다. 첫 작업으로 Studio에 이 파일을 ReplicatedStorage > Shared > Config로 옮겨 `require`하고 `Config.assertValid()`와 `Config.audit()`가 빈 결과인지, Script Analysis에 오류가 없는지 확인한다. 숫자는 기획안·시뮬레이터와의 대조 6,988건을 통과했으니, Studio에서 문제가 나면 구문·타입 경고부터 본다.
- 임시 검증 스크립트(해석기, 기획안 표 파서, 대조·변이 테스트)는 세션 임시 폴더에 있다. 저장소에는 넣지 않았다. 기획안이 계속 바뀌므로 필요하면 `departments/dev/tools/`로 옮겨 다시 돌릴 수 있게 정리한다.
- 파일이 크다(2,523줄, 약 117,000자. v0.3 동기화 전에는 2,411줄). 그중 검사 구간(`validate`·`audit`, 약 49,000자)은 클라이언트가 쓰지 않는다. Studio 입력 도구가 한 번에 못 받거나 크기가 부담되면 검사 구간을 `ConfigCheck` 모듈로 분리한다(7절 X1과 같은 방향).
- 확률·가격·상품 ID는 출시 점검 게이트(`Config.assertValid({ requireProductIds = true })`)에서 다시 확인한다. 게임 패스·개발자 상품을 Creator Hub에서 만든 뒤 `assetId`를 채운다.
- 기획안이 바뀌면: Config의 해당 칸 수정 → `configVersion` 증가 → `validate()`·`audit()` → 3~5절 갱신 → 8절처럼 변경 기록 순서로 한다. 보안 임계값은 Config가 아니라 서버 전용 모듈에 넣는다.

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

## 8. v0.3 동기화 (2026-11-09)

기획안 v0.3(서버당 5명)과 정보보안팀의 Config 검토(`departments/security/reviews/2026-11-09-config-review.md` 발견 1)에 Config를 맞췄다. 1~7절은 v0.1 기준 기록이라 그대로 두고, 낡은 사실만 그 자리에서 고쳤다.

| 항목 | 내용 |
|---|---|
| 기준 | 기획안 v0.3의 변경 기록: v0.2(법무 문구·'랜덤 상자' 용어, 좋아요 보상 제외, 보상형 광고 출시 제외, 제한 유저 서버 거부, 개인정보 원칙), v0.3(서버당 5명, 집 부지 수 미정, 포탈 8개 그대로). 숫자와 게임 규칙은 v0.2에서 바뀌지 않았다 |
| 건드린 파일 | `Config.luau`, 이 노트, 새 파일 `src/ServerScriptService/Server/Security/SecurityConfig.luau`(서버 전용) |
| 하지 않은 것 | Studio는 건드리지 않았고 커밋도 하지 않았다. 다른 부서·다른 팀 문서는 고치지 않았다(8.4절에 목록) |
| `Meta` | `docVersion` "0.1" → "0.3", `docDate` "2026-11-08" → "2026-11-09", `configVersion` 1 → 2 |
| 크기 | 2,411줄 → 2,523줄. 내보낸 타입 34개 그대로, 최상위 표 43개 → 44개(`Privacy` 추가) |

### 8.1 바뀐 것 (이전 → 이후)

| # | Config 위치 | 이전 | 이후 | 근거 |
|---|---|---|---|---|
| C1 | `Server.maxPlayers` | 8 | **5** | v0.3 서버당 5명. 크리에이터 허브 설정이 5명이다(GAME_DESIGN §4). "Studio 설정은 50명" 주의 문구를 지웠다 |
| C2 | `Server.homePlots` | 8 (`maxPlayers`와 같아야 함) | 8, **임시 값**. 새 필드 `homePlotsDecided = false` | v0.3: 집 부지 수는 CEO 검토 중(2주 차 집 작업 전에 결정). 코드와 맵에 부지 수를 직접 쓰지 말고 이 값이나 맵에 놓인 부지 수에서 읽는다. 확정되면 값을 고치고 `homePlotsDecided = true` |
| C3 | `validate()` 서버 검사 | `maxPlayers == homePlots` | `homePlots >= maxPlayers`(플레이어마다 부지 1칸), `maxPlayers`는 1 이상의 정수, `portalsInPlaza == #Zones`(포탈은 존 수대로) | v0.3 |
| C4 | `Security.speedToleranceRatio` | 1.2 (공개 Config) | 삭제 → 서버 전용 `SecurityConfig.Move.SPEED_MULT = 1.2` | 보안 검토 발견 1, 보안 기준 SB-SV-03 |
| C5 | `Security.speedCheckIntervalSeconds` | 1 (공개 Config) | 삭제 → 서버 전용 `SecurityConfig.Move.WINDOW = 1` | 위와 같음 |
| C6 | `Security` 표 | 키 3개 | 키 1개 `serverAuthoritative`. `validate()`가 허용 목록(`SECURITY_PUBLIC_KEYS`) 밖의 키가 생기면 막는다 | 슬랙·유예·점수 같은 값이 같은 표에 다시 붙는 것을 막는다(검토가 지적한 '패턴'). 옛 `speedToleranceRatio < 1` 검사는 `SecurityConfig.validate()`로 옮겼다 |
| C7 | `Rebirth.keeps` | `"GachaPickaxes"` | `"RandomBoxPickaxes"` | v0.2 용어. 코드·저장 데이터가 아직 없어 이름을 바꿨다 |
| C8 | `Roadmap.phases[2].features` | `"StepUpGacha"` | `"StepUpRandomBox"` | 위와 같음. `Config.isFeatureEnabled("StepUpRandomBox")` |
| C9 | `StepUp` | (없음) | `displayName = "스텝업 랜덤 상자"`, `paidRandomItemName = "랜덤 상자"` | v0.2: 화면·대외 글에서 쓰는 이름 |
| C10 | 주석의 '가챠' 표기 8줄 | `§가챠와 수익화` 인용 4곳(`Rules`, 2.7·2.8 머리글, `Policy`), `2.7 가챠(스텝업)`, 확정 구매·벤치마크·`validate()`·`audit()` 주석 | `§랜덤 상자(유료 랜덤 아이템)와 수익화`, `2.7 랜덤 상자(스텝업)`, '랜덤 상자' | 기획안 섹션 이름 변경 |
| C11 | `Retention.groupLikeSellBonus` | 0.05, "그룹·좋아요 보상" | `groupJoinSellBonus` = 0.05, "그룹 가입 보상" | v0.2: 좋아요(평가) 대가 보상 제외 |
| C12 | `SellMultiplierInput.groupLikeBonus` | `boolean?` | `groupJoinBonus`. `Formulas.sellMultiplier`도 같이 | 위와 같음 |
| C13 | `Rules.noRewardForLikes` | (없음) | true (규칙 14 → 15개) | v0.2 |
| C14 | `Ads.rewardedVideo` | `minAge` 13, `optionalOnly`, 30분 ×1.5, 하루 3회 | 같은 값 + `enabledAtLaunch = false`, `hiddenBelowMinAge = true` | v0.2: 보상형 광고는 출시 빌드에서 제외하고 만 13세 미만에게 숨긴다. 출시 후에 쓸 값은 지우지 않았다 |
| C15 | `Policy.serverRejectsRestrictedPaidRandom` | (없음) | true. `restrictedFallback = "ConfirmedPurchaseTab"` 바로 아래 | v0.2: 제한 유저의 랜덤 상자 구매를 서버에서도 거부 |
| C16 | `Policy.koreaDisclosureScopeConfirmed`, `koreaDisclosureExternalCheckBeforeRevenue` | (없음) | false, true. 1억원 임계값은 그대로 | v0.2: '해당하지 않는다' 단정을 '현재 비해당으로 보이나 확인 중'으로 완화, 매출 전에 외부 전문가 확인 |
| C17 | `Privacy` | (없음) | `storeInsideRobloxOnly = true`, `sendUserIdOrChatToExternalServer = false`, `publicWording = "게임 진행 정보만 Roblox 안에 저장"` | v0.2 개인정보 처리 원칙 |
| C18 | `Business` 주석 | '박리다매' | '저가 상품 중심의 가격 정책' | v0.2 표현 변경. 값(5~199로벅스)은 그대로 |
| C19 | `Retention.codes` 주석 | "운영 때 채운다" | 실제 코드는 여기에 채우지 않고 서버 전용 모듈에 둔다 | Config는 모든 클라이언트로 복제된다(보안 기준 §1: 코드 목록은 서버 전용) |
| C20 | 머리글 | 규칙 7개, 원본 v0.1 | 규칙 8~10 추가(보안 임계값·서버만 아는 값은 두지 않는다, 플레이어에게 보이는 이름은 '랜덤 상자'), 이름 변경은 이번 한 번뿐이라는 안내, 원본 v0.3 | |

바꾸지 않은 것: `Config.StepUp`이라는 키 이름(기획안이 '스텝업'을 단계별 가격 구조의 내부 용어로 남겼다), 배너 id `PetEgg`·`PickaxeCrate`와 배너 이름('프리미엄 펫 알', '곡괭이 상자'), `ConfirmedPurchase` 종류와 상품 id, 저장 키 목록 `Save.profileContents`(`Gacha`가 들어 있지 않았다). 숫자·확률표·가격은 하나도 바뀌지 않았다. 파싱한 데이터 44개 표를 이전 버전과 비교하면 차이는 `Meta` 3건과 C1~C17에서 온 17건, 모두 20건(추가 11, 삭제 3, 값 변경 6)뿐이다.

### 8.2 `validate()`에 새로 생긴 검사

- 형태 검사: `Server.homePlotsDecided`, `Privacy`, `StepUp`(`displayName` 등), `Policy`와 `Ads.rewardedVideo`의 새 필드, `Rules.noRewardForLikes`, `Retention.groupJoinSellBonus`.
- 서버 검사(C3)와 공개 `Security` 허용 목록 검사(C6).
- 정책 불변 조건. 값이 바뀌면 법무 확인 없이 정책을 어기게 되는 것을 막는다: `Policy.showOddsBeforePurchase`·`showPityRuleAndCounterAlways`·`serverRejectsRestrictedPaidRandom`과 `CoinEggs.showOddsBeforePurchase`는 true, `Rules.noRewardForLikes`는 true, `Ads.forcedAds`는 false, `Ads.rewardedVideo`는 `enabledAtLaunch == false`·`minAge >= 13`·`hiddenBelowMinAge == true`·`optionalOnly == true`. 광고를 출시 후에 넣기로 정하면 값과 이 검사를 함께 바꾼다(오류 메시지에도 적었다).
- `Config.audit()`는 바꾸지 않았다(주석 한 줄뿐). 집 부지 수 미정은 audit 경고로 내지 않았다. 경고가 늘 남으면 'audit()가 빈 결과인지' 보는 점검이 항상 실패하기 때문이다. 집 작업 전에 `homePlotsDecided`를 확인한다.

### 8.3 서버 전용 `SecurityConfig` (새 파일)

| 항목 | 내용 |
|---|---|
| 레포 경로 | `departments/dev/src/ServerScriptService/Server/Security/SecurityConfig.luau` |
| Studio 경로 | `ServerScriptService.Server.Security.SecurityConfig`(계획 2장에서 결정, 9절). 아키텍처 안 A(결정 D9)는 `Core` 폴더 아래를, 보안 기준서 §1과 보안 검토는 `ServerStorage/Security/SecurityConfig`를 적었던 옛 안이다. 모두 서버 전용이라 보안 요건은 같다. 옮길 때는 파일 위치만 바꾸고 내용과 모듈 이름은 그대로 둔다 |
| 내용 | `Move.SPEED_MULT = 1.2`(허용 속도 배율, 기획안 '허용 속도의 120%'), `Move.WINDOW = 1`(속도 검사 창이자 주기, 초, 기획안 '1초마다'), `validate()`, `assertValid()`. 불러오면 동결 |
| 옛 이름 → 새 이름 | `Config.Security.speedToleranceRatio` → `SecurityConfig.Move.SPEED_MULT`, `Config.Security.speedCheckIntervalSeconds` → `SecurityConfig.Move.WINDOW` |
| 이름 방식 | 보안 기준서 §4.3의 `Move` 묶음 이름(`SPEED_MULT`, `WINDOW`)을 썼다. 안 A는 평평한 대문자 이름(`KICK_ENABLED`, `GLOBAL_RATE`)이고 기준서는 묶음(`Move`·`Enforce`)이다. 하나로 정하는 것은 PM 계획의 일이다 |
| 값을 더 채우지 않은 이유 | 슬랙·유예·점수·킥 기준의 초깃값은 정보보안팀 기준서가 정하고 레드팀 결과로 조정한다. 개발팀이 미리 복사하면 두 곳이 어긋난다. 구현 단계에서 기준서(§4.3, §9.2)의 값을 옮긴다. 파일 머리글에 앞으로 들어올 묶음(`Move` 확장, `Mining` 거리 여유, `Rate`, `Enforce`, `Owners`)을 적어 두었다 |
| 사용 | 서버 스크립트에서만 `require`. 서버 시작 시 `SecurityConfig.assertValid()` 1회. 클라이언트로 복제되는 곳(ReplicatedStorage 등)에 두지 않는다 |
| 공개 Config에서의 언급 | 공개 `Config.luau` 소스에는 이 모듈 이름을 적지 않았다(주석 포함). 보안 기준 §14.2의 '클라이언트 복제 컨테이너' 검색(`SecurityConfig` 등 14개 토큰 0건)이 소스 텍스트 전체를 보기 때문이다. 공개 Config 쪽에서 이름과 위치를 알려 주는 곳은 이 노트뿐이다 |

### 8.4 이 노트가 고치지 못한 곳 (PM이 정리할 것)

옛 이름과 8명 가정이 아래 문서에 남아 있다. 맡은 파일이 아니라 건드리지 않았다. 숫자는 해당 단어가 있는 행의 수다.

| 문서 | 남은 것 |
|---|---|
| `dev/docs/architecture-A.md` | '가챠' 8행. 특히 예약 리모트 이름 `GachaBuy`(1027행), `Config.Gacha`(2889행. 실제 Config에는 없고 `Config.StepUp`이 있다), 프로필 주석 `[가챠]`(692행), `Group` 판매 승수의 "그룹·좋아요 보상"(1999행). 8명 가정 11행 |
| `dev/docs/architecture-B.md` | '가챠' 6행(83, 357, 427, 1024, 1604행 등), "그룹·좋아요 보상(+5%)"(977행). 8명 가정 7행 |
| `design/docs/ui-ux-spec.md` | '가챠' 3행. 특히 화면 id `kind = "gacha"`(1000행)와 Shop 탭 `gacha`(1711행)는 코드 이름이 되므로 `randombox` 계열로. 화면에 보이는 문구에 '가챠'가 없는지도 확인 |
| `design/docs/zone1-level-design.md` | '가챠 희귀 곡괭이'(831행). 8명 가정 11행(광석 노드 수는 8명 기준으로 계산됨) |
| `security/*` | 기준서 '가챠' 9행·8명 가정 3행, 위협 모델 3행, 레드팀 계획 3행. 보안 검토 기록 `reviews/2026-11-09-config-review.md`의 발견 1은 이 동기화로 처리됐다(기록 갱신은 정보보안팀 몫) |

### 8.5 검증

Luau 실행기와 분석기가 이 PC에 없어 `validate()`·`audit()` 코드를 직접 돌리지는 못했다. 대신 파이썬(`python -I -X utf8`, 스크립트는 세션 임시 폴더)으로 아래를 했다.

| 검사 | 결과 |
|---|---|
| Config의 데이터 구간(최상위 표 44개)을 읽는 작은 Luau 표 파서 | 전부 읽힘. 지원하지 않는 문법이 나오면 오류를 내게 해서 조용히 넘어가지 않는다 |
| 확률표 12개의 합 | 모두 정확히 10000bp: 깊이 구간 3, 코인 알 1, 펫 알(기본·5단계·확정 칸 2), 곡괭이 상자(기본·5단계·확정 칸 2) |
| 단조성(`validate()`와 같은 규칙) 83건 | 광석 등급, 깊이, 존, 곡괭이, 가방, 기구 배율, 집, 펫 등급, 스텝업 가격과 회당 단가, 환생, 코인 알 가격, ★ 색 구간 등. 모두 통과 |
| 참조 무결성과 불변 조건 273건 | 존의 광석 id·등급 자리, 등급 id, 상품 33개의 id 중복 없음, 시즌 상품, 첫 15분의 상품·구매 단계·기능, 로드맵 기능 중복 없음, 과금 프로필 합계 204·1,855 등 통과 |
| `validate()` 소스의 형태 검사와 데이터 | `checkShape` 리터럴과 `SHAPES`·`checkList` 호출을 읽어 데이터와 대조(형태 197, 목록 21). 이름을 바꾼 필드(`groupJoinSellBonus` 등)가 형태 검사와 데이터에서 같다 |
| 코드의 이름 참조 312건 | `cfg.X.y`·`Config.X.y`·`passById`·`productById`·`input.*`가 가리키는 이름이 모두 존재. 지운 이름을 가리키는 코드 없음 |
| 보안 기준 §14.2 토큰 | 공개 `Config.luau`에서 `SPEED_MULT`, `SLACK`, `GRACE`, `KICK`, `BanAsync`, `ALLOW`, `OWNER`, `WEBHOOK`, `SECRET`, `PASSWORD`, `ROBLOSECURITY`, `HONEYPOT`, `SecurityConfig`, `Random.new` 0건(대소문자 구분, 주석 포함), 8자리 이상 숫자 0건 |
| 블록·괄호 균형 | 이전 버전과 비교한 증감이 블록 0, `()` 0, `{}` 0, `[]` 0. `then`=`if`+`elseif`, `do`=`for`+`while` |
| 이전 버전(git HEAD)과 데이터 비교 | 차이 20건(추가 11, 삭제 3, 값 변경 6)이 모두 8.1절의 의도한 변경 |
| 기획안 v0.3 대조 | 표와 문장에서 읽은 값 724개가 Config와 같다. 다른 것은 이미 알려진 D1(곡괭이 상자 3단계 확정 칸 전설 24.4% ↔ 24.5%, 기획안 합이 99.9%) 하나뿐 |
| 변이 테스트 | 일부러 깨뜨린 Config 21종(확률 합, 단조성, 보안 키 재유입, 금지 토큰, 8자리 숫자, 정책 불변 조건, 지운 이름 참조, 필수 필드 삭제, SecurityConfig 값·동결 등)과 기획안 대조 7종을 모두 잡았고 정상 파일은 통과했다 |
| 남은 옛 이름 | `Config.luau`와 `SecurityConfig.luau`에서 `Gacha`, `가챠`, `groupLike`, `8명`, `maxPlayers = 8`, `speedToleranceRatio`, `speedCheckIntervalSeconds`, `박리다매` 0건. `좋아요`는 '좋아요를 대가로 주는 보상은 두지 않는다'는 설명 4곳에만 있다 |

한계: Luau 컴파일과 `--!strict` 타입 검사는 하지 못했다. Studio에 올릴 때 첫 일로 Script Analysis 오류가 없는지, `Config.assertValid()`·`SecurityConfig.assertValid()`가 통과하는지, `Config.audit()`가 빈 결과인지 확인한다.

### 8.6 열린 질문 (PM·CEO)

1. **집 부지 수**(CEO, 2주 차 집 작업 전): 정해지면 `Server.homePlots`와 `homePlotsDecided = true`를 고친다. 지금 8은 임시 값이다.
2. **`SecurityConfig` 최종 경로와 이름 방식**(PM) → **결정됨**(계획 2장, 9절): `ServerScriptService.Server.Security.SecurityConfig`, 묶음 방식(`Move`·`Mining`·`Sell`·`Prompt`·`Rate`·`Enforce`). 옛 질문은 안 A의 `Core` 폴더와 `ServerStorage/Security/SecurityConfig`(보안 기준서) 중 하나, 묶음 방식과 안 A의 평평한 대문자 방식 중 하나였다.
3. **안 A·B가 공개 Config에 적은 보안 상수**(PM): 안 A의 `Config.Movement`(속도 검사 상수 `CHECK_INTERVAL`·`TOLERANCE_RATIO`·`WINDOW_SAMPLES`·`SLACK_STUDS` 등, A 7.2절)와 `Config.Mining.REACH_SLACK_STUDS`, 안 B의 `Player.AntiSpeed`(`Tolerance`·`SlackStuds`·`GraceSeconds` 등)와 `RangeSlack`은 보안 검토 발견 1과 같은 패턴이다. 계획이 이 값들을 서버 전용 모듈(`Move`·`Mining` 묶음)로 옮겨 적어야 한다. 이 동기화로 공개 `Config.luau`에는 이런 값이 없고, `validate()`가 `Config.Security`에 다시 생기는 것을 막는다.
4. **출시 전 내용의 클라이언트 노출**(PM과 정보보안팀): 보안 기준 SB-SV-05는 출시 전 콘텐츠(존 6~8 광석 값, 미공개 이벤트 등)를 클라이언트로 내려보내지 말라고 한다. 지금 공개 Config는 존 1~8, 심연, 시즌, ★1~10의 값을 모두 담고 있고 모든 클라이언트로 복제된다. 단계별로 공개용과 서버 전용으로 나눌지(안 B의 영역별 자식 모듈 방식이면 쉽다) 계획에서 정해야 한다. `Business`·`Benchmarks`·`Policy`의 법무 항목처럼 클라이언트에 필요 없는 값도 같은 문제다.
5. **D1**(CEO, 이전 질문 1과 같음): 곡괭이 상자 3단계 확정 칸 전설을 24.5%로 두었다. 기획안 v0.3도 24.4%(합 99.9%)로 그대로다.
6. **구매 거부 구현**: `Policy.serverRejectsRestrictedPaidRandom`은 선언이다. 실제 거부는 서버의 구매 처리에서 구현하고 테스트해야 한다. 레드팀에 '제한 유저가 랜덤 상자 상품을 직접 호출' 사례가 필요하다.
7. **광고를 출시 후에 켜는 방법**: 값과 `validate()` 검사를 함께 바꾸는 방식으로 했다. 별도 스위치(`enabled`)를 따로 두길 원하면 알려 달라.
8. **보안 검색의 대소문자**: §14.2·RT-43 검색을 대소문자 구분 없이 하면 Config에 이미 있는 `Secret`(펫·곡괭이 등급 id)과 `petTradingAllowed`가 걸린다. 대소문자를 구분하거나 허용 목록에 넣어야 한다.
9. **8.4절의 문서 정리**: 맡은 팀이 고친다. 코드 이름이 되는 것(`GachaBuy`, `kind = "gacha"`, `Config.Gacha`)을 먼저 정리하길 권한다.

## 9. 분할 (2026-11-10, 계획 `docs/plans/phase1-plan.md` 4.6 · A-T01)

1주 차 구현 계획에 따라 `Config.luau` 한 파일을 영역별 자식 모듈로 나눴다. **숫자·확률·가격은 한 칸도 바뀌지 않았다**(9.3절의 줄 단위 증명). 8.3절과 8.6절 2번에서 'PM이 정한다'고 했던 `SecurityConfig`의 경로와 묶음 이름은 계획 2장으로 결정됐다: `ServerScriptService.Server.Security.SecurityConfig`, 묶음 `Move`·`Mining`·`Sell`·`Prompt`·`Rate`·`Enforce`. 1~8절에 남아 있던 옛 경로(`Server/Core` 아래 `SecurityConfig`)는 2026-11-10 웨이브 1 마무리 때 이 경로로 고쳤다(9.7절). 그 밖의 1~8절은 고치지 않았다(그때의 기록이다).

### 9.1 새 위치

| 옛 | 새 | 담은 것 |
|---|---|---|
| `src/ReplicatedStorage/Shared/Config.luau` (한 파일, 2,523줄) | `Shared.Config`(집계 ModuleScript, 레포 `Config/init.luau`) + 자식 11개 + 빈 `Package` 폴더(레포 `Config/Package/.gitkeep`) | 집계는 자식을 합치고 `ById`·`Formulas`·조회 함수·새 함수 4개를 만든 뒤 깊게 동결한다 |
| 자식 `CoreData` | `Config/CoreData.luau` | Meta, Server, Security(`serverAuthoritative`만), Rules, Save, Analytics, Privacy, Accessibility, StartingState, Roadmap, Rollout |
| 자식 `WorldData`, `WorldLateData` | `Config/WorldData.luau`, `Config/WorldLateData.luau` | Rarities, OreGrades, ZoneGrowth, DepthBands, Mining, 존 1~5 행(Zones·Ores) / 존 6~8 행(Zones·Ores). 집계가 앞 조각 뒤에 뒤 조각을 이어 붙인다 |
| 자식 `GearData`, `GearLateData` | `Config/GearData.luau`, `Config/GearLateData.luau` | Pickaxes 1~10, Bags 1~10, RarePickaxes, RarePickaxeRules / Pickaxes 11~16, Bags 11~14 |
| 자식 `GrowthData` | `Config/GrowthData.luau` | Movement, Stats, Machines, MachineBoosts, Houses |
| 자식 `PetData` | `Config/PetData.luau` | Pets, CoinEggs, Camp |
| 자식 `ShopData` | `Config/ShopData.luau` | StepUp, GamePasses, DevProducts, Policy, Business, Ads |
| 자식 `LongTermData` | `Config/LongTermData.luau` | Rebirth, Abyss, Season, LiveOps |
| 자식 `EngagementData` | `Config/EngagementData.luau` | Retention, Tutorial, First15, Benchmarks |
| (새) 자식 `PlayData` | `Config/PlayData.luau` | 계획 4.6 `Play` 블록(클라이언트가 읽는 1주 차 구현 상수)과 기본 목표 9단계(6.1절). 새로 쓴 모듈이다 |
| `Config.validate`·`audit`·`assertValid` | `ServerScriptService.Server.Core.ConfigCheck` (레포 `src/ServerScriptService/Server/Core/ConfigCheck.luau`) | 서버 전용. 클라이언트로 복제되지 않는다 |
| (새) 서버 전용 판정 상수 | `ServerScriptService.Server.Tables.Play` (레포 `src/ServerScriptService/Server/Tables/Play.luau`) | 채광·노드·판매·부활·경제·가방·안내의 서버 상수. 공개 `Config.Play`에는 두지 않는다(PR-06) |
| (새) 이름 상수 | `Shared.Names` (레포 `Names.luau`) | 계획 4.4 키 표 전체. 값 = 키, 예외는 `Names.Attr.SettingPrefix` 하나. 깊게 동결 |
| (새) 문구 | `Shared.Strings`(엔진, 부모 컨테이너) + 자식 `Core`·`Items` | 계획 4.8. 다른 작업이 자식 문구 모듈을 더하면 엔진이 이름 순으로 합친다 |

### 9.2 공개 API

- 그대로: `Config.<표 44개>`, `Config.ById`, `Config.Formulas`, `Config.isFeatureEnabled(id)`, `Config.getMaxZone()`, `Config.getMaxRebirthStar()`, `Config.listProducts()`. 타입은 `ValidateOptions`만 집계에서 뺐다(검사가 옮겨 갔다).
- 새 표: `Config.Play`(PlayData), `Config.Package`(Package 폴더의 ModuleScript를 이름 그대로 붙인 표. 모듈이 있고 `enabled = true`이면 켜진 것).
- 새 함수: `Config.isPackageEnabled(id)`, `Config.getObjectives()`(패키지 `ObjectiveLadder`가 켜져 있으면 그 `steps`, 아니면 `Play.Objectives`), `Config.getObjectivesId()`(`"Ladder14"` 또는 `"Base9"`), `Config.getHomePlots()`(`Server.homePlotsDecided`가 false이면 `error`. 1주 차 호출 0건).
- 옮긴 함수: `ConfigCheck.validate(cfg, template, options?)`, `ConfigCheck.audit(cfg)`, `ConfigCheck.assertValid(cfg, template, options?)`. 옛 `validate({ config = 후보표 })`는 `validate(후보표, template)`로, 옛 `{ requireProductIds = true }`는 세 번째 인자 `options`로 옮겼다(출시 점검용 기능을 잃지 않으려고 더한 선택 인자이고 계획 4.6의 두 인자 호출과 호환된다). `template`은 `Server.Main`이 `ProfileTemplate.get()`을 넘긴다. `template`이 nil이면 '템플릿 없음' 오류 행을 낸다. ConfigCheck는 `Server.Data.ProfileTemplate`을 `require`하지 않는다.
- 시험 이음매(`_`로 시작, Edit 자체 점검 전용): `ConfigCheck._names`, `ConfigCheck._serverPlay`, `Strings._forceLang`, `Strings._reload()`. 다른 모듈은 쓰지 않는다.

### 9.3 숫자 변경 0의 증명

도구: `tools/config_chunk.py`(`split`·`verify`·`emit`·`emit-multi`·`sig`). 원본은 dev 커밋 `d2e4155`의 `src/ReplicatedStorage/Shared/Config.luau`(136,433바이트, 2,523줄, LF, CR 0)다. 자식은 원본 줄을 파이썬이 그대로 잘라 만들었다(숫자를 다시 치지 않았다). `python -I tools/config_chunk.py verify <원본> src/ReplicatedStorage/Shared src/ServerScriptService/Server/Core/ConfigCheck.luau`가 아래를 다시 증명한다.

| 증명 | 결과 |
|---|---|
| 데이터 구간 336~1200(865줄)이 빈틈·겹침 없이 자식으로 간다 | 본문 853줄 + 나뉜 배열 4개(Zones·Ores·Pickaxes·Bags)의 머리·꼬리·`Config.X = x` 래퍼 12줄 = 865줄 |
| 자식 파일 = 원본에서 다시 만든 글자 | 10개 모두 글자 일치 |
| 줄 다중집합 대조(원본 865줄 + 래퍼 복사 12 + 새 빈 줄 2 ↔ 자식 본문 전체) | 원본에만 있는 줄 0, 자식에만 있는 줄 0 |
| 최상위 데이터 표 | 44개 모두 자식에 있음(`Play`·`Package`는 새 키라 따로 센다) |
| 집계·ConfigCheck에 옮긴 덩어리 | 집계 8개(타입 51~324, `indexBy`, `ById`, `makeFormulas`, `Config.Formulas` 대입, `collectProducts`, 조회 함수 4개, `deepFreeze`)와 ConfigCheck 5개(`ODDS_TOTAL`, `indexBy`, `makeFormulas`, 검사 구간 1455~2226, `runAudit`)가 원본과 글자까지 같은 연속 줄 |
| 함수 | 원본 공개 함수 7개 = 집계에 남은 4 + ConfigCheck로 옮긴 3. 새 함수 4개. 원본에서 빠진 데이터 키 0 |

원본 줄이 간 곳: 머리말 1~40(집계 머리말. 사용법·구성 줄과 규칙 1만 고쳤고 규칙 2~10은 그대로) · 42~49 helper(`ODDS_TOTAL`은 CoreData·ConfigCheck, `pct`는 WorldData·GearData·PetData·ShopData·LongTermData가 복사. 검사 구간이 `pct`를 쓰지 않아 ConfigCheck에는 `pct`를 복사하지 않았다) · 51~324 타입(집계) · 325~328 `ValidateOptions`(ConfigCheck의 지역 타입으로 바뀜) · 336~1200 데이터(자식) · 1202~1231 `indexBy`·`ById`(집계, 앞에 별칭 15줄) · 1233~1453 공식(집계. `makeFormulas`·`indexBy`는 ConfigCheck에도 복사) · 1455~2226 검사 구간(ConfigCheck) · 2228~2242 `Config.validate`(ConfigCheck.validate로 바뀜) · 2244~2442 `runAudit`(ConfigCheck) · 2444~2465 `Config.audit`·`assertValid`(ConfigCheck로 바뀜) · 2467~2505 조회 함수(집계, `collectProducts`는 집계에도 복사) · 2507~2523 동결(집계).

Studio 쪽: 집계를 `require`해 `#Zones` 8, `#Ores` 24, `#Pickaxes` 16, `#Bags` 14, 최상위 데이터 표 44개 + `Play`·`Package`, 깊은 동결, `listProducts()` 33개를 확인했다. 4.5 템플릿 스텁으로 `ConfigCheck.validate`·`audit`은 빈 결과다(원본 줄이 Luau 문법·실행 오류를 내지 않았다).

### 9.4 ConfigCheck의 새 검사와 서버 전용 Play 상한

새 검사(계획 4.6): ① 목표 표 둘(`Play.Objectives`, 있으면 `Package.ObjectiveLadder.steps`)의 보상 합 = `Tutorial.rewardCoins`(100), id 중복·형식, 문구 키 `obj.<id>`(`altKey`는 `obj.<id>.coins`, 보조 줄 `obj.side.<이름>`), `side.requires`·`text.altWhenOff`가 `Names.Package`의 id, 안내(`guide`) 종류·구역·광석·탭·단계, 모르는 필드 없음 ② 경로 규칙: 정적 경로는 템플릿에 실제로 있고 끝이 number(`Stats.TotalOres`, `Gear.BagTier`, `Zones.TeaserPeak`), 딕셔너리는 `Stats.OreCounts.<Config.Ores의 id>`만 ③ `Play` 표의 형태, `Play.Settings` 키 = `Names.Setting`·값 0~9·기본값이 범위 안·`maxKeys` ④ 패키지 모듈의 형태(이름이 `Names.Package`의 id, `enabled`가 boolean, 사다리는 `id = "Ladder14"`와 `steps`) ⑤ 공개 `Play` 표에 서버 전용 표의 칸 이름이 없다 ⑥ `Server.Tables.Play`의 형태와 상한(서버에서만 보는 표라 ConfigCheck가 직접 읽는다. 시험 때는 `_serverPlay`로 주입).

서버 전용 `Play`의 상한은 계획에 숫자가 없어 **개발팀이 계획 값 주변으로 잡았다**(틀리면 PM이 바꾼다): `Mining.keepaliveTimeout` 0.5~10이고 공개 `keepaliveInterval`보다 길어야 함 · `firstSwingDelay` 0~1 · `joinHitDelay` 0.1~2 · `maxCatchup` 정수 1~2 · `rewardMode` LastHit/MostDamage · `Nodes.respawnTick` 0.05~1 · `respawnBlockRadius` 0~6 · `respawnRetry` 0.25~5 · `respawnMaxDefer` 0~10 · `spawnBatch` 정수 1~50 · `maxNodes` 정수 1~1000 · `brokenLinger` 0~2 · `Sell.cooldownSeconds` 0.1~2 · `Respawn.mode` DeathPoint/Spawn · `stuckRadius` 0~20 · `stuckWindowSeconds` 5~600 · `stuckSearchRadius` 5~100 · `Economy.maxCoins` 정수 1~2^53 · `Bag.deathDropsBag` boolean · `Tutorial.guideRefreshSeconds` 0.5~10 · `guideMoveEpsilon` 0~20. 서버 전용 `Play` 표는 동결하지 않는다(Studio 전용 QA 명령 `setRewardMode`가 `Mining.rewardMode`를 바꿀 수 있다. 읽는 쪽은 값을 복사해 두지 말고 쓸 때마다 읽는다).

### 9.5 Names · Strings

- `Names`: 계획 4.4의 표 10개(Remote 11, Tag 12, Attr 43, Reason 10, Code 13, Notify 12, GuideKind 6, ActionMode 5, Setting 7, Package 9). QA·보안 신호·서버 볼륨 이름은 없다.
- `Strings` 엔진: `get(key, args?, lang?)`(자리표시 `{name}`을 args로 바꿈. 없는 키는 `⟨key⟩`. 한쪽 언어에만 있는 키는 다른 언어 문구로 보인다), `resolveLang(localeId?, override?)`, `has(key)`(ko와 en 모두에 있을 때만 true), `duplicates()`. `lang`을 빼면 이 기기 플레이어의 속성 `Setting_Language`(0 자동/1 한국어/2 English)와 로블록스 로케일로 정한다. 자식 문구 모듈은 `{ ko = {…}, en = {…} }`를 돌려주고, 엔진이 처음 쓰일 때 이름 순으로 합친다. 같은 키가 두 모듈에 있으면 Studio 경고를 내고 `duplicates()`에 올라온다.
- `Strings.Core`는 정확히 22개 키(처음 8개에 웨이브 1 마무리 W1-09로 12개, 웨이브 2 W2-02로 문 간판 2개를 더했다): `kick.generic`, `loading.title`·`loading.brand`·`loading.slow`, `loading.tip.1`~`4`, `goal.skip`, 월드 간판 13개 `world.zone1.title`·`world.zone1.sub`·`world.depth.title`·`world.depth.entrance`·`world.depth.mid`·`world.depth.deep`·`world.depth.tip`·`world.door.mid`·`world.door.deep`·`world.portal2.title`·`world.portal2.progress`·`world.camp.sign`·`world.return.sign`. 간판 문구는 디자인팀 `build/README.md` '간판 문구와 StringKey'의 한국어와 영어 제안 그대로다. 문 간판 2개는 `world.door.mid`(바위 문: '중층 · 석탄이 나와요' / 'Middle · Coal ahead')와 `world.door.deep`(수정 문: '심층 · 구리가 나와요' / 'Deep · Copper ahead')이고 문구는 PM 결정 W2-02다(디자인 `build/README.md` 간판 표에도 같은 문구를 적는다). `world.portal2.progress`만 두 줄(`\n` 하나)이고 숫자는 자리표시 `{coins}`·`{level}`이다. `Config.Zones[2]`의 `portalCostCoins`(400)·`requiredTotalLevel`(10)이 Config에 있어서 숫자를 문구에 두지 않았고, 간판을 채우는 쪽(T16)이 `Strings.get("world.portal2.progress", { coins = …, level = … })`로 넣는다. `Strings.Items`는 69개 키(`zone.1`~`8`, `ore.<OreId>` 24, `pickaxe.1`~`16`, `bag.1`~`14`, `grade.<id>` 7). 한국어는 Config의 name에서 만들고 영어는 UI 스펙 §8.8이며 존 1만 `Meadow Quarry`다.

### 9.6 선행 조건과 남은 일

- **상품 ID(`assetId`)를 넣기 전에 서버 전용 표로 옮긴다**(보안 기준 SB-P2-05). 지금 `ShopData`의 `assetId`는 전부 0이라 노출되는 값이 없다. 실제 개발자 상품·게임 패스 ID를 채우기 전에 ID 표를 서버 전용 모듈(`Server.Tables` 쪽)로 옮기고, 공개 `Config.StepUp`·`GamePasses`·`DevProducts`에는 이름·가격·확률만 남긴다. `ConfigCheck`의 상품 검사(`requireProductIds`)도 그때 서버 쪽 표를 읽게 바꾼다.
- 미출시 콘텐츠(`WorldLateData`·`GearLateData`·`LongTermData`, `EngagementData`의 `Benchmarks`)를 서버 전용으로 옮기는 일은 2주 차 출시 빌드 게이트다(SB-SV-10). 이번 분할은 그 조각이 따로 떨어져 있게만 만들었다.
- 집 부지 수는 여전히 미정이다. 읽는 입구는 `Config.getHomePlots()` 하나다(`homePlotsDecided = false`이면 오류).
- 자식 모듈은 `--!nocheck`다(원본 줄이 집계의 타입 이름을 쓰기 때문). 집계는 `--!strict`를 유지하므로 Script Analysis 타입 경고가 남을 수 있다. 경고가 보이면 PM에게 알린다.

### 9.7 웨이브 1 마무리 반영 (2026-11-10)

PM 검수(통과)의 minor와 PM 결정(`docs/plans/reviews/2026-11-10-wave1-closeout-decisions.md` 3장 T01 표) 가운데 고친 것만 적는다.

- W1-07: 9.6의 선행 조건 번호를 보안 기준 **SB-P2-05** 하나로 줄였다. PR-07은 SpawnKey 항목 번호라 지웠다.
- W1-09: `Strings.Core`에 키 12개(`loading.brand`와 월드 간판 11개)를 ko·en으로 더해 20개가 됐다(9.5절). `world.portal2.progress`의 숫자는 `{coins}`·`{level}` 자리표시로 두고, 채우는 쪽이 `Config.Zones[2]`에서 넣는다.
- W1-10: 낡은 `SecurityConfig` 경로를 `ServerScriptService.Server.Security.SecurityConfig`(레포 `Server/Security/SecurityConfig.luau`)로 고쳤다. 고친 곳은 이 노트의 머리 표, 8절 '건드린 파일' 표, 8.3절 표(레포 경로·Studio 경로 두 행), 8.6절 2번과 `architecture-A.md`의 D9 행·서버 모듈 표의 `SecurityConfig` 행·`SecurityConfig` 코드 블록 머리 주석이다. 또 `architecture-A.md`에 실제 계정 번호와 같은 숫자가 4곳(저장 키 예시 1곳, 로그 예시 3곳) 있어 모두 자리표시 `<uid>`로 바꿨다. 비공개 레포라 git 이력은 그대로 둔다. 2026-11-14에 PM이 `architecture-A.md` 211행 계층 그림의 Core 줄에서도 `SecurityConfig`를 빼고 새 위치를 적었다(재검수 minor, 결정 W1-82).
- 그대로 둔 것(PM 결정): 기본 9단계 `save_portal`의 `after`(W1-01), `README.md`의 tools 행(W1-02), 집계의 `--!strict`(W1-08).

### 9.8 웨이브 2 반영 (2026-11-14)

- W2-02: `Strings.Core`에 문 간판 키 2개(`world.door.mid`, `world.door.deep`)를 ko·en으로 더해 22개가 됐다(9.5절). 바위 문 '중층 · 석탄이 나와요' / 'Middle · Coal ahead', 수정 문 '심층 · 구리가 나와요' / 'Deep · Copper ahead'. 더하기만 하는 계약 변경이라 기존 20키의 이름·값과 `Strings` 엔진 API는 그대로다.
