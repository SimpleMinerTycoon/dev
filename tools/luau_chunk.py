# Luau 조각 출력기 (T03). 파일의 줄 범위를 execute_luau에 그대로 붙일 수 있는 이스케이프 줄 표로 바꾼다.
#
# 쓰는 곳: Studio MCP execute_luau는 큰 소스를 한 번에 못 받으므로, 줄 경계에서 약 8~12KB 조각으로 잘라
#          Source에 이어 붙이고(조각마다 길이·줄바꿈 수·crc32를 파이썬이 센 값과 맞춘다) 마지막 조각 뒤에 제자리로 옮긴다.
#
# 사용법 (hq 루트에서, 반드시 python -I):
#   python -I departments/dev/tools/luau_chunk.py <파일> <시작줄> <끝줄>
#       줄마다 "..." 문자열로 바꾼 `local c = { ... }` 표만 출력한다. 쓸 때는 table.concat(c)를 이어 붙인다.
#   python -I departments/dev/tools/luau_chunk.py [--keep-utf8] --wrap <ModuleScript 이름> <파일> <시작줄> <끝줄>
#       ServerStorage.__Stage_T03.<이름>에 이어 붙이고 길이·줄바꿈 수·crc32를 돌려주는 execute_luau 코드 전체를 출력한다.
#       시작줄이 1이면 Source를 새로 쓰고(첫 조각), 아니면 이어 붙인다. 마지막 줄에 `-- EXPECT ...`(파이썬이 센 누적 값)가 붙는다.
#   python -I departments/dev/tools/luau_chunk.py --sig <파일> <끝줄> [<끝줄> ...]
#       각 끝줄까지의 누적 '길이 줄바꿈수 crc32'를 표로 출력한다(조각 표 확인용).
#
# 이스케이프: `\`, `"`, 탭(\t), 제어 문자와 CR(\xNN)는 항상 이스케이프한다. 줄 끝 공백은 따옴표 안이라 그대로 두어도 되지만
#   눈에 보이게 \x20으로 쓴다. ASCII 밖 바이트는 기본이 \xNN(원본 ProfileStore용)이고, --keep-utf8을 주면 UTF-8 글자를 그대로 둔다
#   (한글 주석이 있는 우리 소스용. 조각이 짧아지고 읽기 쉽다).
# 줄 끝: 파일 마지막 줄이 줄바꿈 없이 끝나면 그 줄에는 \n을 붙이지 않는다(원본 ProfileStore는 끝 줄바꿈이 없다).
import sys
import zlib

BS = chr(92)


def esc_line(b, keep_utf8):
    # 줄 끝 공백 수
    n = len(b)
    t = n
    while t > 0 and b[t - 1:t] == b' ':
        t -= 1
    out = []
    if keep_utf8:
        text = b[:t].decode('utf-8')
        for ch in text:
            o = ord(ch)
            if ch == BS:
                out.append(BS + BS)
            elif ch == '"':
                out.append(BS + '"')
            elif ch == '\t':
                out.append(BS + 't')
            elif o < 0x20 or o == 0x7f:
                out.append(BS + 'x%02x' % o)
            else:
                out.append(ch)
    else:
        for byte in b[:t]:
            if byte == 0x5c:
                out.append(BS + BS)
            elif byte == 0x22:
                out.append(BS + '"')
            elif byte == 0x09:
                out.append(BS + 't')
            elif byte < 0x20 or byte >= 0x7f:
                out.append(BS + 'x%02x' % byte)
            else:
                out.append(chr(byte))
    out.append((BS + 'x20') * (n - t))
    return '"' + ''.join(out) + '"'


def split_lines(src):
    # 반환: (줄 바이트 목록, 마지막 줄이 줄바꿈으로 끝나는지)
    parts = src.split(b'\n')
    ends_with_newline = (len(parts) > 0 and parts[-1] == b'')
    if ends_with_newline:
        parts = parts[:-1]
    return parts, ends_with_newline


def prefix_bytes(src, end_line):
    parts, ends_with_newline = split_lines(src)
    end_line = min(end_line, len(parts))
    out = b''
    for i in range(end_line):
        out += parts[i]
        if i < len(parts) - 1 or ends_with_newline:
            out += b'\n'
    return out


def sig(b):
    return len(b), b.count(10), format(zlib.crc32(b) & 0xffffffff, '08x')


def chunk_table(src, a, bnum, keep_utf8):
    parts, ends_with_newline = split_lines(src)
    bnum = min(bnum, len(parts))
    lines = []
    for i in range(a - 1, bnum):
        s = esc_line(parts[i], keep_utf8)
        last_line_without_newline = (i == len(parts) - 1) and not ends_with_newline
        if not last_line_without_newline:
            s = s[:-1] + BS + 'n"'
        lines.append(s + ',')
    return 'local c = {\n' + '\n'.join(lines) + '\n}\n'


CRC_FN = ('local function crc32(s) local t={} for i=0,255 do local c=i for _=1,8 do c=bit32.bxor(bit32.rshift(c,1), '
          'if bit32.band(c,1)==1 then 0xEDB88320 else 0) end t[i]=c end local r=0xFFFFFFFF for i=1,#s do '
          'r=bit32.bxor(t[bit32.bxor(bit32.band(r,0xFF),string.byte(s,i))],bit32.rshift(r,8)) end '
          'return bit32.bxor(r,0xFFFFFFFF) end')


def wrap_code(name, table_code, first):
    head = (
        'local SS = game:GetService("ServerStorage")\n'
        'local stage = SS:FindFirstChild("__Stage_T03")\n'
        'if stage == nil then stage = Instance.new("Folder"); stage.Name = "__Stage_T03"; stage.Parent = SS end\n'
        'local m = stage:FindFirstChild("%s")\n'
        'if m == nil then m = Instance.new("ModuleScript"); m.Name = "%s"; m.Parent = stage end\n' % (name, name)
    )
    body = table_code
    if first:
        body += 'm.Source = table.concat(c)\n'
    else:
        body += 'm.Source = m.Source .. table.concat(c)\n'
    tail = (
        CRC_FN + '\n'
        'local src = m.Source\n'
        'return string.format("len=%d nl=%d crc=%08x", #src, select(2, string.gsub(src, "\\n", "")), crc32(src))\n'
    )
    return head + body + tail


def main():
    args = sys.argv[1:]
    keep_utf8 = False
    wrap = None
    sig_mode = False
    while args and args[0].startswith('--'):
        flag = args.pop(0)
        if flag == '--keep-utf8':
            keep_utf8 = True
        elif flag == '--wrap':
            wrap = args.pop(0)
        elif flag == '--sig':
            sig_mode = True
        else:
            sys.exit('알 수 없는 옵션: ' + flag)
    sys.stdout.reconfigure(encoding='utf-8', newline='\n')
    if sig_mode:
        src = open(args[0], 'rb').read()
        print('끝줄 | 길이 | 줄바꿈 수 | crc32')
        for e in args[1:]:
            ln, nl, crc = sig(prefix_bytes(src, int(e)))
            print('%s | %d | %d | %s' % (e, ln, nl, crc))
        return
    path, a, bnum = args[0], int(args[1]), int(args[2])
    src = open(path, 'rb').read()
    table_code = chunk_table(src, a, bnum, keep_utf8)
    if wrap is None:
        sys.stdout.write(table_code)
        return
    sys.stdout.write(wrap_code(wrap, table_code, a == 1))
    ln, nl, crc = sig(prefix_bytes(src, bnum))
    sys.stdout.write('-- EXPECT len=%d nl=%d crc=%s\n' % (ln, nl, crc))


main()
