--[[
  Theme (ReplicatedStorage.Shared.UI.Theme) - UI 색, 글꼴, 글자 크기, 형태, 모션 토큰
  원본: UI 스펙 3.1~3.6, 계획 4.4 / 부록 A-T06 (디자인팀이 만들고, 개발팀은 읽기만 한다)

  계약(웨이브 1 끝 동결): Theme = { Colors, Rarity, Star, Font, Type, Shape, Motion, BagTierColor }
    Colors        색 이름 -> Color3 (한 색은 한 뜻, 스펙 3.1 표)
    Rarity        일반~비밀 7등급 색 (칩 바탕으로만 쓰고 글자는 Ink)
    Star          환생 별 3구간 색
    Font          Display(숫자와 영문 전용), Bold(라벨 제목 한글), Body(설명) - Font 값
    Type          글자 크기 사다리 Hero/Number/Title/Label/Body/Caption = { Size(dp), Font, Stroke? }
    Shape         외곽선 두께, 모서리, 립, 눌림, 딤, 강조 링 값(dp)
    Motion        시간과 이징 (스펙 3.6). Tween 항목은 { Time, Style, Direction }
    BagTierColor  가방 1~3단계 아이콘 몸통 색 3개 (상점 가방 카드에서 IconKit.build("Bag", ...)에 넘긴다)
  동결 뒤 새 토큰은 PM 승인으로만 더한다. 기존 이름과 값의 뜻은 바꾸지 않는다.
  화면 숫자(dp, 초)는 코드에 직접 쓰지 말고 여기 값을 쓴다 (스펙 6.5-12). 외부 에셋 0: 글꼴은 Roblox 내장 패밀리뿐이다.
]]

local C = Color3.fromHex

local Colors = {
  Ink = C("#1B1633"), InkSoft = C("#3A3360"), White = C("#FFFFFF"),
  Navy = C("#262B52"), NavyDeep = C("#181B38"), Slate = C("#8D93C4"),
  Cream = C("#FFF4DC"), CreamDeep = C("#F0D9A6"),
  Gold = C("#FFC62E"), GoldDeep = C("#D99100"),
  Orange = C("#FF8A1F"), OrangeDeep = C("#C9560A"),
  Green = C("#5FCD55"), GreenDeep = C("#2E9A3A"), GreenInk = C("#1F7A2E"),
  Red = C("#FF4F63"), RedDeep = C("#BF2840"), RedLight = C("#FF9AA5"),
  Sky = C("#28D7FF"), SkyDeep = C("#1596C9"),
  Purple = C("#9A6BFF"), PurpleDeep = C("#6538C9"),
  Gray = C("#A5A3C4"), GrayDeep = C("#6D6A93"),
  Brown = C("#A86A32"), BrownDeep = C("#6E4220"),
}

local Rarity = {
  Common = C("#D9D7EA"), Uncommon = C("#5FCD55"), Rare = C("#4DA3FF"), Epic = C("#A06BFF"),
  Legendary = C("#FFB02E"), Mythic = C("#FF4FA3"), Secret = C("#2EE6D6"),
}

local Star = { Bronze = C("#CD7F32"), Gold = C("#F5C518"), Purple = C("#B388FF") }

local Fonts = {
  Display = Font.fromEnum(Enum.Font.FredokaOne),
  Bold = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold),
  Body = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Regular),
}

local Type = {
  Hero = { Size = 32, Font = Fonts.Bold, Stroke = 2.5 },
  Number = { Size = 24, Font = Fonts.Display },
  Title = { Size = 20, Font = Fonts.Bold },
  Label = { Size = 16, Font = Fonts.Bold },
  Body = { Size = 14, Font = Fonts.Body },
  Caption = { Size = 12, Font = Fonts.Body },
}

local Shape = {
  PlateStroke = 3, ChipStroke = 2, TextStroke = 2, TextStrokeBig = 2.5,
  PlateCorner = 16, CardCorner = 14, ButtonCorner = 12, ChipCorner = 8, FullCorner = UDim.new(0.5, 0),
  Lip = 5, PressFace = 3, PressLip = 2,
  DimTransparency = 0.45, HaloGrow = 4, HaloStroke = 3,
  Tilt = { Soft = -2, Strong = -4 },
  Grid = { 4, 8, 12, 16, 24 }, IconGap = 6,
}

local Out, In, InOut = Enum.EasingDirection.Out, Enum.EasingDirection.In, Enum.EasingDirection.InOut
local function tw(time, style, direction)
  return { Time = time, Style = style, Direction = direction }
end

local Motion = {
  Tap = { Press = tw(0.06, Enum.EasingStyle.Quad, Out), Release = tw(0.12, Enum.EasingStyle.Back, Out), FaceDrop = 3, Scale = 0.96 },
  Hover = { Tween = tw(0.1, Enum.EasingStyle.Quad, Out), Scale = 1.04 },
  PopIn = { Tween = tw(0.22, Enum.EasingStyle.Back, Out), ScaleFrom = 0.85 },
  PopOut = { Tween = tw(0.14, Enum.EasingStyle.Quad, In), ScaleTo = 0.92 },
  SlideDown = { Enter = tw(0.25, Enum.EasingStyle.Quart, Out), Exit = tw(0.2, Enum.EasingStyle.Quad, In), Offset = -24 },
  Bump = { Tween = tw(0.18, Enum.EasingStyle.Quad, Out), Scale = 1.14 },
  Shake = { StepTime = 0.04, Steps = 4, Amplitude = 6, RotationDeg = 6 },
  CountUp = { Base = 0.35, PerLog10 = 0.12, Min = 0.35, Max = 1.0, Style = Enum.EasingStyle.Quad, Direction = Out },
  Pulse = { Tween = tw(1.0, Enum.EasingStyle.Sine, InOut), Scale = 1.06, Repeats = 3 },
  Float = { Tween = tw(0.7, Enum.EasingStyle.Quad, Out), Rise = 28, FadeTime = 0.25 },
  BarFill = { Tween = tw(0.15, Enum.EasingStyle.Quad, Out) },
  Modal = { DimFade = 0.15, LowFxFade = 0.1 },
  LowFxTimeScale = 0.5,
}

local BagTierColor = { Colors.Gray, Colors.Sky, Colors.Brown }

local function freeze(t)
  if type(t) == "table" and not table.isfrozen(t) then
    table.freeze(t)
    for _, v in t do
      freeze(v)
    end
  end
  return t
end

return freeze({
  Colors = Colors,
  Rarity = Rarity,
  Star = Star,
  Font = Fonts,
  Type = Type,
  Shape = Shape,
  Motion = Motion,
  BagTierColor = BagTierColor,
})
