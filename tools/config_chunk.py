# config_chunk.py · Config 분할·줄 대조·조각 출력 도구 (개발팀, 계획 A-T01)
#
# 하는 일 (세 가지)
#   split   원본 Config.luau(v0.3)의 데이터 줄을 파이썬이 그대로 잘라 자식 모듈 10개를 만든다.
#           (숫자를 다시 치지 않는다. PlayData 는 새로 쓰는 모듈이라 여기서 만들지 않는다)
#   verify  원본 줄 = 자식 본문 줄의 합을 줄 단위로 증명하고, 집계·ConfigCheck 에 옮겨 적은 덩어리가 원본과
#           글자 하나까지 같은지 본다. 결과를 표로 찍는다.
#   emit    모듈 하나의 전체 Source 를 줄 경계에서 약 N KB 조각으로 잘라, Studio execute_luau 에 그대로 보낼
#           수 있는 코드를 찍는다. 조각마다 누적 길이·줄바꿈 수·crc32 를 코드 안에 넣어 두어서 Studio 쪽이
#           스스로 대조하고 틀리면 되돌린다. (이스케이프 줄 표 방식: 줄마다 "..." 문자열, 탭·따옴표·역슬래시·
#           제어 문자·줄 끝 공백만 이스케이프. 한글 같은 UTF-8 글자는 그대로 둔다. hq ops/tools/luau_esc.py 와 같은 방식)
#   emit-multi  작은 모듈 여러 개(각각 한 조각)를 execute_luau 한 번으로 보내는 코드를 찍는다.
#   sig     파일의 '길이 | 줄바꿈 수 | crc32' 를 찍는다 (8장 (3) 서명 대조의 로컬 쪽).
#
# 쓰는 법 (hq 루트 기준, 항상 -I)
#   python -I departments/dev/tools/config_chunk.py split  <원본.luau> <출력 폴더>
#   python -I departments/dev/tools/config_chunk.py verify <원본.luau> <Shared 폴더(= src/ReplicatedStorage/Shared)> <ConfigCheck.luau>
#   python -I departments/dev/tools/config_chunk.py emit   <파일> --parent "ServerStorage.__Stage_T01.Config" --name CoreData [--kb 12.5] [--part N | --list]
#   python -I departments/dev/tools/config_chunk.py emit-multi [--kb 14] --mod "<파일>|<Studio 부모 경로>|<모듈 이름>" ...
#   python -I departments/dev/tools/config_chunk.py sig    <파일>...
#
# 원본은 hq 루트에서 `git -C departments/dev show d2e4155:src/ReplicatedStorage/Shared/Config.luau` 로 읽어 UTF-8·LF 로 저장해 쓴다.
# 파일은 모두 UTF-8, BOM 없음, LF 로 쓴다(파이썬 바이너리 쓰기).
# emit 이 찍는 코드는 execute_luau(Edit)에 그대로 붙여 넣는다. 첫 줄의 '##' 설명은 코드가 아니다.
# 집계(init.luau)와 ConfigCheck 는 원본 줄 덩어리 + 새로 쓴 글자로 이루어져 있다. 어느 덩어리가 원본과 같은지는 verify 의 5번 표가 증명한다.

import re
import sys
import zlib
import collections

NL = "\n"

# ---------------------------------------------------------------------------
# 원본 줄 번호 표 (1부터, 닫힌 구간. 원본 2,523줄. 2026-11-10 측정)
# ---------------------------------------------------------------------------
ORIG_LINES = 2523
ORIG_BYTES = 136433
DATA_FIRST, DATA_LAST = 336, 1200          # 데이터 구간(최상위 표 44개)

O = "orig"   # (O, a, b)       원본 a~b 줄 그대로 (본문)
W = "wrap"   # (W, [n, ...])   래퍼 줄: 원본 n 줄과 같은 글자(나뉜 배열의 머리·꼬리·대입 줄)
T = "text"   # (T, "문자열")   래퍼 줄: 새로 쓴 글자

# 나뉜 배열 4개의 머리·꼬리·`Config.X = x` 줄. 앞 조각과 뒤 조각 자식에 한 번씩 들어간다.
SPLIT_WRAP = {
    "zones": [487, 496, 497],
    "ores": [500, 525, 526],
    "pickaxes": [546, 563, 564],
    "bags": [589, 604, 605],
}
SPLIT_WRAP_LINES = sorted(n for v in SPLIT_WRAP.values() for n in v)

CHILDREN = collections.OrderedDict()
CHILDREN["CoreData"] = dict(
    desc="메타·서버·보안(공개 키 하나)·규칙·저장·분석·개인정보·접근성·시작 상태, 로드맵·롤아웃",
    segs=[(O, 336, 442), (O, 1121, 1200)],
)
CHILDREN["WorldData"] = dict(
    desc="등급·광석 등급·존 성장·깊이 구간·채광, 존 1~5 행(Zones·Ores). 존 6~8 행은 WorldLateData",
    segs=[(O, 443, 486), (W, [487]), (O, 488, 492), (W, [496, 497]), (O, 498, 499), (W, [500]),
          (O, 501, 515), (W, [525, 526]), (O, 527, 540)],
)
CHILDREN["WorldLateData"] = dict(
    desc="존 6~8 행(Zones·Ores). 집계 Config 가 WorldData 뒤에 순서대로 이어 붙인다",
    segs=[(W, [487]), (O, 493, 495), (W, [496, 497]), (T, ""), (W, [500]), (O, 516, 524), (W, [525, 526])],
)
CHILDREN["GearData"] = dict(
    desc="곡괭이 1~10·희귀 곡괭이·가방 1~10. 곡괭이 11~16·가방 11~14 는 GearLateData",
    segs=[(O, 541, 545), (W, [546]), (O, 547, 556), (W, [563, 564]), (O, 565, 588), (W, [589]),
          (O, 590, 599), (W, [604, 605]), (O, 606, 606)],
)
CHILDREN["GearLateData"] = dict(
    desc="곡괭이 11~16·가방 11~14. 집계 Config 가 GearData 뒤에 순서대로 이어 붙인다",
    segs=[(W, [546]), (O, 557, 562), (W, [563, 564]), (T, ""), (W, [589]), (O, 600, 603), (W, [604, 605])],
)
CHILDREN["GrowthData"] = dict(
    desc="이동·스탯·훈련 기구·기구 속도 배율·집",
    segs=[(O, 607, 703)],
)
CHILDREN["PetData"] = dict(
    desc="펫·코인 알·캠프",
    segs=[(O, 704, 749)],
)
CHILDREN["ShopData"] = dict(
    desc="스텝업 랜덤 상자·게임 패스·개발자 상품·정책·매출·광고",
    segs=[(O, 750, 916)],
)
CHILDREN["LongTermData"] = dict(
    desc="환생·심연·시즌·라이브 운영",
    segs=[(O, 917, 1010)],
)
CHILDREN["EngagementData"] = dict(
    desc="리텐션·튜토리얼·첫 15분·벤치마크",
    segs=[(O, 1011, 1120)],
)

# 집계(init.luau)와 ConfigCheck 에 글자 그대로 옮겨 적은 덩어리 (원본 줄 범위)
AGG_BLOCKS = [
    ("타입 (ValidateOptions 앞까지)", 51, 324),
    ("indexBy", 1206, 1212),
    ("ById", 1214, 1231),
    ("makeFormulas", 1237, 1451),
    ("Config.Formulas 대입", 1453, 1453),
    ("collectProducts", 1625, 1643),
    ("조회 함수 4개(listProducts~getMaxRebirthStar)", 2471, 2505),
    ("deepFreeze", 2511, 2519),
]
CHECK_BLOCKS = [
    ("ODDS_TOTAL", 42, 42),
    ("indexBy", 1206, 1212),
    ("makeFormulas", 1237, 1451),
    ("검사 구간(runValidate 끝까지)", 1455, 2226),
    ("audit 본체(runAudit)", 2244, 2442),
]

PCT_BLOCK = (44, 49)       # 퍼센트 → 만분율 helper (주석 포함)
ODDS_LINE = 42


# ---------------------------------------------------------------------------
# 공통 도구
# ---------------------------------------------------------------------------
def crc(b):
    return zlib.crc32(b) & 0xFFFFFFFF


def read_lines(path):
    b = open(path, "rb").read()
    if b"\r" in b:
        raise SystemExit("CR 이 들어 있다: " + path)
    t = b.decode("utf-8")
    if not t.endswith(NL):
        raise SystemExit("끝 줄바꿈이 없다: " + path)
    return t[:-1].split(NL)


def load_orig(path):
    lines = read_lines(path)
    if len(lines) != ORIG_LINES:
        raise SystemExit("원본 줄 수가 %d 가 아니다: %d" % (ORIG_LINES, len(lines)))
    return lines


def orig_range(orig, a, b):
    return orig[a - 1:b]


def uses_helpers(body_text):
    return ("ODDS_TOTAL" in body_text, "pct(" in body_text)


def build_child(name, orig):
    """자식 모듈 본문을 만든다. (파일 줄 목록, 본문 줄 목록, 끝에 빈 줄을 더했는지)를 돌려준다."""
    spec = CHILDREN[name]
    body = []
    for seg in spec["segs"]:
        kind = seg[0]
        if kind == O:
            body.extend(orig_range(orig, seg[1], seg[2]))
        elif kind == W:
            for n in seg[1]:
                body.append(orig[n - 1])
        else:
            body.append(seg[1])
    text = NL.join(body)
    need_odds, need_pct = uses_helpers(text)
    head = ["--!nocheck",
            "-- Config." + name + " · " + spec["desc"] + ".",
            "-- 원본 Config.luau(v0.3)의 줄을 그대로 옮겼다. 집계 모듈 Shared.Config 가 합친다 (config-notes.md 9절)."]
    helpers = []
    if need_odds:
        helpers.append(orig[ODDS_LINE - 1])
    if need_odds and need_pct:
        helpers.append("")
    if need_pct:
        helpers.extend(orig_range(orig, PCT_BLOCK[0], PCT_BLOCK[1]))
    lines = list(head)
    if helpers:
        lines.append("")
        lines.extend(helpers)
    lines.append("")
    lines.append("local Config = {}")
    lines.append("")
    lines.extend(body)
    padded = body[-1] != ""
    if padded:
        lines.append("")
    lines.append("return Config")
    return lines, body, padded


def write_text(path, lines):
    b = (NL.join(lines) + NL).encode("utf-8")
    with open(path, "wb") as f:
        f.write(b)
    return b


def sig_of(b):
    return len(b), b.count(10), "%08x" % crc(b)


# ---------------------------------------------------------------------------
# split
# ---------------------------------------------------------------------------
def cmd_split(orig_path, outdir):
    orig = load_orig(orig_path)
    print("| 자식 | 본문 줄 | 파일 길이 | 줄바꿈 | crc32 |")
    print("|---|---|---|---|---|")
    for name in CHILDREN:
        lines, body, padded = build_child(name, orig)
        b = write_text(outdir.rstrip("/\\") + "/" + name + ".luau", lines)
        n, nl, c = sig_of(b)
        print("| %s | %d | %d | %d | %s |" % (name, len(body), n, nl, c))


# ---------------------------------------------------------------------------
# verify
# ---------------------------------------------------------------------------
def find_block(file_lines, block):
    first = block[0]
    for i in range(len(file_lines) - len(block) + 1):
        if file_lines[i] == first and file_lines[i:i + len(block)] == block:
            return i
    return -1


def top_keys(body):
    keys = []
    for l in body:
        if l.startswith("Config.") and " = " in l:
            k = l[len("Config."):].split(" = ")[0]
            if k.isidentifier():
                keys.append(k)
    return keys


def cmd_verify(orig_path, shared_dir, check_path):
    orig = load_orig(orig_path)
    ok_all = True
    cfg_dir = shared_dir.rstrip("/\\") + "/Config/"

    # 1. 구간 쪼개기가 데이터 구간을 빈틈·겹침 없이 덮는지 (래퍼 줄은 따로)
    cover = collections.Counter()
    for name, spec in CHILDREN.items():
        for seg in spec["segs"]:
            if seg[0] == O:
                for n in range(seg[1], seg[2] + 1):
                    cover[n] += 1
    wrap_lines = collections.Counter()
    for name, spec in CHILDREN.items():
        for seg in spec["segs"]:
            if seg[0] == W:
                for n in seg[1]:
                    wrap_lines[n] += 1
    problems = []
    for n in range(DATA_FIRST, DATA_LAST + 1):
        if n in SPLIT_WRAP_LINES:
            if cover[n] != 0:
                problems.append("래퍼 줄 %d 가 본문에도 있다" % n)
            if wrap_lines[n] != 2:
                problems.append("래퍼 줄 %d 가 자식 2곳(앞·뒤 조각)에 있어야 하는데 %d곳" % (n, wrap_lines[n]))
        elif cover[n] != 1:
            problems.append("원본 %d 줄이 본문에 %d 번 들어간다" % (n, cover[n]))
    for n in list(cover):
        if n < DATA_FIRST or n > DATA_LAST:
            problems.append("데이터 구간 밖의 원본 %d 줄이 본문에 있다" % n)
    n_body_total = sum(cover.values())
    print("## 1. 구간 분할 (원본 데이터 구간 %d~%d줄, %d줄)" % (DATA_FIRST, DATA_LAST, DATA_LAST - DATA_FIRST + 1))
    print("- 본문으로 옮긴 원본 줄 합: %d" % n_body_total)
    print("- 나뉜 배열 4개의 머리·꼬리·대입 래퍼 줄(원본 %d줄 = %s): 앞·뒤 조각에 한 번씩" % (len(SPLIT_WRAP_LINES), ",".join(map(str, SPLIT_WRAP_LINES))))
    print("- 합: %d + %d = %d (= 데이터 구간 줄 수 %d)" % (n_body_total, len(SPLIT_WRAP_LINES), n_body_total + len(SPLIT_WRAP_LINES), DATA_LAST - DATA_FIRST + 1))
    if n_body_total + len(SPLIT_WRAP_LINES) != DATA_LAST - DATA_FIRST + 1:
        problems.append("줄 수 합이 맞지 않는다")
    if problems:
        ok_all = False
        for p in problems:
            print("  실패:", p)

    # 2. 자식 파일 = 원본에서 다시 만든 글자와 같은가 + 본문 줄 대조
    print()
    print("## 2. 자식 모듈 (파일 = 원본에서 다시 만든 글자, 본문 줄 대조)")
    print("| 자식 | 원본 줄 범위 | 본문 줄 | 래퍼·helper 줄 | 길이 | 줄바꿈 | crc32 | 글자 일치 | 최상위 키 |")
    print("|---|---|---|---|---|---|---|---|---|")
    all_body = []
    all_body_wrap_extra = []
    for name, spec in CHILDREN.items():
        path = cfg_dir + name + ".luau"
        try:
            actual = open(path, "rb").read()
        except OSError:
            print("| %s | - | - | - | - | - | - | 파일 없음 | - |" % name)
            ok_all = False
            continue
        lines, body, padded = build_child(name, orig)
        expected = (NL.join(lines) + NL).encode("utf-8")
        same = actual == expected
        ok_all = ok_all and same
        # 파일에서 본문을 다시 뽑아 본다: 'local Config = {}' 다음 빈 줄 뒤부터 'return Config' 앞(더한 빈 줄 제외)까지
        flines = actual.decode("utf-8").split(NL)[:-1]
        start = flines.index("local Config = {}") + 2
        end = len(flines) - 1 - (1 if padded else 0)
        got_body = flines[start:end]
        same_body = got_body == body
        ok_all = ok_all and same_body
        wrap_in_body = []
        for seg in spec["segs"]:
            if seg[0] == W:
                wrap_in_body.extend(orig[n - 1] for n in seg[1])
        all_body.extend(got_body)
        all_body_wrap_extra.extend(wrap_in_body)
        ranges = []
        for seg in spec["segs"]:
            if seg[0] == O:
                ranges.append("%d~%d" % (seg[1], seg[2]))
        n_body = len(got_body)
        n_wrap_in = sum(len(seg[1]) for seg in spec["segs"] if seg[0] == W) + sum(1 for seg in spec["segs"] if seg[0] == T)
        n_wrap = len(flines) - n_body + n_wrap_in
        n, nl, c = sig_of(actual)
        keys = top_keys(got_body)
        print("| %s | %s | %d | %d | %d | %d | %s | %s | %s |" % (
            name, ", ".join(ranges), n_body - n_wrap_in, n_wrap, n, nl, c,
            "일치" if (same and same_body) else "다름", " ".join(keys)))
    # 3. 줄 다중집합 대조 (구간 표와 별개로 줄 내용만 센다)
    orig_data = orig[DATA_FIRST - 1:DATA_LAST]
    ca = collections.Counter(orig_data)
    ca.update(orig[n - 1] for n in SPLIT_WRAP_LINES)       # 래퍼 줄은 앞·뒤 조각에 한 번씩 더 있다
    new_wrap = [seg[1] for spec in CHILDREN.values() for seg in spec["segs"] if seg[0] == T]
    ca.update(new_wrap)                                    # 뒤 조각 자식에 새로 넣은 빈 줄(배열 사이)
    cb = collections.Counter(all_body)
    diff1 = ca - cb
    diff2 = cb - ca
    print()
    print("## 3. 줄 다중집합 대조 (원본 데이터 구간 %d줄 + 래퍼 줄 복사 %d줄 + 새 빈 줄 %d줄 ↔ 자식 본문 전체 %d줄)" % (len(orig_data), len(SPLIT_WRAP_LINES), len(new_wrap), len(all_body)))
    print("- 원본에만 있고 자식에 없는 줄: %d" % sum(diff1.values()))
    print("- 자식에만 있고 원본에 없는 줄: %d" % sum(diff2.values()))
    if diff1 or diff2:
        ok_all = False

    # 4. 최상위 표 44개
    all_keys = []
    for name in CHILDREN:
        path = cfg_dir + name + ".luau"
        try:
            flines = open(path, "rb").read().decode("utf-8").split(NL)
        except OSError:
            continue
        start = flines.index("local Config = {}") + 2
        all_keys.extend(top_keys(flines[start:]))
    orig_keys = top_keys(orig[DATA_FIRST - 1:DATA_LAST])
    print()
    print("## 4. 최상위 데이터 표 (원본 %d개, 자식에서 찾은 서로 다른 키 %d개)" % (len(orig_keys), len(set(all_keys))))
    print("- 원본 키: " + " ".join(orig_keys))
    print("- 일치: %s" % ("예" if sorted(set(all_keys)) == sorted(set(orig_keys)) and len(orig_keys) == 44 else "아니오"))
    if sorted(set(all_keys)) != sorted(set(orig_keys)) or len(orig_keys) != 44:
        ok_all = False

    # 5. 집계·ConfigCheck 에 옮겨 적은 덩어리
    print()
    print("## 5. 집계(Config/init.luau)·ConfigCheck 에 옮긴 원본 덩어리 (글자 하나까지 같은 연속 줄)")
    print("| 대상 | 덩어리 | 원본 줄 | 줄 수 | 대상에서 시작 줄 | 결과 |")
    print("|---|---|---|---|---|---|")
    for title, path, blocks in (("집계", cfg_dir + "init.luau", AGG_BLOCKS), ("ConfigCheck", check_path, CHECK_BLOCKS)):
        try:
            flines = open(path, "rb").read().decode("utf-8").split(NL)
        except OSError:
            print("| %s | (파일 없음: %s) | | | | 실패 |" % (title, path))
            ok_all = False
            continue
        for bname, a, b in blocks:
            block = orig_range(orig, a, b)
            idx = find_block(flines, block)
            res = "일치" if idx >= 0 else "없음"
            if idx < 0:
                ok_all = False
            print("| %s | %s | %d~%d | %d | %s | %s |" % (title, bname, a, b, len(block), (idx + 1) if idx >= 0 else "-", res))
    # 6. helper 복사 (pct)
    print()
    print("## 6. helper 복사")
    for name in CHILDREN:
        path = cfg_dir + name + ".luau"
        try:
            t = open(path, "rb").read().decode("utf-8")
        except OSError:
            continue
        has_odds = ("local ODDS_TOTAL = 10000" in t)
        has_pct = ("local function pct(" in t)
        use_odds, use_pct = uses_helpers(NL.join(build_child(name, orig)[1]))
        print("- %s: ODDS_TOTAL 쓰임=%s 복사=%s, pct 쓰임=%s 복사=%s" % (name, use_odds, has_odds, use_pct, has_pct))
        if use_odds != has_odds or use_pct != has_pct:
            ok_all = False
    # 7. 새 키 · 옮긴 키
    print()
    print("## 7. 새 키 · 옮긴 키")
    try:
        agg_text = open(cfg_dir + "init.luau", "rb").read().decode("utf-8")
        chk_text = open(check_path, "rb").read().decode("utf-8")
    except OSError:
        agg_text = chk_text = ""
    orig_text = NL.join(orig)
    orig_funcs = re.findall(r"^function Config\.(\w+)\(", orig_text, flags=re.M)
    agg_funcs = re.findall(r"^function Config\.(\w+)\(", agg_text, flags=re.M)
    chk_funcs = re.findall(r"^function ConfigCheck\.(\w+)\(", chk_text, flags=re.M)
    kept = [f for f in orig_funcs if f in agg_funcs]
    moved = [f for f in orig_funcs if f in chk_funcs and f not in agg_funcs]
    new_funcs = [f for f in agg_funcs if f not in orig_funcs]
    print("- 원본 공개 함수(%d): %s" % (len(orig_funcs), ", ".join(orig_funcs)))
    print("- 집계에 그대로 남은 함수(%d): %s" % (len(kept), ", ".join(kept)))
    print("- ConfigCheck 로 옮긴 함수(%d): %s  (ConfigCheck.validate(cfg, template, options?) · audit(cfg) · assertValid(cfg, template, options?))" % (len(moved), ", ".join(moved)))
    print("- 집계에 새로 생긴 함수(%d): %s" % (len(new_funcs), ", ".join(new_funcs)))
    orig_assigned = set(re.findall(r"^Config\.(\w+) = ", orig_text, flags=re.M))
    agg_assigned = set(re.findall(r"^Config\.(\w+) = ", agg_text, flags=re.M))
    new_keys = sorted(agg_assigned - orig_assigned)
    lost_keys = sorted(orig_assigned - agg_assigned)
    print("- 집계의 새 데이터 키: %s (PlayData → Play, Package 폴더 자동 발견 → Package)" % ", ".join(new_keys))
    print("- 원본에 있었는데 집계에서 빠진 데이터 키: %s" % (", ".join(lost_keys) if lost_keys else "없음"))
    if sorted(kept + moved) != sorted(orig_funcs) or lost_keys or new_keys != ["Package", "Play"]:
        ok_all = False
    print()
    print("종합: %s" % ("통과" if ok_all else "실패"))
    return 0 if ok_all else 1


# ---------------------------------------------------------------------------
# emit
# ---------------------------------------------------------------------------
BS = chr(92)


def esc_line(b):
    n = len(b)
    t = n
    while t > 0 and b[t - 1:t] == b" ":
        t -= 1
    out = []
    for ch in b[:t].decode("utf-8"):
        o = ord(ch)
        if ch == BS:
            out.append(BS + BS)
        elif ch == '"':
            out.append(BS + '"')
        elif ch == "\t":
            out.append(BS + "t")
        elif o < 0x20 or o == 0x7F:
            out.append(BS + "x%02x" % o)
        else:
            out.append(ch)
    out.append((BS + "x20") * (n - t))
    return '"' + "".join(out) + '"'


CRC_FN = """local function crc32(s)
	local t = {}
	for i = 0, 255 do
		local c = i
		for _ = 1, 8 do
			c = bit32.bxor(bit32.rshift(c, 1), if bit32.band(c, 1) == 1 then 0xEDB88320 else 0)
		end
		t[i] = c
	end
	local r = 0xFFFFFFFF
	for i = 1, #s do
		r = bit32.bxor(t[bit32.bxor(bit32.band(r, 0xFF), string.byte(s, i))], bit32.rshift(r, 8))
	end
	return bit32.bxor(r, 0xFFFFFFFF)
end"""


def plan_parts(data, kb):
    """줄 경계에서 조각으로 자른다. 조각 하나가 kb KB 를 넘지 않게 개수를 정하고, 크기를 고르게 맞춘다(끝에 작은 조각이 남지 않게).
    [(첫 줄 번호(0부터), 끝 줄 번호(0부터, 미포함), 바이트 시작, 바이트 끝)]"""
    limit = int(kb * 1000)
    lines = data.split(b"\n")
    ends_nl = data.endswith(b"\n")
    if ends_nl:
        lines = lines[:-1]
    total = len(data)
    count = max(1, -(-total // limit))
    while True:
        target = total / count
        parts = []
        start = 0
        pos = 0
        cur = 0
        k = 1
        for i, l in enumerate(lines):
            size = len(l) + 1
            # 이 줄을 넣으면 k번째 경계(target*k)를 넘고, 넣지 않는 쪽이 경계에 더 가까우면 여기서 자른다
            if cur > 0 and k < count and (pos + size) > target * k and (pos + size - target * k) > (target * k - pos):
                parts.append((start, i, pos - cur, pos))
                start = i
                cur = 0
                k += 1
            cur += size
            pos += size
        parts.append((start, len(lines), pos - cur, pos))
        if all(e - s <= limit for _, _, s, e in parts) or count > 200:
            return parts, lines, ends_nl
        count += 1


def lua_str(s):
    return '"' + s.replace(BS, BS + BS).replace('"', BS + '"') + '"'


# Studio 쪽 공통 코드: crc32, 경로 찾기, put(조각 하나를 붙이고 길이·줄바꿈 수·crc32 를 대조, 틀리면 되돌림)
PUT_FN = """local function find(path)
	local o: any = game
	for seg in string.gmatch(path, "[^%.]+") do
		o = o:FindFirstChild(seg)
		if o == nil then
			error("경로에 없음: " .. seg)
		end
	end
	return o
end
local function put(parentPath, name, class, part, total, prevLen, prevCrc, cumLen, cumNl, cumCrc, L, finalNl)
	local parent = find(parentPath)
	local m = parent:FindFirstChild(name)
	if part == 1 then
		if m == nil then
			m = Instance.new(class)
			m.Name = name
			m.Parent = parent
		end
		m.Source = ""
	end
	if m == nil then
		return "없음: " .. name
	end
	local prev = m.Source
	if #prev ~= prevLen or crc32(prev) ~= prevCrc then
		return string.format("앞 조각 불일치 %s: len=%d crc=%08x", name, #prev, crc32(prev))
	end
	m.Source = prev .. table.concat(L, "\\n") .. (if finalNl then "\\n" else "")
	local s = m.Source
	local len, nl, c = #s, select(2, string.gsub(s, "\\n", "")), crc32(s)
	if len ~= cumLen or nl ~= cumNl or c ~= cumCrc then
		m.Source = prev
		return string.format("MISMATCH(되돌림) %s got len=%d nl=%d crc=%08x", name, len, nl, c)
	end
	return string.format("OK %s part %d/%d len=%d nl=%d crc=%08x", name, part, total, len, nl, c)
end"""


def part_block(data, parts, lines, ends_nl, idx, parent, name, cls, indent):
    """조각 idx(1부터) 하나를 put 호출 코드로 만든다."""
    total = len(parts)
    a, b, s, e = parts[idx - 1]
    cum = data[:e]
    last = idx == total
    final_nl = not (last and not ends_nl)
    out = []
    out.append(indent + "local L = {")
    for l in lines[a:b]:
        out.append(esc_line(l) + ",")
    out.append(indent + "}")
    out.append(indent + "table.insert(out, put(%s, %s, %s, %d, %d, %d, 0x%08x, %d, %d, 0x%08x, L, %s))" % (
        lua_str(parent), lua_str(name), lua_str(cls), idx, total, s, crc(data[:s]), len(cum), cum.count(10), crc(cum),
        "true" if final_nl else "false"))
    head = "## %s %s part %d/%d: 줄 %d~%d, 이 조각 %d바이트, 누적 길이 %d, 줄바꿈 %d, crc32 %08x" % (
        parent, name, idx, total, a + 1, b, e - s, len(cum), cum.count(10), crc(cum))
    return head, out


def cmd_emit(path, parent, name, cls, kb, part, list_only):
    data = open(path, "rb").read()
    if b"\r" in data:
        raise SystemExit("CR 이 들어 있다")
    parts, lines, ends_nl = plan_parts(data, kb)
    total = len(parts)
    if list_only or part is None:
        print("# %s: %d bytes, %d lines, %d parts (%.1f KB 목표)" % (path, len(data), len(lines), total, kb))
        for i, (a, b, s, e) in enumerate(parts, 1):
            print("part %d/%d: lines %d-%d, %d bytes, 누적 %d, crc32 %08x" % (i, total, a + 1, b, e - s, e, crc(data[:e])))
        return
    if part < 1 or part > total:
        raise SystemExit("part 범위 밖")
    head, body = part_block(data, parts, lines, ends_nl, part, parent, name, cls, "")
    print(head)
    print(CRC_FN)
    print(PUT_FN)
    print("local out = {}")
    for l in body:
        print(l)
    print("return table.concat(out, \"\\n\")")


def cmd_emit_multi(kb, mods):
    """작은 모듈 여러 개(각각 한 조각)를 execute_luau 한 번으로 보낸다. mods = [(파일, 부모 경로, 이름, 클래스)]"""
    blocks = []
    total_bytes = 0
    for path, parent, name, cls in mods:
        data = open(path, "rb").read()
        if b"\r" in data:
            raise SystemExit("CR 이 들어 있다: " + path)
        parts, lines, ends_nl = plan_parts(data, 10 ** 9)
        head, body = part_block(data, parts, lines, ends_nl, 1, parent, name, cls, "\t")
        total_bytes += len(data)
        blocks.append((head, body))
    print("## emit-multi: %d 모듈, 합계 %d바이트" % (len(mods), total_bytes))
    if total_bytes > kb * 1000:
        raise SystemExit("합계가 %.1f KB 를 넘는다. 모듈을 나눠라" % kb)
    for head, body in blocks:
        print(head)
    print(CRC_FN)
    print(PUT_FN)
    print("local out = {}")
    for head, body in blocks:
        print("do -- " + head[3:])
        for l in body:
            print(l)
        print("end")
    print("return table.concat(out, \"\\n\")")


# ---------------------------------------------------------------------------
def cmd_sig(paths):
    for p in paths:
        b = open(p, "rb").read()
        n, nl, c = sig_of(b)
        print("%s | %d | %d | %s" % (p.replace(BS, "/"), n, nl, c))


def main():
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__ or "usage")
    cmd = args[0]
    if cmd == "split" and len(args) == 3:
        cmd_split(args[1], args[2])
    elif cmd == "verify" and len(args) == 4:
        sys.exit(cmd_verify(args[1], args[2], args[3]))
    elif cmd == "sig" and len(args) >= 2:
        cmd_sig(args[1:])
    elif cmd == "emit-multi":
        kb = 14.0
        mods = []
        i = 1
        while i < len(args):
            if args[i] == "--kb":
                kb = float(args[i + 1])
                i += 2
            elif args[i] == "--mod":
                f, parent, name = args[i + 1].split("|")
                mods.append((f, parent, name, "ModuleScript"))
                i += 2
            else:
                raise SystemExit("알 수 없는 옵션: " + args[i])
        cmd_emit_multi(kb, mods)
    elif cmd == "emit":
        opts = {"--parent": None, "--name": None, "--class": "ModuleScript", "--kb": "10", "--part": None}
        rest = args[1:]
        file_path = rest[0]
        list_only = False
        i = 1
        while i < len(rest):
            if rest[i] == "--list":
                list_only = True
                i += 1
            elif rest[i] in opts:
                opts[rest[i]] = rest[i + 1]
                i += 2
            else:
                raise SystemExit("알 수 없는 옵션: " + rest[i])
        if opts["--name"] is None or opts["--parent"] is None:
            raise SystemExit("--parent 와 --name 이 필요하다")
        cmd_emit(file_path, opts["--parent"], opts["--name"], opts["--class"], float(opts["--kb"]),
                 int(opts["--part"]) if opts["--part"] else None, list_only)
    else:
        raise SystemExit("사용법은 파일 머리 주석을 본다")


main()
