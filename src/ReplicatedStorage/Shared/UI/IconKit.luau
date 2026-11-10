--[[
  IconKit (ReplicatedStorage.Shared.UI.IconKit) - 도형 조합 아이콘 13종 (업로드 이미지 없음, 이모지와 글리프 없음)
  원본: UI 스펙 3.5, 계획 4.4 / 부록 A-T06 (디자인팀이 만들고, 개발팀은 읽기만 한다)

  IconKit.build(name: string, sizeDp: number, color: Color3?) -> Frame
    정사각 Frame(투명, Size sizeDp x sizeDp, 자식 AspectRatio, 속성 IconName)을 돌려준다. 부품 위치와 크기는 비율이라 크기가 달라도 같은 모양이다.
    color는 주색(몸통)만 바꾼다. 외곽선(Ink)과 부속 색은 그대로다. 호출한 쪽이 Name, Position, Parent를 정하고 필요하면 Rotation으로 돌린다.
    모르는 이름은 경고를 내고 빈 정사각 Frame을 돌려준다.
  IconKit.Names = 13종 이름 목록 (스펙 3.5의 11종 + Alert + Chevron)

  이름        주색(color가 바꾸는 부분)        기본 주색   메모
  Coin        Body(동전 면)                     Gold
  Bag         Body(몸통)                        Brown       덮개 Flap은 BrownDeep 고정
  Pickaxe     ArmL, ArmR(머리)                  Gray        손잡이는 Brown 고정. 폴백이고 상점과 큰 아이콘은 실제 모델을 쓴다
  Shop        Body(건물 몸통)                   Cream       차양은 Red와 White 줄무늬 고정
  Gear        Tooth1~4, Disc(톱니와 몸통)       Gray        가운데 구멍은 Navy 고정
  Lock        Shackle, Body                     Gray
  Check       BarA, BarB                        Green
  Close       BarA, BarB                        White
  Pin         Diamond, Disc                     Gold        뾰족한 쪽이 위(Rotation 0)를 본다. 가리킬 방향은 호출한 쪽이 Rotation으로 돌린다
  OreChip     Body(광석 조각)                   Gray        광석 색을 넘긴다
  Spark       A, B                              Gold
  Alert       Disc(느낌표 바탕)                 White      느낌표는 Ink 고정
  Chevron     BarA, BarB                        White      아래를 본다(접기와 스크롤). 방향은 호출한 쪽이 Rotation으로 돌린다
]]

local Theme = require(script.Parent.Theme)
local C = Theme.Colors
local INK = C.Ink
local STROKE = Theme.Shape.ChipStroke

local IconKit = {}

IconKit.Names = table.freeze({
  "Coin", "Bag", "Pickaxe", "Shop", "Gear", "Lock", "Check", "Close", "Pin", "OreChip", "Spark", "Alert", "Chevron",
})

-- 부품 하나: 컨테이너를 0~1 단위로 보고 중심 (cx, cy)와 크기 (w, h)를 비율로 둔다.
-- fill이 nil이면 투명. o = { r 모서리 비율, rot 회전, tr 투명도, stroke 외곽선 색, th 외곽선 두께, clip }
local function box(parent, name, cx, cy, w, h, fill, o)
  local f = Instance.new("Frame")
  f.Name = name
  f.AnchorPoint = Vector2.new(0.5, 0.5)
  f.Position = UDim2.fromScale(cx, cy)
  f.Size = UDim2.fromScale(w, h)
  f.BorderSizePixel = 0
  if fill then
    f.BackgroundColor3 = fill
  else
    f.BackgroundTransparency = 1
  end
  if o then
    if o.tr then
      f.BackgroundTransparency = o.tr
    end
    if o.rot then
      f.Rotation = o.rot
    end
    if o.clip then
      f.ClipsDescendants = true
    end
    if o.r then
      local k = Instance.new("UICorner")
      k.Name = "Corner"
      k.CornerRadius = UDim.new(o.r, 0)
      k.Parent = f
    end
    if o.stroke then
      local s = Instance.new("UIStroke")
      s.Name = "Stroke"
      s.Color = o.stroke
      s.Thickness = o.th or STROKE
      s.LineJoinMode = Enum.LineJoinMode.Round
      s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
      s.Parent = f
    end
  end
  f.Parent = parent
  return f
end

-- 두 점 사이의 둥근 막대. m은 Ink 밑판(외곽선 효과)에 더하는 여백이다.
local function bar(parent, name, ax, ay, bx, by, t, fill, m)
  local dx, dy = bx - ax, by - ay
  local len = math.sqrt(dx * dx + dy * dy) + t + 2 * m
  return box(parent, name, (ax + bx) / 2, (ay + by) / 2, len, t + 2 * m, fill, { r = 0.5, rot = math.deg(math.atan2(dy, dx)) })
end

local build = {}

build.Coin = function(root, S, col)
  box(root, "Body", 0.5, 0.5, 0.92, 0.92, col or C.Gold, { r = 0.5, stroke = INK })
  box(root, "Ring", 0.5, 0.5, 0.64, 0.64, nil, { r = 0.5, stroke = C.GoldDeep })
  box(root, "Shine", 0.34, 0.32, 0.16, 0.16, C.White, { r = 0.5, tr = 0.4 })
end

build.Bag = function(root, S, col)
  box(root, "Strap", 0.5, 0.2, 0.36, 0.3, nil, { r = 0.4, stroke = INK })
  local body = box(root, "Body", 0.5, 0.62, 0.8, 0.64, col or C.Brown, { r = 0.22, stroke = INK })
  box(body, "Flap", 0.5, 0.16, 1, 0.32, C.BrownDeep, { r = 0.4 })
end

build.Pickaxe = function(root, S, col)
  local rig = box(root, "Rig", 0.5, 0.5, 1, 1, nil, { rot = 45 })
  box(rig, "Handle", 0.5, 0.58, 0.13, 0.8, C.Brown, { r = 0.5, stroke = INK })
  local head = col or C.Gray
  box(rig, "ArmL", 0.32, 0.33, 0.44, 0.15, head, { r = 0.5, rot = -31.4, stroke = INK })
  box(rig, "ArmR", 0.68, 0.33, 0.44, 0.15, head, { r = 0.5, rot = 31.4, stroke = INK })
end

build.Shop = function(root, S, col)
  box(root, "Body", 0.5, 0.68, 0.76, 0.46, col or C.Cream, { r = 0.1, stroke = INK })
  local awning = box(root, "Awning", 0.5, 0.34, 0.92, 0.3, nil, { r = 0.2, stroke = INK, clip = true })
  for i = 1, 4 do
    box(awning, "Stripe" .. i, (i - 0.5) / 4, 0.5, 0.25, 1, (i % 2 == 1) and C.Red or C.White)
  end
  box(root, "Door", 0.5, 0.8, 0.18, 0.26, C.BrownDeep, { r = 0.2 })
end

build.Gear = function(root, S, col)
  local g = col or C.Gray
  for i = 0, 3 do
    box(root, "Tooth" .. (i + 1), 0.5, 0.5, 0.22, 0.94, g, { r = 0.25, rot = i * 45, stroke = INK })
  end
  box(root, "Disc", 0.5, 0.5, 0.66, 0.66, g, { r = 0.5, stroke = INK })
  box(root, "Hole", 0.5, 0.5, 0.26, 0.26, C.Navy, { r = 0.5, stroke = INK })
end

build.Lock = function(root, S, col)
  local g = col or C.Gray
  box(root, "Shackle", 0.5, 0.36, 0.44, 0.5, nil, { r = 0.5, stroke = g, th = math.max(2, S * 0.09) })
  box(root, "Body", 0.5, 0.67, 0.66, 0.46, g, { r = 0.16, stroke = INK })
  box(root, "Keyhole", 0.5, 0.65, 0.1, 0.1, INK, { r = 0.5 })
end

build.Check = function(root, S, col)
  local m = STROKE / S
  local g = col or C.Green
  bar(root, "OutA", 0.2, 0.52, 0.42, 0.74, 0.17, INK, m)
  bar(root, "OutB", 0.42, 0.74, 0.82, 0.3, 0.17, INK, m)
  bar(root, "BarA", 0.2, 0.52, 0.42, 0.74, 0.17, g, 0)
  bar(root, "BarB", 0.42, 0.74, 0.82, 0.3, 0.17, g, 0)
end

build.Close = function(root, S, col)
  local m = STROKE / S
  local w = col or C.White
  bar(root, "OutA", 0.2, 0.2, 0.8, 0.8, 0.18, INK, m)
  bar(root, "OutB", 0.8, 0.2, 0.2, 0.8, 0.18, INK, m)
  bar(root, "BarA", 0.2, 0.2, 0.8, 0.8, 0.18, w, 0)
  bar(root, "BarB", 0.8, 0.2, 0.2, 0.8, 0.18, w, 0)
end

build.Pin = function(root, S, col)
  local m = STROKE / S
  local g = col or C.Gold
  box(root, "OutDiamond", 0.5, 0.45, 0.42 + 2 * m, 0.42 + 2 * m, INK, { r = 0.1, rot = 45 })
  box(root, "OutDisc", 0.5, 0.6, 0.6 + 2 * m, 0.6 + 2 * m, INK, { r = 0.5 })
  box(root, "Diamond", 0.5, 0.45, 0.42, 0.42, g, { r = 0.1, rot = 45 })
  box(root, "Disc", 0.5, 0.6, 0.6, 0.6, g, { r = 0.5 })
end

build.OreChip = function(root, S, col)
  box(root, "Body", 0.5, 0.5, 0.6, 0.6, col or C.Gray, { r = 0.12, rot = 45, stroke = INK })
  box(root, "Shine", 0.43, 0.41, 0.14, 0.14, C.White, { r = 0.15, rot = 45, tr = 0.35 })
end

build.Spark = function(root, S, col)
  local m = STROKE / S
  local g = col or C.Gold
  box(root, "OutA", 0.5, 0.5, 0.6 + 2 * m, 0.6 + 2 * m, INK, { r = 0.12 })
  box(root, "OutB", 0.5, 0.5, 0.6 + 2 * m, 0.6 + 2 * m, INK, { r = 0.12, rot = 45 })
  box(root, "A", 0.5, 0.5, 0.6, 0.6, g, { r = 0.12 })
  box(root, "B", 0.5, 0.5, 0.6, 0.6, g, { r = 0.12, rot = 45 })
end

build.Alert = function(root, S, col)
  box(root, "Disc", 0.5, 0.5, 0.92, 0.92, col or C.White, { r = 0.5, stroke = INK })
  box(root, "Bar", 0.5, 0.42, 0.13, 0.36, INK, { r = 0.5 })
  box(root, "Dot", 0.5, 0.74, 0.14, 0.14, INK, { r = 0.5 })
end

build.Chevron = function(root, S, col)
  local m = STROKE / S
  local w = col or C.White
  bar(root, "OutA", 0.2, 0.36, 0.5, 0.66, 0.17, INK, m)
  bar(root, "OutB", 0.5, 0.66, 0.8, 0.36, 0.17, INK, m)
  bar(root, "BarA", 0.2, 0.36, 0.5, 0.66, 0.17, w, 0)
  bar(root, "BarB", 0.5, 0.66, 0.8, 0.36, 0.17, w, 0)
end

function IconKit.build(name, sizeDp, color)
  local S = (type(sizeDp) == "number" and sizeDp > 0) and sizeDp or 24
  local root = Instance.new("Frame")
  root.Name = tostring(name)
  root.Size = UDim2.fromOffset(S, S)
  root.BackgroundTransparency = 1
  root.BorderSizePixel = 0
  root:SetAttribute("IconName", tostring(name))
  local ratio = Instance.new("UIAspectRatioConstraint")
  ratio.Name = "AspectRatio"
  ratio.AspectRatio = 1
  ratio.Parent = root
  local fn = build[name]
  if fn then
    fn(root, S, if typeof(color) == "Color3" then color else nil)
  else
    warn("[IconKit] 모르는 아이콘 이름: " .. tostring(name))
  end
  return root
end

return table.freeze(IconKit)
