#Requires AutoHotkey v2.0
#SingleInstance Force

; ---------------------------------------------------------------
; Macro Launcher + in-game overlay
; Put your macros (.ahk or .exe) in a folder called "macros"
; next to this script.
;   - Click a row to toggle a macro
;   - Right-click a row (or click its key cell) to set a hotkey:
;       Toggle = press the key to switch the macro on/off
;       Hold   = macro is on only while the key is held
;   - Hover a row: pencil = display name, </> = view/edit code
;   - Overlay lists active macros on top of your game,
;     popups show when a macro turns on/off
;   - "Move / resize" lets you drag and resize the overlay
; ---------------------------------------------------------------

CoordMode "Mouse", "Screen"
DetectHiddenWindows true

macroDir := A_ScriptDir "\macros"
iniFile  := A_ScriptDir "\launcher.ini"
DirCreate macroDir
if !FileExist(iniFile)
    FileAppend "", iniFile, "UTF-16"

dpi := A_ScreenDPI / 96

; Colors
cOvBg      := "0B1220"
cOvBorder  := "1C2A40"
cOvBlue    := "1E88D4"
cOvText    := "E6EDF7"
cOvMuted   := "9AA9C0"
cGray      := "5B6B80"

cBg        := cOvBg
cCard      := "14213A"
cCardHover := "1D2E4F"
cText      := cOvText
cMuted     := cOvMuted
cAccent    := cOvBlue
cAccentHov := "3AA0EA"
cOnAcc     := "FFFFFF"
cBtn       := "14213A"
cBtnHover  := "1F3257"
storedOpacity := SafeInt(IniRead(iniFile, "Theme", "mainOpacity", "100"), 100)
mainOpacity := storedOpacity >= 10 && storedOpacity <= 100 ? storedOpacity : 100
if mainOpacity != storedOpacity
    SafeWrite(mainOpacity, "Theme", "mainOpacity")
mainAlpha := Round(255 * mainOpacity / 100)

cRow       := "0B1220"
cRowHover  := "111C32"
cDotOff    := "2A3A52"
cNameOff   := "9AA9C0"

; State
running    := Map()   ; macro file name -> process ID
rows       := Map()   ; macro file name -> its controls
ctlName    := Map()   ; control HWND -> macro file name
hoverMap   := Map()   ; control HWND -> hover group (main window)
extraHover := Map()   ; control HWND -> hover group (editor windows)
editors    := Map()   ; macro file name -> editor window HWND
binds      := Map()   ; macro file name -> {key, mode}
activeHK   := []
fadeItems  := Map()
btns       := []
curGrp     := 0
lastTick   := 0
g := ""
hdrCount := ""
bodyBg := ""
bodyBgBmp := 0
bodyBgH := 0
mainBitmaps := Map()   ; control HWND -> surface currently shown in it
btnMap := Map()        ; button HWND -> its owner-draw state
updBtn := ""
modalOpen := 0     ; secondary dialogs currently open over the main window
sceneStill := 0, sceneSurf := 0, bgSurf := 0, banSurf := 0
moving := false    ; the window is being dragged or resized
retiredSurfs := []
rowSlideDone := false
windowIcons := Map()
mf := {a: 255, t: 255, active: false, closing: false}

; Overlay state
ov := "", ovPool := [], ovShown := []
ovLine := "", ovGrip := "", ovDone := ""
ovBgCtl := "", ovBgBmp := 0
ovW := 0, ovH := 0
ovBaseW := 320
ovAlpha := 235
editMode := false
resizing := false
ovEnabled := true
popups := true
ovX := 0, ovY := 0, ovScale := 1.0

; Popup state
tg := "", tBar := "", tProg := "", tTitle := "", tSub := ""
tx := 0, ty := 0, tw := 0, th := 0
toastAlpha := 240
toastEnd := 0
toastDur := 2400
toastActive := false

page := "macros"
macroPage := 1
tabBar := "", updStatus := "", updWhat := "", updateVersion := "unknown"
UPDATE_OWNER := "Taxeess", UPDATE_REPO := "MacroLauncher", UPDATE_BRANCH := "main"
logs := [], started := Map()
actCtl := "", updTab := ""
updBtn := ""
modalOpen := 0     ; secondary dialogs currently open over the main window
noMacros := false
sliderDragging := false
sliderDragTarget := ""
latestSha := "", latestMsg := "", chk := ""
panicKey := IniRead(iniFile, "Panic", "key", "^!End")
ApplyTheme(IniRead(iniFile, "Theme", "style", "Dusk"))
accentMode := IniRead(iniFile, "Theme", "accentMode", "theme")
RefreshAccent()

ahkExe := A_IsCompiled ? A_ProgramFiles "\AutoHotkey\v2\AutoHotkey64.exe" : A_AhkPath

toasts := [], banner := ""
motion := IniRead(iniFile, "Theme", "motion", "1") = "1"
motionTime := 0
pageAt := 0
motionLast := A_TickCount
; animation frames are driven by the main Tick timer
DllCall("LoadLibrary", "str", "gdiplus")
si := Buffer(24, 0), NumPut("uint", 1, si), gdipToken := 0
DllCall("gdiplus\GdiplusStartup", "ptr*", &gdipToken, "ptr", si, "ptr", 0)
UpdateTrayIcon()
closeTray := IniRead(iniFile, "Options", "closeTray", "0") = "1"
toastBottom := IniRead(iniFile, "Options", "toastBottom", "0") = "1"
toastTime := Max(1000, Min(20000, SafeInt(IniRead(iniFile, "Options", "toastTime", "2600"), 2600)))
ovAlpha := Max(0, Min(255, SafeInt(IniRead(iniFile, "Options", "ovAlpha", "235"), 235)))
lowPower := IniRead(iniFile, "Options", "lowPower", "0") = "1"
page := IniRead(iniFile, "Window", "tab", "macros")
if !InStr("|macros|activity|themes|settings|sound|options|updates|", "|" page "|")
    page := "macros"
A_TrayMenu.Insert("1&", "Open Macro Launcher", ShowMain)
A_TrayMenu.Default := "Open Macro Launcher"
A_TrayMenu.Insert("2&", "Stop all macros", (*) => StopAll())
A_TrayMenu.Insert("3&", "Open macros folder", (*) => Run(macroDir))
OnMessage(0x20A, OnWheel)
A_TrayMenu.Insert("4&", "Overlay on / off", TrayOverlay)
A_TrayMenu.Insert("5&", "Reset overlay position", ResetOverlayPos)
; shortcuts that only work while the launcher is the active window
HotIf (*) => g && !panicBusy && WinActive("ahk_id " g.Hwnd)
Hotkey "F5", (*) => (LoadBinds(), RegisterBinds(), Build())
for i, tabName in ["macros", "activity", "themes", "settings", "sound", "options", "updates"]
    Hotkey "^" i, SwitchPage.Bind(tabName)
HotIf
panicBusy := false
moveBtn := ""
popKey := "", popAt := 0
SetTimer WatchMacros, 2000
alwaysTop := IniRead(iniFile, "Options", "alwaysTop", "0") = "1"
startHidden := IniRead(iniFile, "Options", "startHidden", "0") = "1"
toggleSound := IniRead(iniFile, "Options", "toggleSound", "0") = "1"
soundName := IniRead(iniFile, "Options", "soundName", "Chime")
soundVol := Max(0, Min(100, SafeInt(IniRead(iniFile, "Options", "soundVol", "35"), 35)))
wobbly := IniRead(iniFile, "Options", "wobbly", "0") = "1"
wob := ""
lastFrameAt := 0, lastOvDraw := 0
frameNo := 0, themeHover := ""
AnimMs := 16, AnimLowMs := 66, animInterval := 16
sndMenu := "", sndTimer := "", sndHovers := []
OnMessage(0x231, WobbleStart)
OnMessage(0x231, MoveStart)
OnMessage(0x232, MoveEnd)
OnMessage(0x232, WobbleRelease)
OnMessage(0x216, WobbleMoving)
LoadSettings()
LoadBinds()
RegisterBinds()
OnMessage(0x201, OnLBtnDown)
OnMessage(0x203, OnLBtnDown)
OnMessage(0x200, OnSliderMouseMove)
OnMessage(0x202, OnSliderMouseUp)
OnMessage(0x2B, MainDrawItem)
OnMessage(0x232, OnExitSizeMove)
OnExit(ShutDown)
SetPanic(panicKey)
SetTimer UpdateTimes, 500
SetTimer CheckAlive, 1500
SetTimer CheckHover, 40
SetTimer Tick, 16
BuildToast()
Build(true)
StartCheck()
SetTimer PrepareSounds, -1200

; ===============================================================
;  Themes (the accent color is chosen separately in Settings)
; ===============================================================

ThemeList() {
    static list := [
        ; bg, border, text, muted, card, hover, row, rowHover, off
        {name: "Dusk",    fx: "dusk",    acc: "8F86F0", c: ["3D3763","8F84BC","FFFFFF","D3CBEA","564D82","6E63A0","564D82","6A609A","8A80B0"]},
        {name: "Nebula",  fx: "nebula",  acc: "8B3DFF", c: ["0D0824","3B2378","F3EEFF","A99BD0","1B1140","2C1C62","170E38","24175A","3A2C66"]},
        {name: "Crimson", fx: "slash",   acc: "E5243B", c: ["0E0C0E","3A1A20","F5EDEE","A8999C","1B1619","2E2025","181417","251B1F","40343A"]},
        {name: "Mono",    fx: "contour", acc: "8A909C", c: ["0F1013","2A2C33","EDEEF2","9A9DA8","1A1C21","2A2D35","17191E","22252C","3A3D46"]},
        {name: "Aqua",    fx: "tri",     acc: "14B8A6", c: ["08110F","17443F","E8FBF8","8FB3AE","0F221F","163631","0D1C1A","132C28","27453F"]},
        {name: "Starlight", fx: "starlight", acc: "D9A63A", c: ["070B1F","2C3566","F4F4FF","A4ACD4","121A3D","1E2859","0F1634","1A2350","323C6E"]},
        {name: "Meteor",  fx: "meteor",  acc: "4F8CFF", c: ["05060F","232A4A","EEF2FF","98A2C4","10142A","1B2142","0C1022","161C38","2C3356"]},
        {name: "Storm",   fx: "storm",   acc: "7C8CFF", c: ["101520","303A50","EDF1F8","9DA8BC","1A2232","273247","161D2B","212A3D","39445A"]},
        {name: "Snowfall", fx: "snow",   acc: "4FA8D8", c: ["0E1A2B","31486A","F2F8FF","A9BCD6","17283F","21385A","142338","1D3150","34496B"]},
        {name: "Aurora",  fx: "aurora",  acc: "1FBF8F", c: ["06101A","1D3A45","ECFFF9","94B8B4","0E202B","163240","0B1A24","122935","264450"]},
        {name: "Synthwave", fx: "synth", acc: "F0439A", c: ["140A2A","4A2A6E","FFF0FB","C3A0D4","231243","341A5E","1D0F39","2C1752","4A3070"]},
        {name: "Navy",    fx: "stars",   acc: "1E88D4", c: ["0B1220","1C2A40","E6EDF7","9AA9C0","14213A","1F3257","111B2E","182844","2A3A52"]}
    ]
    return list
}

ThemeInfo(name) {
    for tm in ThemeList() {
        if tm.name = name
            return tm
    }
    return ThemeList()[1]
}

RefreshAccent() {
    ApplyAccent(accentMode = "custom" ? IniRead(iniFile, "Theme", "accent", "1E88D4") : ThemeInfo(themeName).acc)
}

ToggleAccentMode(*) {
    global accentMode := accentMode = "custom" ? "theme" : "custom"
    SafeWrite(accentMode, "Theme", "accentMode")
    RefreshAccent()
    Build()
}

ApplyTheme(name) {
    global themeName, themeFx, themeDark, cOvBg, cOvBorder, cOvText, cOvMuted, cBg, cText, cMuted
        , cCard, cCardHover, cBtn, cBtnHover, cRowCard, cRowCardHov, cDotOff, cNameOff, cStar
    pick := ThemeInfo(name)
    c := pick.c
    themeName := pick.name, themeFx := pick.fx, themeDark := 1
    cOvBg := cBg := c[1], cOvBorder := c[2]
    cOvText := cText := c[3], cOvMuted := cMuted := cNameOff := c[4]
    cCard := cBtn := c[5], cCardHover := cBtnHover := c[6]
    cRowCard := c[7], cRowCardHov := c[8], cDotOff := c[9]
    cStar := 0xD8CCFF
}

SetTheme(name) {
    global popKey := name, popAt := A_TickCount
    ApplyTheme(name)
    SafeWrite(themeName, "Theme", "style")
    RefreshAccent()
    Build()
    ShowToast("Theme: " themeName, "Macro Launcher", cOvBlue)
}

ThemeCardPos(i, &x, &y) {
    x := 140 + Mod(i - 1, 3) * 128
    y := 34 + ((i - 1) // 3) * 72
}

DrawThemePage(gr) {
    ; slow, quantised preview time keeps the 12 theme cards alive without a redraw every frame
    at := motion ? Floor(motionTime * 3) / 3 : 0.35
    Txt(gr, "Theme", Argb(cOvText), 144, 8, 200, 24, 13.5, 0, 1)
    Txt(gr, "Pick a look  -  the accent follows the theme", Argb(cOvMuted), 290, 8, 226, 24, 10.5, 2)
    for i, tm in ThemeList() {
        ThemeCardPos(i, &x, &y)
        c := tm.c
        sel := tm.name = themeName, hov := tm.name = themeHover && !sel
        state := ScaleAround(gr, x + 60, y + 33, 1 + (hov ? 0.04 : 0) + 0.08 * PopAmount(tm.name))
        RR(gr, 0x16000000, x, y + 3, 120, 66, 12)
        if sel {
            RR(gr, ScCol(0x44, cOvBlue), x - 3, y - 3, 126, 72, 14)
            RR(gr, Argb(cOvBlue), x, y, 120, 66, 11)
            cxp := x + 3, cyp := y + 3, cwp := 114, chp := 60
        } else {
            RR(gr, Argb(hov ? Lerp(cOvBorder, cOvText, 0.40) : Lerp(cOvBorder, cOvBg, 0.58)), x, y, 120, 66, 11)
            cxp := x + 2, cyp := y + 2, cwp := 116, chp := 62
        }
        DrawThemePreview(gr, tm, cxp, cyp, cwp, chp)
        DrawLogo(gr, tm.fx, tm.acc, x + 9, y + 8, 24)
        for j, rowY in [9, 23] {
            RR(gr, ScCol(0xC8, c[7]), x + 48, y + rowY, 62, 11, 4)
            RR(gr, Argb(j = 1 ? tm.acc : c[9]), x + 92, y + rowY + 3, 14, 5, 2.5)
        }
        ; name on a small dark chip so it stays readable on every theme
        chipW := Round(22 + StrLen(tm.name) * 6.4)
        RR(gr, ScCol(0xD6, sel ? Lerp(cOvBlue, c[1], 0.35) : c[1]), x + 7, y + 43, chipW, 18, 9)
        Txt(gr, tm.name, Argb(c[3]), x + 7, y + 43, chipW, 18, 10.5, 1, 1)
        if sel {
            FillEllipse(gr, Argb(cOvBlue), x + 94, y + 6, 17, 17)
            DrawCheck(gr, x + 102.5, y + 14.5)
        }
        DllCall("gdiplus\GdipRestoreGraphics", "ptr", gr, "uint", state)
    }
    Txt(gr, "Accent follows the theme unless you pick your own color in Settings.", Argb(cOvMuted), 144, 332, 372, 18, 10.5)
}

; Small theme preview rendered once per theme and size, then reused (no stepping animation)
DrawThemePreview(gr, tm, x, y, w, h) {
    static cache := Map()
    k := tm.name "|" w "|" h "|" dpi
    if !cache.Has(k) {
        s := NewSurface(w, h)
        ScGrad(s.gr, 0, 0, w, h, tm.c[1], tm.c[1])
        DrawScene(s.gr, tm.fx, 0, 0, w, h, tm.acc, 0.35)
        DllCall("gdiplus\GdipFlush", "ptr", s.gr, "int", 1)
        cache[k] := s
    }
    DllCall("gdiplus\GdipDrawImageRect", "ptr", gr, "ptr", cache[k].bm, "float", x, "float", y, "float", w, "float", h)
}

ScCol(a, hex) {
    return (a << 24) | Integer("0x" hex)
}

ScPoints(pts) {
    b := Buffer(pts.Length * 4)
    for i, v in pts
        NumPut("float", v, b, (i - 1) * 4)
    return b
}

ScPoly(gr, col, pts) {
    b := ScPoints(pts)
    DllCall("gdiplus\GdipFillPolygon", "ptr", gr, "ptr", SolidBrush(col), "ptr", b, "int", pts.Length // 2, "int", 0)
}

ScLine(gr, col, width, pts) {
    b := ScPoints(pts)
    DllCall("gdiplus\GdipDrawLines", "ptr", gr, "ptr", ScPen(col, width), "ptr", b, "int", pts.Length // 2)
}

ScPen(col, width) {
    static cache := Map()
    id := col "|" width
    if !cache.Has(id) {
        pen := 0
        DllCall("gdiplus\GdipCreatePen1", "uint", col, "float", width, "int", 2, "ptr*", &pen)
        cache[id] := pen
    }
    return cache[id]
}

ScGrad(gr, x, y, w, h, top, bottom) {
    br := 0, p1 := ScPoints([x, y]), p2 := ScPoints([x, y + h])
    DllCall("gdiplus\GdipCreateLineBrush", "ptr", p1, "ptr", p2, "uint", Argb(top), "uint", Argb(bottom), "int", 3, "ptr*", &br)
    DllCall("gdiplus\GdipFillRectangle", "ptr", gr, "ptr", br, "float", x, "float", y, "float", w, "float", h)
    DllCall("gdiplus\GdipDeleteBrush", "ptr", br)
}



; Scenery for each theme, placed by fractions of the area it fills
; Scenery for each theme, placed by fractions of the area it fills.
; part: "all" draws everything, "base" only the static artwork, "anim" only the moving parts.
DrawScene(gr, fx, x, y, w, h, acc, animTime := -1, part := "all") {
    global motion, motionTime
    baseOn := part != "anim", animOn := part != "base"
    DllCall("gdiplus\GdipSetClipRect", "ptr", gr, "float", x, "float", y, "float", w, "float", h, "int", 0)
    X_(f) => x + w * f
    Y_(f) => y + h * f
    t := motion ? (animTime >= 0 ? animTime : motionTime) : 0.35
    k := Min(1, w / 400)    ; shrink details on small previews
    if fx = "dusk" {
        if baseOn {
            ScGrad(gr, x, y, w, h, "2F2B55", "9A739C")
            Loop 4
                FillEllipse(gr, 0x14FFE6F0, X_(0.6) - A_Index * h * 0.03, Y_(0.2) - A_Index * h * 0.03, h * (0.1 + A_Index * 0.06), h * (0.1 + A_Index * 0.06))
            ScPoly(gr, 0x66483A6E, [X_(0), Y_(0.72), X_(0.2), Y_(0.55), X_(0.42), Y_(0.76), X_(0.68), Y_(0.58), X_(1), Y_(0.74), X_(1), Y_(1), X_(0), Y_(1)])
            ScPoly(gr, 0xAA2A2148, [X_(0), Y_(0.88), X_(0.3), Y_(0.76), X_(0.55), Y_(0.92), X_(0.8), Y_(0.72), X_(1), Y_(0.86), X_(1), Y_(1), X_(0), Y_(1)])
            ; pagoda
            for i, lv in [[0.36, 0.035], [0.46, 0.05], [0.57, 0.065]] {
                ScPoly(gr, 0xBB2A2148, [X_(0.8 - lv[2]), Y_(lv[1] + 0.05), X_(0.8), Y_(lv[1] - 0.02), X_(0.8 + lv[2]), Y_(lv[1] + 0.05)])
                ScPoly(gr, 0xBB2A2148, [X_(0.8 - lv[2] / 2), Y_(lv[1] + 0.05), X_(0.8 + lv[2] / 2), Y_(lv[1] + 0.05), X_(0.8 + lv[2] / 2), Y_(lv[1] + 0.12), X_(0.8 - lv[2] / 2), Y_(lv[1] + 0.12)])
            }
            ScLine(gr, 0xBB2A2148, 2, [X_(0.8), Y_(0.27), X_(0.8), Y_(0.36)])
        }
        if animOn
            Loop 16 {    ; fireflies
                px := X_(Mod(A_Index * 0.618, 1)) + 12 * Sin(t * 0.6 + A_Index)
                py := Y_(1 - Mod(A_Index * 0.291 + t * 0.03, 1))
                FillEllipse(gr, ScCol(Round(110 + 90 * Sin(t * 2 + A_Index)), "FFE9B0"), px, py, 3, 3)
            }
    } else if fx = "nebula" {
        if baseOn
            ScGrad(gr, x, y, w, h, "0A0620", "1E0E4E")
        if animOn
            for cloud in [[0.55, 0.05, 0x8B3DFF], [0.95, 0.5, 0x5A2BD6], [0.7, 0.98, 0x2E8BFF], [0.15, 0.9, 0xB03DE0]] {
                Loop 8 {
                    r := w * 0.03 * A_Index
                    FillEllipse(gr, 0x12000000 | cloud[3], X_(cloud[1] + 0.06 * Sin(t * 0.35 + cloud[1] * 9)) - r, Y_(cloud[2] + 0.05 * Cos(t * 0.3 + cloud[1] * 7)) - r * 0.6, r * 2, r * 1.2)
                }
            }
    } else if fx = "slash" {
        if animOn {
            for band in [[0.55, 0.09, 0x30], [0.68, 0.025, 0x90], [0.86, 0.14, 0x22]] {
                band := [band[1] + 0.05 * Sin(t * 0.6 + band[2] * 40), band[2], band[3]]
                ScPoly(gr, ScCol(band[3], acc), [X_(band[1] + 0.3), Y_(0), X_(band[1] + 0.3 + band[2]), Y_(0), X_(band[1] - 0.2 + band[2]), Y_(1), X_(band[1] - 0.2), Y_(1)])
            }
            Loop 14 {    ; rising embers
                f := Mod(A_Index * 0.291 + t * (0.05 + Mod(A_Index, 3) * 0.02), 1)
                FillEllipse(gr, ScCol(Round(200 * (1 - f)), acc), X_(Mod(A_Index * 0.618, 1)) + 8 * Sin(t + A_Index), Y_(1 - f), 3, 3)
            }
            ScLine(gr, ScCol(0xE0, acc), 2, [X_(0), Y_(0.995), X_(0.3), Y_(0.995), X_(0.34), Y_(0.97), X_(1), Y_(0.97)])
        }
    } else if fx = "contour" {
        if animOn
            Loop 9 {
                kk := A_Index, pts := []
                Loop 25 {
                    f := (A_Index - 1) / 24
                    pts.Push(X_(f), Y_(kk * 0.11 - 0.06 + 0.06 * Sin(f * 7 + kk * 0.8 + t * 0.6) + 0.03 * Sin(f * 17 + kk - t * 0.4)))
                }
                ScLine(gr, 0x14FFFFFF, 1, pts)
            }
    } else if fx = "tri" {
        if animOn {
            Loop 3 {
                r := h * (0.08 + A_Index * 0.07) * (1 + 0.09 * Sin(t * 1.4 - A_Index * 0.9))
                ScLine(gr, ScCol(0x55 - A_Index * 0x10, acc), 5, [X_(0.82), Y_(0.7) - r, X_(0.82) + r, Y_(0.7) + r * 0.7, X_(0.82) - r, Y_(0.7) + r * 0.7, X_(0.82), Y_(0.7) - r])
            }
            ScLine(gr, ScCol(0xC0, acc), 2, [X_(0.01), Y_(0.12), X_(0.01), Y_(0.01), X_(0.14), Y_(0.01)])
            ScLine(gr, ScCol(0xC0, acc), 2, [X_(0.86), Y_(0.99), X_(0.99), Y_(0.99), X_(0.99), Y_(0.88)])
        }
    } else if fx = "starlight" {
        if baseOn {
            ScGrad(gr, x, y, w, h, "060A1E", "1B2257")
            m := h * 0.2
            FillEllipse(gr, 0xCCFFF1C2, X_(0.84), Y_(0.1), m, m)
            FillEllipse(gr, 0xFF0A0F2A, X_(0.84) + m * 0.3, Y_(0.1) - m * 0.1, m, m)
        }
        if animOn
            Loop 46 {
                i := A_Index
                px := X_(Mod(i * 0.618, 1)), py := Y_(Mod(i * 0.377, 1))
                glow := (Sin(t * (1 + Mod(i, 4) * 0.5) + i) + 1) / 2
                r := (1.5 + Mod(i, 5) * 0.8) * (0.5 + k / 2)
                ScPoly(gr, ScCol(Round(50 + 190 * glow), "FFF3C4"), [px, py - r * 2, px + r * 0.4, py - r * 0.4, px + r * 2, py, px + r * 0.4, py + r * 0.4
                    , px, py + r * 2, px - r * 0.4, py + r * 0.4, px - r * 2, py, px - r * 0.4, py - r * 0.4])
            }
    } else if fx = "meteor" {
        if baseOn {
            ScGrad(gr, x, y, w, h, "03040C", "141A3C")
            Loop 30
                FillEllipse(gr, 0x66FFFFFF, X_(Mod(A_Index * 0.618, 1)), Y_(Mod(A_Index * 0.291, 1)), 1.6, 1.6)
        }
        if animOn {
            len := 30 + 60 * k
            Loop 4 {
                i := A_Index
                f := Mod(t / (1.8 + i * 0.3) + i * 0.27, 1)
                px := X_(Mod(i * 0.41, 1) + 0.45 - f * 0.7), py := Y_(f * 1.3 - 0.15)
                for n, a in [0xE0, 0x80, 0x38]
                    ScLine(gr, ScCol(a, "BFD6FF"), 2.6 - n * 0.6, [px + len * (n - 1) / 3, py - len * (n - 1) / 5, px + len * n / 3, py - len * n / 5])
                FillEllipse(gr, 0xFFFFFFFF, px - 2, py - 2, 4, 4)
            }
        }
    } else if fx = "snow" {
        if baseOn {
            ScGrad(gr, x, y, w, h, "0B1526", "25405F")
            ScPoly(gr, 0x33DCEBFF, [X_(0), Y_(0.93), X_(0.25), Y_(0.88), X_(0.55), Y_(0.95), X_(0.8), Y_(0.89), X_(1), Y_(0.94), X_(1), Y_(1), X_(0), Y_(1)])
        }
        if animOn
            Loop 70 {
                i := A_Index, r := 1 + Mod(i, 4) * 0.7
                px := X_(Mod(i * 0.618, 1)) + 10 * k * Sin(t + i)
                py := Y_(Mod(i * 0.377 + t * (0.03 + Mod(i, 4) * 0.02), 1))
                FillEllipse(gr, ScCol(0x60 + Mod(i, 4) * 0x28, "FFFFFF"), px, py, r, r)
            }
    } else if fx = "aurora" {
        if baseOn {
            ScGrad(gr, x, y, w, h, "030912", "0C2130")
            Loop 30
                FillEllipse(gr, 0x66FFFFFF, X_(Mod(A_Index * 0.618, 1)), Y_(Mod(A_Index * 0.291, 1)), 1.4, 1.4)
        }
        if animOn
            for i, col in ["2EF2A0", "22C7D9", "8B6CFF"] {
                pts := []
                Loop 21 {
                    f := (A_Index - 1) / 20
                    pts.Push(X_(f), Y_(0.14 + i * 0.13 + 0.09 * Sin(f * 5 + t * 0.7 + i * 2) + 0.04 * Sin(f * 11 - t)))
                }
                for n, a in [0x12, 0x18, 0x28]
                    ScLine(gr, ScCol(a, col), h * (0.2 - n * 0.055), pts)
            }
    } else if fx = "synth" {
        if baseOn {
            ScGrad(gr, x, y, w, h * 0.62, "12072B", "5A1A66")
            sun := h * 0.3
            FillEllipse(gr, 0x99FF7A9C, X_(0.72) - sun / 2, Y_(0.62) - sun * 0.8, sun, sun)
            ScGrad(gr, x, Y_(0.62), w, h * 0.38, "1C0A38", "0C0520")
            Loop 13
                ScLine(gr, 0x55FF4FB0, 1, [X_(0.5 + (A_Index - 7) * 0.035), Y_(0.62), X_(0.5 + (A_Index - 7) * 0.2), Y_(1)])
        }
        if animOn
            Loop 9 {
                f := Mod(A_Index / 9 + t * 0.12, 1)
                ScLine(gr, ScCol(Round(30 + 140 * f), "FF4FB0"), 1, [X_(0), Y_(0.62 + 0.38 * f * f), X_(1), Y_(0.62 + 0.38 * f * f)])
            }
    } else if fx = "storm" {
        if baseOn
            ScGrad(gr, x, y, w, h, "1D2638", "0B0F18")
        if animOn {
            Loop 9 {
                i := A_Index
                Loop 5 {
                    cw := w * (0.1 + A_Index * 0.035), ch := h * (0.1 + A_Index * 0.035)
                    FillEllipse(gr, 0x0C7C8AA8, X_(i * 0.125 - 0.12) + 14 * Sin(t * 0.2 + i) - cw / 2, Y_(0.02 + Mod(i, 3) * 0.03) - ch / 2, cw, ch)
                }
            }
            Loop 40 {
                px := X_(Mod(A_Index * 0.618, 1)), py := Y_(Mod(A_Index * 0.377 + t * 0.9, 1))
                ScLine(gr, 0x40A8C0FF, 1, [px, py, px - 3, py + 4 + 8 * k])
            }
            phase := Mod(t, 3.5)
            flash := phase < 0.12 || (phase > 0.2 && phase < 0.3)
            if flash
                ScGrad(gr, x, y, w, h, "3A4870", "141A2A")
            bx := Mod(Floor(t / 3.5) * 0.37, 0.6) + 0.3
            ScLine(gr, flash ? 0xFFE8EEFF : 0x28AABBFF, flash ? 2.5 : 1.5, [X_(bx), Y_(0.04), X_(bx - 0.04), Y_(0.3), X_(bx + 0.01), Y_(0.34), X_(bx - 0.06), Y_(0.62), X_(bx - 0.03), Y_(0.65), X_(bx - 0.09), Y_(0.95)])
        }
    }
    DllCall("gdiplus\GdipResetClip", "ptr", gr)
}
DrawLogo(gr, fx, acc, x, y, s) {
    RR(gr, Argb(acc), x, y, s, s, s * 0.3)
    Txt(gr, "ML", 0xFFFFFFFF, x, y, s, s, s * 0.43, 1, 1)
}

MLIcon() {
    static icons := Map()
    if !icons.Has(cOvBlue) {
        bm := 0, gr := 0, hIcon := 0
        DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", 64, "int", 64, "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
        DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
        DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
        DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 4)
        DrawLogo(gr, "", cOvBlue, 0, 0, 64)
        DllCall("gdiplus\GdipCreateHICONFromBitmap", "ptr", bm, "ptr*", &hIcon)
        DllCall("gdiplus\GdipDeleteGraphics", "ptr", gr)
        DllCall("gdiplus\GdipDisposeImage", "ptr", bm)
        icons[cOvBlue] := hIcon
    }
    return icons[cOvBlue]
}

UpdateTrayIcon() {
    global gdipToken
    if IsSet(gdipToken) && gdipToken
        TraySetIcon("HICON:*" MLIcon(), , true)
}

; ===============================================================
;  Helpers: colors, easing, ini
; ===============================================================

Lerp(c1, c2, t) {
    a := Integer("0x" c1)
    b := Integer("0x" c2)
    r1 := (a >> 16) & 255, g1 := (a >> 8) & 255, b1 := a & 255
    r2 := (b >> 16) & 255, g2 := (b >> 8) & 255, b2 := b & 255
    return Format("{:02X}{:02X}{:02X}", Round(r1 + (r2 - r1) * t), Round(g1 + (g2 - g1) * t), Round(b1 + (b2 - b1) * t))
}

Ease(t) {
    return 1 - (1 - t) ** 3
}

StepVal(cur, target, dt, dur) {
    step := dt / dur
    return cur < target ? Min(target, cur + step) : Max(target, cur - step)
}

SafeWrite(val, sect, key) {
    Loop 5 {
        try {
            IniWrite(val, iniFile, sect, key)
            return
        } catch {
            Sleep 40
        }
    }
}

SetDwmColor(hwnd, attr, hex) {
    c := Integer("0x" hex)
    r := (c >> 16) & 0xFF
    gr := (c >> 8) & 0xFF
    b := c & 0xFF
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", attr, "int*", (b << 16) | (gr << 8) | r, "int", 4)
}

SetBorder(hwnd, hex) {
    SetDwmColor(hwnd, 34, hex)
}

DwmStyle(hwnd) {
    NoAnim(hwnd)
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 20, "int*", themeDark, "int", 4)
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 33, "int*", 2, "int", 4)
    SetDwmColor(hwnd, 34, Lerp(cOvBorder, cOvBg, 0.75))
    SetDwmColor(hwnd, 35, cOvBg)
    SetDwmColor(hwnd, 36, cOvText)
}

RoundWindow(hwnd, borderHex) {
    NoAnim(hwnd)
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 33, "int*", 2, "int", 4)
    SetBorder(hwnd, borderHex)
}

RoundCtl(ctl, r) {
    WinGetPos(, , &w, &h, ctl.Hwnd)
    r := Round(r * dpi)
    rgn := DllCall("CreateRoundRectRgn", "int", 0, "int", 0, "int", w + 1, "int", h + 1, "int", r, "int", r, "ptr")
    DllCall("SetWindowRgn", "ptr", ctl.Hwnd, "ptr", rgn, "int", true)
}

; ===============================================================
;  Settings / binds
; ===============================================================

LoadSettings() {
    global ovEnabled, popups, ovX, ovY, ovScale
    try {
        ovEnabled := IniRead(iniFile, "Overlay", "enabled", "1") = "1"
        popups    := IniRead(iniFile, "Overlay", "popups", "1") = "1"
        ovX := Integer(IniRead(iniFile, "Overlay", "x", Round(24 * dpi)))
        ovY := Integer(IniRead(iniFile, "Overlay", "y", Round(24 * dpi)))
        ovScale := Number(IniRead(iniFile, "Overlay", "scale", "1"))
    } catch {
        ovX := Round(24 * dpi)
        ovY := Round(24 * dpi)
        ovScale := 1.0
    }
    ovScale := Max(0.6, Min(3.0, ovScale))
    ovX := Max(SysGet(76), Min(ovX, SysGet(76) + SysGet(78) - 120))
    ovY := Max(SysGet(77), Min(ovY, SysGet(77) + SysGet(79) - 80))
}

; Saving is delayed a moment so dragging/resizing doesn't hammer the file
SaveSettings(now := false) {
    if now
        DoSaveSettings()
    else
        SetTimer(DoSaveSettings, -500)
}

DoSaveSettings() {
    SafeWrite(ovEnabled ? 1 : 0, "Overlay", "enabled")
    SafeWrite(popups ? 1 : 0, "Overlay", "popups")
    SafeWrite(ovX, "Overlay", "x")
    SafeWrite(ovY, "Overlay", "y")
    SafeWrite(Round(ovScale, 2), "Overlay", "scale")
}

LoadBinds() {
    global binds
    binds := Map()
    sect := ""
    try {
        sect := IniRead(iniFile, "Binds")
    } catch {
        return
    }
    Loop Parse, sect, "`n", "`r" {
        p := InStr(A_LoopField, "=")
        if !p
            continue
        n := SubStr(A_LoopField, 1, p - 1)
        parts := StrSplit(SubStr(A_LoopField, p + 1), "|")
        if parts.Length >= 1 && RegExMatch(parts[1], "[^\s\p{C}\p{Z}]")
            binds[n] := {key: parts[1], mode: (parts.Length >= 2 && parts[2] = "hold") ? "hold" : "toggle"}
    }
}

RegisterBinds() {
    global activeHK
    for hk in activeHK {
        try Hotkey(hk, "Off")
    }
    activeHK := []
    for name, b in binds {
        if b.key = panicKey || !FileExist(macroDir "\" name)
            continue
        base := RegExReplace(b.key, "^[\^!+#]+")
        hk := "$" b.key
        cb := (b.mode = "hold") ? HoldBound.Bind(name, base) : ToggleBound.Bind(name, base)
        try {
            Hotkey(hk, cb, "On")
            activeHK.Push(hk)
        }
    }
}

ToggleBound(name, base, *) {
    SetMacro(name, !running.Has(name))
    KeyWait base
}

HoldBound(name, base, *) {
    if !running.Has(name)
        SetMacro(name, true)
    KeyWait base
    SetMacro(name, false)
}

KeyDisplay(key) {
    out := ""
    while StrLen(key) > 1 && InStr("^!+#", SubStr(key, 1, 1)) {
        c := SubStr(key, 1, 1)
        out .= (c = "^") ? "Ctrl+" : (c = "!") ? "Alt+" : (c = "+") ? "Shift+" : "Win+"
        key := SubStr(key, 2)
    }
    if StrLen(key) = 1
        key := StrUpper(key)
    return out key
}

OvKeyText(name) {
    if !binds.Has(name)
        return ""
    b := binds[name]
    pre := (b.mode = "hold") ? "Hold " : ""
    return pre KeyDisplay(b.key)
}

ListMacros() {
    files := []
    for pattern in ["*.ahk", "*.exe"] {
        Loop Files macroDir "\" pattern
            files.Push(A_LoopFileName)
    }
    return files
}

DisplayName(name) {
    v := IniRead(iniFile, "Names", name, "")
    return v != "" ? v : RegExReplace(name, "i)\.(ahk|exe)$")
}

; ===============================================================
;  Main window
; ===============================================================

Build(fadeIn := false) {
    global banner, bodyBg, bodyBgBmp, bodyBgH, actCtl, updTab, updBtn, updWhat, updateVersion, noMacros, g, rows, hoverMap, curGrp, ctlName, btns, btnMap, hdrCount, tabBar, updStatus, macroPage, mainAlpha, sliderDragging, sliderDragTarget, rowSlideDone
    SoundMenuClose()
    if sliderDragging
        DllCall("ReleaseCapture")
    sliderDragging := false
    sliderDragTarget := ""
    Critical "On"    ; no timers drawing halfway through a swap
    global body
    old := g
    oldBody := IsSet(body) ? body : ""
    pos := ""
    if old && WinGetMinMax("ahk_id " old.Hwnd) != -1 {
        old.GetPos(&px, &py)
        pos := "x" px " y" py
    }
    ; keep the old pictures on screen until the new page covers them
    stale := []
    if banner
        stale.Push(banner.Hwnd)
    if bodyBgBmp {
        stale.Push(bodyBg.Hwnd)
        bodyBgBmp := 0
    }
    for n, r in rows {
        stale.Push(r.ctl.Hwnd)
        if IsObject(r.lay)
            FreeLayer(r.lay)
        if IsObject(r.surf)
            RetireSurf(r.surf)
    }
    rows := Map(), hoverMap := Map(), ctlName := Map(), rowSlideDone := false
    for bo in btns {
        stale.Push(bo.ctl.Hwnd)
        btnMap.Delete(bo.ctl.Hwnd)
        if IsObject(bo.surf)
            RetireSurf(bo.surf)
    }
    btns := [], curGrp := 0, updStatus := ""
    actCtl := "", updWhat := ""

    files := ListMacros()
    noMacros := files.Length = 0
    SW := 124, W := 412, rowH := 52, headH := 54
    ; fit the list on screen: split long lists into pages
    per := Max(5, (Round(A_ScreenHeight / dpi) - 320) // (rowH + 1))
    total := Max(1, Ceil(files.Length / per))
    macroPage := Max(1, Min(macroPage, total))
    shown := []
    Loop Min(per, files.Length - (macroPage - 1) * per)
        shown.Push(files[(macroPage - 1) * per + A_Index])
    bodyH := Max(390, shown.Length * (rowH + 1) + 140)

    if !old {
        sx := IniRead(iniFile, "Window", "x", ""), sy := IniRead(iniFile, "Window", "y", "")
        ; only reuse it if that spot is still on a screen
        if IsInteger(sx) && IsInteger(sy) && sx >= SysGet(76) && sx < SysGet(76) + SysGet(78) - 100
            && sy >= SysGet(77) && sy < SysGet(77) + SysGet(79) - 100
            pos := "x" sx " y" sy
    }
    if old
        frame := old
    else {
        frame := Gui("-MaximizeBox", "Macro Launcher")
        frame.OnEvent("Close", CloseMain)
    }
    frame.BackColor := cOvBg
    frame.Opt((alwaysTop ? "+" : "-") "AlwaysOnTop")
    DwmStyle(frame.Hwnd)
    SetWindowIcon(frame.Hwnd)
    ; everything below is added to the new page
    g := body := Gui("-Caption +Parent" frame.Hwnd)
    g.BackColor := cOvBg
    g.MarginX := 0
    g.MarginY := 0

    ; header, sidebar, divider lines
    banner := g.Add("Text", "x0 y0 w" (SW + W) " h" (headH - 1) " +0xD")
    bodyBgH := bodyH
    bodyBg := g.Add("Text", "x0 y" headH " w" (SW + W) " h" bodyH " +0xD +0x100 +0x04000000")
    hdrCount := ""
    DrawBanner()
    lineCol := Lerp(cOvBorder, cOvBg, 0.62)
    g.Add("Text", "x0 y" (headH - 1) " w" (SW + W) " h1 Background" lineCol)
    g.Add("Text", "x" (SW - 1) " y" headH " w1 h" bodyH " Background" lineCol)
    g.SetFont("s10 norm c" cOvText)
    g.SetFont("s10", "Segoe UI Symbol")
    for i, t in ["Macros", "Activity", "Themes", "Settings", "Sound", "Options", "Updates"] {
        ty0 := headH + 12 + (i - 1) * 44
        on := (StrLower(t) = page)
        g.SetFont("s10 " (on ? "bold" : "norm") " c" cOvText, "Segoe UI Symbol")
        AddBtn(Chr([0x25B6, 0x2630, 0x2726, 0x2699, 0x266A, 0x2731, 0x21BB][i]) "  " t, 12, ty0, SwitchPage.Bind(StrLower(t)), 100, on ? Lerp(cCard, cOvBlue, 0.30) : Lerp(cOvBg, cCard, 0.46), on ? Lerp(cCard, cOvBlue, 0.44) : Lerp(cCard, cOvBlue, 0.16), "", "l", on, "Segoe UI Symbol")
        if t = "Updates" {
            updTab := btns[btns.Length].ctl
            updBtn := btns[btns.Length]
            MarkUpdate()
        }
        if on
            tabBar := {ctl: g.Add("Text", "x8 y" (ty0 + 17) " w3 h0 Background" Lerp(cOvBlue, "FFFFFF", 0.35)), y: ty0, t: 0}
    }

    g.SetFont("s10 norm c" cOvText, "Segoe UI")
    X := SW
    if page = "activity"
        ActivityPage(X, headH)
    else if page = "settings"
        SettingsPage(X, headH)
    else if page = "sound"
        SoundPage(X, headH)
    else if page = "options"
        OptionsPage(X, headH)
    else if page = "updates"
        UpdatesPage(X, headH)
    if page != "macros"
        shown := []

    for idx, name in shown {
        y := headH + 6 + (idx - 1) * (rowH + 1)
        c := g.Add("Text", "x" X " y" y " w" W " h" rowH " +0xD +0x100")
        isOn := running.Has(name)
        rows[name] := {ctl: c, editable: StrLower(SubStr(name, -4)) = ".ahk", bound: binds.Has(name)
            , h: 0, hT: 0, o: isOn ? 1 : 0, oT: isOn ? 1 : 0, txt: "", at: 60 + (idx - 1) * (rowH + 1)
            , surf: 0, lay: 0, laySig: "", drawnAt: 0, popAt: 0}
        RenderRow(name)
        hoverMap[c.Hwnd] := {enter: EnterRow.Bind(name), leave: LeaveRow.Bind(name)}
        ctlName[c.Hwnd] := name
        c.OnEvent("Click", RowClick.Bind(name))
        c.OnEvent("DoubleClick", RowClick.Bind(name))
    }

    if page = "macros" {
        yb := headH + bodyH - 90
        g.SetFont("s10 norm c" cOvText)
        if noMacros {
            AddBtn("Open folder", X + 18, yb + 40, (*) => Run(macroDir), 176, cAccent, cAccentHov, cOnAcc)
            AddBtn("Refresh", X + 204, yb + 40, (*) => Build(), 176)
        } else {
            if total > 1 {
                AddBtn("<", X + 290, yb, PageStep.Bind(-1), 46)
                AddBtn(">", X + 346, yb, PageStep.Bind(1), 46)
            }
            AddBtn("Refresh", X + 18, yb + 40, (*) => Build())
            AddBtn("Open folder", X + 146, yb + 40, (*) => Run(macroDir), 120, cAccent, cAccentHov, cOnAcc)
            AddBtn("Disable all", X + 274, yb + 40, (*) => StopAll())
        }
    }

    g.OnEvent("ContextMenu", MainContext)
    g.OnEvent("DropFiles", DropMacros)
    DllCall("SetWindowPos", "ptr", bodyBg.Hwnd, "ptr", 1, "int", 0, "int", 0
        , "int", 0, "int", 0, "uint", 0x13)
    DrawMainBackdrop()
    g := frame
    size := " w" (SW + W) " h" (headH + bodyH)
    body.Show("NA x0 y0" size)
    ; new page goes on top, paints, then the old one is removed
    DllCall("SetWindowPos", "ptr", body.Hwnd, "ptr", 0, "int", 0, "int", 0, "int", 0, "int", 0, "uint", 0x13)
    DllCall("RedrawWindow", "ptr", body.Hwnd, "ptr", 0, "ptr", 0, "uint", 0x181)
    if !old {
        WinSetTransparent(fadeIn ? 0 : mainAlpha, "ahk_id " g.Hwnd)
        g.Show((startHidden ? "Hide " : "") pos size)
        SetWindowIcon(g.Hwnd)
    } else
        g.Show(pos size)
    if oldBody
        oldBody.Destroy()
    for hwnd in stale
        ReleaseOwnerBitmap(hwnd)
    ; free the old surfaces once the page swap has fully settled
    SetTimer(FlushRetired, -700)
    if fadeIn {
        mf.a := 0
        mf.t := mainAlpha
        mf.active := true
    }
    static ovSig := ""
    sig := cOvBlue themeName
    for n in ListMacros()
        sig .= "|" n DisplayName(n) OvKeyText(n)
    if sig != ovSig {
        ovSig := sig
        BuildOverlay()
    } else
        UpdateOverlay(true)
}

AddBtn(text, x, y, cb, wd := 120, bg0 := "", bg1 := "", txtCol := "", align := "c", bold := false, family := "Segoe UI") {
    bg0 := bg0 = "" ? Lerp(cBtn, cOvBg, 0.04) : bg0
    bg1 := bg1 = "" ? Lerp(cBtnHover, cOvBlue, 0.14) : bg1
    c := g.Add("Text", "x" x " y" y " w" wd " h34 +0xD +0x100", text)
    RoundCtl(c, 10)
    c.OnEvent("Click", cb)
    c.OnEvent("DoubleClick", cb)
    bo := {ctl: c, h: 0, hT: 0, p: 0, pT: 0, c0: bg0, c1: bg1, text: text, tc: txtCol
        , align: align, bold: bold, family: family, w: wd, surf: 0, sig: "", note: false}
    btns.Push(bo)
    btnMap[c.Hwnd] := bo
    RenderBtn(bo)
    hoverMap[c.Hwnd] := {enter: BtnHover.Bind(bo, 1), leave: BtnHover.Bind(bo, 0)}
    return c
}

; scales the next drawing around a point; undo with GdipRestoreGraphics
ScaleAround(gr, cx, cy, k) {
    state := 0
    DllCall("gdiplus\GdipSaveGraphics", "ptr", gr, "uint*", &state)
    DllCall("gdiplus\GdipTranslateWorldTransform", "ptr", gr, "float", cx, "float", cy, "int", 0)
    DllCall("gdiplus\GdipScaleWorldTransform", "ptr", gr, "float", k, "float", k, "int", 0)
    DllCall("gdiplus\GdipTranslateWorldTransform", "ptr", gr, "float", -cx, "float", -cy, "int", 0)
    return state
}

; 0 -> 1 -> 0 over a quarter second for whatever was just clicked
PopAmount(key) {
    if !motion || key != popKey
        return 0
    p := (A_TickCount - popAt) / 260
    return p >= 1 ? 0 : Sin(3.14159 * p)
}

; buttons are drawn from bo.text, so the picture has to be repainted when the label changes
SetBtnText(ctl, text) {
    if btnMap.Has(ctl.Hwnd) {
        bo := btnMap[ctl.Hwnd]
        bo.text := text
        RenderBtn(bo)
    }
}

BtnHover(bo, v, *) {
    bo.hT := v
}

; Paints an owner-drawn button: soft gradient, hairline border, top gloss, hover glow and press feedback
RenderBtn(bo) {
    w := bo.w, h := 34
    if (!IsObject(bo.surf) || bo.surf.pw != Round(w * dpi) || bo.surf.ph != Round(h * dpi))
        bo.surf := NewSurface(w, h)
    sig := bo.c0 "|" bo.c1 "|" bo.tc "|" bo.text "|" bo.family "|" (bo.bold ? 1 : 0) "|" (bo.note ? 1 : 0) "|" bo.align "|" cOvBorder "|" cOvBg "|" cOvBlue "|" cAccent "|" dpi "|" Round(bo.h * 60) "|" Round(bo.p * 40)
    if (sig = bo.sig)
        return
    bo.sig := sig
    gr := bo.surf.gr
    ; corners are pre-filled with the panel tone, so the rounded region never shows black fringes
    DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", Argb(Lerp(cOvBg, cCard, 0.22)))
    eh := Ease(bo.h), pr := Ease(bo.p)
    state := ScaleAround(gr, w / 2, h / 2, 1 - 0.07 * pr)
    accent := (bo.c0 = cAccent)
    ; hover lifts the fill towards its highlight colour, pressing pushes it back down
    if accent {
        top := Lerp(bo.c0, "FFFFFF", 0.10 + 0.12 * eh)
        bot := Lerp(bo.c0, bo.c1, 0.32 + 0.26 * eh)
    } else {
        top := Lerp(bo.c0, bo.c1, 0.20 + 0.66 * eh)
        bot := Lerp(bo.c0, bo.c1, 0.02 + 0.44 * eh)
    }
    if pr > 0 {
        top := Lerp(top, "000000", 0.16 * pr)
        bot := Lerp(bot, "000000", 0.16 * pr)
    }
    ; hairline border, tinted with the accent on hover
    ; flat by default - a faint accent edge only fades in on hover
    if eh > 0.01
        RR(gr, accent ? ScCol(Round(0x2C * eh), "FFFFFF") : ScCol(Round(0x46 * eh), Lerp(cOvBg, cOvBlue, 0.55)), 1, 1, w - 2, h - 2, 4.6)
    ; fill (full bleed, so the rounded window region never shows black fringes)
    RRGrad(gr, ScCol(0xFF, top), ScCol(0xFF, bot), 0, 0, w, h, 5.5)

    ; soft gloss along the top edge
    RR(gr, ScCol(Round((accent ? 0x2C : 0x00) + 0x12 * eh), "FFFFFF"), 10, 2.2, w - 20, 1.1, 0.55)
    ; update badge dot
    if bo.note {
        FillEllipse(gr, ScCol(0x44, accent ? "FFFFFF" : cOvBlue), w - 17, h / 2 - 5, 10, 10)
        FillEllipse(gr, Argb(accent ? "FFFFFF" : cOvBlue), w - 14.5, h / 2 - 2.5, 5, 5)
    }
    ; label (nudges down a little while pressed)
    dy := pr * 1.1
    tcol := accent ? "FFFFFF" : (bo.tc != "" ? bo.tc : cOvText)
    tcol := Lerp(tcol, "FFFFFF", eh * 0.22)
    if (bo.align = "l")
        Txt(gr, bo.text, Argb(tcol), 17, dy + 0.5, w - 22, h, 12.5, 0, bo.bold ? 1 : 0, false, bo.family)
    else
        Txt(gr, bo.text, Argb(tcol), 0, dy + 0.5, w, h, 12.5, 1, bo.bold ? 1 : 0, false, bo.family)
    DllCall("gdiplus\GdipRestoreGraphics", "ptr", gr, "uint", state)
    ShowSurface(bo.ctl.Hwnd, bo.surf)
}
SwitchPage(p, *) {
    global page, pageAt
    if p != page {
        page := p
        pageAt := A_TickCount
        Build()
    }
}

SafeInt(value, fallback) {
    return IsNumber(value) ? Integer(value) : fallback
}

TrayOverlay(*) {
    global ovEnabled := !ovEnabled
    SaveSettings()
    UpdateOverlay()
    ShowToast("Overlay " (ovEnabled ? "on" : "off"), "Macro Launcher", ovEnabled ? cOvBlue : cGray)
    ; keep the Settings button label right if that page is on screen
    if page = "settings" && DllCall("IsWindowVisible", "ptr", g.Hwnd) && WinGetMinMax("ahk_id " g.Hwnd) != -1
        Build()
}

ResetOverlayPos(*) {
    global ovX := Round(24 * dpi), ovY := Round(24 * dpi)
    try ov.Move(ovX, ovY)
    SaveSettings()
}

; mouse wheel flips through long macro lists
OnWheel(wParam, lParam, msg, hwnd) {
    if page != "macros" || !g || !WinActive("ahk_id " g.Hwnd)
        return
    per := Max(5, (Round(A_ScreenHeight / dpi) - 320) // 53)
    total := Max(1, Ceil(ListMacros().Length / per))
    next := Max(1, Min(total, macroPage + (((wParam >> 16) & 0x8000) ? 1 : -1)))
    if next != macroPage
        PageStep(next - macroPage)
}

; drag .ahk / .exe files onto the window to add them (copies only, never overwrites or runs)
DropMacros(gObj, ctrl, files, *) {
    added := 0, skipped := 0
    for f in files {
        SplitPath f, &fname, , &ext
        if (ext = "ahk" || ext = "exe") && !FileExist(macroDir "\" fname) {
            try {
                FileCopy f, macroDir "\" fname
                added++
                continue
            }
        }
        skipped++
    }
    ShowToast(added " macro(s) added", skipped ? skipped " skipped (exists or wrong type)" : "Macro Launcher", added ? cOvBlue : cGray)
    if added {
        RegisterBinds()
        Build()
    }
}

; picks up files added or removed in the macros folder while the window is in use
WatchMacros() {
    static last := ""
    now := "|"
    for n in ListMacros()
        now .= n "|"
    if now = last
        return
    if last = "" {
        last := now
        return
    }
    ; wait until it is safe: window in front, no dialog, drag or key capture going on
    if !g || !WinActive("ahk_id " g.Hwnd) || modalOpen || sliderDragging || panicBusy || moving
        return
    last := now
    for name in running.Clone() {
        if !FileExist(macroDir "\" name)
            SetMacro(name, false, false)
    }
    RegisterBinds()
    Build()
}

PageStep(d, *) {
    global macroPage
    macroPage += d
    Build()
}

SettingsPage(X, top) {
    AddBtn("Accent: " (accentMode = "custom" ? "mine" : "theme"), X + 276, top + 46, ToggleAccentMode)
    g.SetFont("s10 norm c" cOvText)
    AddBtn("Overlay: " (ovEnabled ? "ON" : "OFF"), X + 20, top + 142, ToggleOverlay)
    AddBtn("Popups: " (popups ? "ON" : "OFF"), X + 148, top + 142, TogglePopups)
    global moveBtn := AddBtn(editMode ? "Done moving" : "Move / resize", X + 276, top + 142, (*) => (editMode ? ExitEdit() : EnterEdit()))
    g.SetFont("s10 norm c" cOvText)
    AddBtn(panicKey = "" ? "Click to set" : KeyDisplay(panicKey), X + 20, top + 232, CapturePanic, 236, cCard, cCardHover)
    AddBtn("Clear", X + 276, top + 232, (*) => (SavePanic(""), Build()))
    g.SetFont("s10 norm c" cOvText)
    AddBtn("Background motion: " (motion ? "ON" : "OFF"), X + 20, top + 282, ToggleMotion, 360)
}

ApplyAccent(hex) {
    global cOvBlue, cAccent, cAccentHov
    if !RegExMatch(hex, "i)^[0-9A-F]{6}$")
        hex := "1E88D4"
    cOvBlue := hex, cAccent := hex
    UpdateTrayIcon()
    cAccentHov := Lerp(hex, "FFFFFF", 0.2)
}

SetAccent(hex, *) {
    global popKey := hex, popAt := A_TickCount
    global accentMode := "custom"
    SafeWrite(accentMode, "Theme", "accentMode")
    ApplyAccent(hex)
    SafeWrite(hex, "Theme", "accent")
    BuildToast()
    Build()
    ShowToast("Theme updated", "Macro Launcher", cOvBlue)
}

; ===============================================================
;  Updates (from GitHub)
; ===============================================================

LocalVersion() {
    try return Trim(FileRead(A_ScriptDir "\version.txt"), " `r`n")
    return ""
}

UpdatesPage(X, top) {
    global updStatus, updWhat, updateVersion, btns
    ver := LocalVersion()
    updateVersion := ver = "" ? "unknown" : SubStr(ver, 1, 7)
    updStatus := "Gets the latest version from GitHub. Your hotkeys and settings are kept."
    updWhat := WhatsNew()
    g.SetFont("s10 norm c" cOnAcc)
    AddBtn("Update", X + 20, top + 146, DoUpdate, 140, cAccent, cAccentHov)
    RoundCtl(btns[btns.Length].ctl, 20)
}

SetStatus(msg) {
    global updStatus, page, bodyBg
    updStatus := msg
    if page = "updates" && bodyBg
        DrawMainBackdrop()
}

DoUpdate(*) {
    static busy := false
    if busy
        return
    if DirExist(A_ScriptDir "\.git") {
        SetStatus("This is your Git folder. Use Pull in GitHub Desktop instead.")
        return
    }
    busy := true
    try {
        SetStatus("Checking...")
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.SetTimeouts(5000, 5000, 5000, 10000)
        req.Open("GET", "https://api.github.com/repos/" UPDATE_OWNER "/" UPDATE_REPO "/commits/" UPDATE_BRANCH, false)
        req.SetRequestHeader("Accept", "application/vnd.github.sha")
        req.SetRequestHeader("User-Agent", UPDATE_REPO)
        req.Send()
        if req.Status != 200
            throw Error("GitHub returned status " req.Status)
        sha := Trim(req.ResponseText, " `r`n")
        if sha = LocalVersion() {
            SetStatus("You're up to date.")
        } else if MsgBox("Update available. Install it now? Running macros will stop.", "Updater", "YesNo") = "Yes" {
            SetStatus("Downloading...")
            tmp := A_Temp "\" UPDATE_REPO "-update"
            if DirExist(tmp)
                DirDelete(tmp, true)
            DirCreate(tmp)
            zip := tmp "\update.zip"
            Download("https://github.com/" UPDATE_OWNER "/" UPDATE_REPO "/archive/" sha ".zip", zip)
            if RunWait('"' A_WinDir '\System32\tar.exe" -xf "' zip '" -C "' tmp '"', , "Hide")
                throw Error("Could not unzip the download")
            src := tmp "\" UPDATE_REPO "-" sha
            if !FileExist(src "\MacroLauncher.ahk")
                throw Error("MacroLauncher.ahk is not on GitHub yet")
            StopAll()
            ; never overwrite the user's own macros or settings, only add new ones
            if DirExist(src "\macros") {
                Loop Files src "\macros\*", "F" {
                    if !FileExist(macroDir "\" A_LoopFileName)
                        FileCopy(A_LoopFileFullPath, macroDir "\" A_LoopFileName)
                }
                DirDelete(src "\macros", true)
            }
            try FileDelete(src "\launcher.ini")
            DirCopy(src, A_ScriptDir, true)
            try FileDelete(A_ScriptDir "\version.txt")
            FileAppend(sha, A_ScriptDir "\version.txt")
            Reload()
        } else {
            SetStatus("Update skipped.")
        }
    } catch as e {
        SetStatus("Update failed: " e.Message)
    }
    busy := false
}

CloseMain(*) {
    global mainAlpha
    if closeTray {
        g.Hide()
        ShowToast("Still running", "Open it from the tray icon", cOvBlue)
        return 1
    }
    if mf.closing
        return 1
    mf.closing := true
    try WinSetTransparent(mainAlpha, "ahk_id " g.Hwnd)
    mf.a := mainAlpha
    mf.t := 0
    mf.active := true
    return 1
}

MainContext(gObj, ctrl, item, isRight, x, y) {
    if IsObject(ctrl) && ctlName.Has(ctrl.Hwnd)
        BindDialog(ctlName[ctrl.Hwnd])
}

ToggleOverlay(ctl, *) {
    global ovEnabled
    ovEnabled := !ovEnabled
    SetBtnText(ctl, "Overlay: " (ovEnabled ? "ON" : "OFF"))
    SaveSettings()
    UpdateOverlay()
}

TogglePopups(ctl, *) {
    global popups
    popups := !popups
    SetBtnText(ctl, "Popups: " (popups ? "ON" : "OFF"))
    SaveSettings()
}

; ===============================================================
;  Row rendering / hover / animation
; ===============================================================

RenderRow(name) {
    global bodyBgH
    if !rows.Has(name)
        return
    r := rows[name]
    pw := 412, ph := 52
    if (!IsObject(r.surf) || r.surf.pw != Round(pw * dpi) || r.surf.ph != Round(ph * dpi))
        r.surf := NewSurface(pw, ph)
    surf := r.surf
    gr := surf.gr
    ; the scenery sliver behind the card comes from the static page backdrop, aligned with the row
    scr := BackdropScrim(536, bodyBgH)
    sx := Round(124 * dpi), sy := Round(r.at * dpi)
    SurfCopy(surf, 0, 0, Min(surf.pw, scr.pw - sx), Min(surf.ph, scr.ph - sy), scr, sx, sy)
    ; the card, texts and switches only change with the row state, so they live in their own layer
    sig := r.h "|" r.o "|" r.txt "|" r.bound "|" r.editable "|" cOvBlue "|" themeName "|" running.Has(name) "|" DisplayName(name) "|" (r.bound ? KeyDisplay(binds[name].key) : "")
    if (sig != r.laySig) {
        if (!IsObject(r.lay) || r.lay.w != pw || r.lay.h != ph) {
            if IsObject(r.lay)
                FreeLayer(r.lay)
            r.lay := NewLayer(pw, ph)
        } else
            ClearLayer(r.lay)
        lg := r.lay.gr
        eh := Ease(r.h), eo := Ease(r.o), top := 4 - eh * 1.5
        ; soft shadow under the card
        RR(lg, 0x0E000000, 13, top + 2, 386, 42, 12)
        RR(lg, 0x12000000, 12, top + 3, 388, 42, 12)
        RR(lg, 0x16000000, 12, top + 4, 388, 43, 12)
        ; border: neutral at rest, accent-tinted on hover / while running
        edgeMix := Max(eh * 0.75, eo * 0.50)
        RR(lg, Argb(Lerp(Lerp(cOvBorder, cOvBg, 0.62), cOvBlue, edgeMix)), 12, top, 388, 44, 12)
        ; card with a subtle gradient and an accent wash while running
        cardTop := Lerp(Lerp(Lerp(cRowCard, cOvBg, 0.16), cRowCardHov, eh * 0.9), cOvBlue, eo * 0.14)
        cardBot := Lerp(cardTop, cOvBg, 0.20 + eh * 0.04)
        RRGrad(lg, ScCol(0xF2, cardTop), ScCol(0xEE, cardBot), 13, top + 1, 386, 42, 11)
        ; hairline highlight along the top edge
        RR(lg, ScCol(Round(0x0C + 0x10 * eh), "FFFFFF"), 25, top + 2, 362, 1, 0.5)
        ; running accent tick on the left edge
        if eo > 0.01
            RR(lg, ScCol(Round(0xE0 * eo), cOvBlue), 16, top + 13, 3, 18, 1.5)
        ; status dot
        if eo > 0.01
            FillEllipse(lg, ScCol(Round(0x38 * eo), cOvBlue), 23, top + 15.5, 13, 13)
        FillEllipse(lg, Argb(Lerp(cDotOff, cOvBlue, eo)), 26, top + 18.5, 7, 7)
        ; name
        Txt(lg, DisplayName(name), Argb(Lerp(Lerp(cOvMuted, cOvText, eh * 0.6), cOvText, eo)), 42, top, 130, 45, 14, 0, eo > 0.5)
        if running.Has(name)
            Txt(lg, Elapsed(name), Argb(cOvMuted), 172, top, 46, 45, 11, 2)
        ; hover actions: rename and edit
        actCol := Lerp(cardTop, eo > 0.5 ? cOvText : cOvMuted, 0.42 + eh * 0.5)
        Txt(lg, Chr(0x270E), Argb(actCol), 220, top, 24, 45, 14, 1)
        if r.editable
            Txt(lg, "</>", Argb(actCol), 244, top, 28, 45, 11, 1)
        ; hotkey pill
        pillEdge := Lerp(Lerp(cOvBorder, cOvBg, 0.30), cOvBlue, (r.bound ? 0.55 : 0.10) + eh * 0.22)
        pillFill := r.bound ? Lerp(cardBot, cOvBlue, 0.20 + eh * 0.08) : Lerp(cardBot, cOvBg, 0.25)
        RR(lg, Argb(pillEdge), 276, top + 10, 60, 24, 8)
        RR(lg, ScCol(0xF0, pillFill), 277, top + 11, 58, 22, 7)
        Txt(lg, r.bound ? KeyDisplay(binds[name].key) : "+ key", Argb(r.bound ? cOvText : cOvMuted), 276, top + 10, 60, 24, 11, 1)
        ; switch
        if eo > 0.02
            FillEllipse(lg, ScCol(Round(0x30 * eo), cOvBlue), 342, top + 7, 50, 30)
        RR(lg, Argb(Lerp(Lerp(cOvBorder, cOvBg, 0.45), cOvBlue, eo * 0.6)), 346, top + 11, 42, 23, 11.5)
        RRGrad(lg, Argb(Lerp(cDotOff, cOvBlue, eo)), Argb(Lerp(Lerp(cOvBg, cOvBorder, 0.3), Lerp(cOvBlue, cOvBg, 0.22), eo)), 347, top + 12, 40, 21, 10.5)
        kx := 349 + 20 * eo
        FillEllipse(lg, 0x4A000000, kx, top + 15.5, 16, 16)
        FillEllipse(lg, 0xFFFFFFFF, kx, top + 14, 16, 16)
        r.laySig := sig
    }
    ; rows slide in one after another when the tab opens
    slide := Round((1 - Ease(PageProgress((r.at - 60) * 0.8))) * 420)
    squish := r.popAt ? Sin(3.14159 * Min(1, (A_TickCount - r.popAt) / 260)) : 0
    DllCall("gdiplus\GdipDrawImageRect", "ptr", gr, "ptr", r.lay.bm, "float", slide + 7 * squish, "float", 1.2 * squish, "float", pw - 14 * squish, "float", ph - 2.4 * squish)
    ShowSurface(r.ctl.Hwnd, surf)
}
Argb(hex) {
    return Integer("0xFF" hex)
}

RR(gr, col, x, y, w, h, rad) {
    path := 0, d := rad * 2
    DllCall("gdiplus\GdipCreatePath", "int", 0, "ptr*", &path)
    for a in [[x, y, 180], [x + w - d, y, 270], [x + w - d, y + h - d, 0], [x, y + h - d, 90]]
        DllCall("gdiplus\GdipAddPathArc", "ptr", path, "float", a[1], "float", a[2], "float", d, "float", d, "float", a[3], "float", 90)
    DllCall("gdiplus\GdipClosePathFigure", "ptr", path)
    DllCall("gdiplus\GdipFillPath", "ptr", gr, "ptr", SolidBrush(col), "ptr", path)
    DllCall("gdiplus\GdipDeletePath", "ptr", path)
}

FillEllipse(gr, col, x, y, w, h) {
    DllCall("gdiplus\GdipFillEllipse", "ptr", gr, "ptr", SolidBrush(col)
        , "float", x, "float", y, "float", w, "float", h)
}

SectionPanel(gr, x, y, w, h) {
    RR(gr, 0x12000000, x, y + 4, w, h, 15)
    RRGrad(gr, ScCol(0xEC, Lerp(cCard, cOvBg, 0.14)), ScCol(0xDC, Lerp(cCard, cOvBg, 0.34)), x, y, w, h, 14)
    RR(gr, 0x08FFFFFF, x + 16, y + 1, w - 32, 1, 0.5)
}

DrawCheck(gr, x, y) {
    pen := 0
    points := Buffer(24, 0)
    NumPut("float", x - 5, "float", y, "float", x - 1, "float", y + 4
        , "float", x + 6, "float", y - 5, points)
    DllCall("gdiplus\GdipCreatePen1", "uint", Argb("FFFFFF"), "float", 2.2
        , "int", 2, "ptr*", &pen)
    DllCall("gdiplus\GdipSetPenLineJoin", "ptr", pen, "int", 2)
    DllCall("gdiplus\GdipDrawLines", "ptr", gr, "ptr", pen, "ptr", points, "int", 3)
    DllCall("gdiplus\GdipDeletePen", "ptr", pen)
}

Txt(gr, text, col, x, y, w, h, size, align := 0, fontStyle := 0, wrap := false, family := "Segoe UI") {
    static fams := Map(), fonts := Map(), fmts := Map(), rc := Buffer(16, 0)
    if !fams.Has(family) {
        fam := 0
        DllCall("gdiplus\GdipCreateFontFamilyFromName", "wstr", family, "ptr", 0, "ptr*", &fam)
        fams[family] := fam
    }
    id := family "|" Round(size, 2) "|" fontStyle
    if !fonts.Has(id) {
        font := 0
        DllCall("gdiplus\GdipCreateFont", "ptr", fams[family], "float", size, "int", fontStyle, "int", 2, "ptr*", &font)
        fonts[id] := font
    }
    fid := align "|" (wrap ? 1 : 0)
    if !fmts.Has(fid) {
        fmt := 0
        DllCall("gdiplus\GdipCreateStringFormat", "int", wrap ? 0 : 0x1000, "int", 0, "ptr*", &fmt)
        DllCall("gdiplus\GdipSetStringFormatAlign", "ptr", fmt, "int", align)
        DllCall("gdiplus\GdipSetStringFormatLineAlign", "ptr", fmt, "int", 1)
        DllCall("gdiplus\GdipSetStringFormatTrimming", "ptr", fmt, "int", 3)
        fmts[fid] := fmt
    }
    NumPut("float", x, "float", y, "float", w, "float", h, rc)
    DllCall("gdiplus\GdipDrawString", "ptr", gr, "wstr", text, "int", -1, "ptr", fonts[id], "ptr", rc, "ptr", fmts[fid], "ptr", SolidBrush(col))
}
RowClick(name, ctl, *) {
    MouseGetPos(&mx)
    WinGetPos(&cx, , , , ctl.Hwnd)
    x := (mx - cx) / dpi
    if x >= 220 && x < 244
        Rename(name)
    else if x >= 244 && x < 272 && rows[name].editable
        OpenEditor(name)
    else if x >= 272 && x < 340
        BindDialog(name)
    else
        Toggle(name)
}

ApplyRow(name) {
    if rows.Has(name)
        rows[name].oT := running.Has(name) ? 1 : 0, rows[name].popAt := motion ? A_TickCount : 0
}

EnterRow(name, *) {
    if rows.Has(name)
        rows[name].hT := 1
}

LeaveRow(name, *) {
    if rows.Has(name)
        rows[name].hT := 0
}

BtnColor(ctl, color, *) {
    try {
        ctl.Opt("+Background" color)
        ctl.Redraw()
    }
}

CheckHover() {
    global curGrp, themeHover, page, bodyBg, moving
    if !g || moving
        return
    hwnd := 0
    try MouseGetPos(, , , &hwnd, 2)
    grp := hoverMap.Get(hwnd, 0)
    if !grp
        grp := extraHover.Get(hwnd, 0)
    if (grp ? ObjPtr(grp) : 0) != (curGrp ? ObjPtr(curGrp) : 0) {
        if curGrp
            curGrp.leave.Call()
        if grp
            grp.enter.Call()
        curGrp := grp
    }
    ; highlight the theme card under the cursor
    if (page = "themes" && bodyBg) {
        h := ""
        MouseGetPos(&mx, &my)
        WinGetPos(&bx, &by, , , "ahk_id " bodyBg.Hwnd)
        x := (mx - bx) / dpi, y := (my - by) / dpi
        for i, tm in ThemeList() {
            ThemeCardPos(i, &x0, &y0)
            if (x >= x0 && x <= x0 + 120 && y >= y0 && y <= y0 + 66) {
                h := tm.name
                break
            }
        }
        if h != themeHover {
            themeHover := h
            try DrawMainBackdrop()
        }
    }
}

; One timer drives every animation (hover, switches, fades, slides)
Tick() {
    global lastTick, motion
    Critical "On"
    now := A_TickCount
    dt := lastTick ? Min(now - lastTick, 60) : 16
    lastTick := now

    for name, r in rows {
        ch := false
        if (r.h != r.hT) {
            r.h := StepVal(r.h, r.hT, dt, 120)
            ch := true
        }
        if (r.o != r.oT) {
            r.o := StepVal(r.o, r.oT, dt, 180)
            ch := true
        }
        ; values step every tick, but the card is only repainted when it can be seen
        settled := (r.h = r.hT && r.o = r.oT)
        if r.popAt {
            if now - r.popAt >= 260
                r.popAt := 0
            ch := true, settled := true
        }
        if (ch && (settled || now - r.drawnAt >= 25)) {
            r.drawnAt := now
            RenderRow(name)
        }
    }

    for bo in btns {
        ch := false
        if (bo.h != bo.hT) {
            bo.h := StepVal(bo.h, bo.hT, dt, 120)
            ch := true
        }
        if (bo.p != bo.pT) {
            bo.p := StepVal(bo.p, bo.pT, dt, 70)
            ch := true
        }
        if ch
            RenderBtn(bo)
    }

    ; accent bar grows in beside the open tab
    if tabBar && tabBar.t < 1 {
        tabBar.t := StepVal(tabBar.t, 1, dt, 220)
        bh := Round(18 * Ease(tabBar.t))
        try tabBar.ctl.Move(, tabBar.y + 17 - bh // 2, , bh)
    }

    for key, item in fadeItems {
        if (item.alpha != item.target) {
            stepA := dt / 200 * 255
            item.alpha := (item.alpha < item.target) ? Min(item.target, item.alpha + stepA) : Max(item.target, item.alpha - stepA)
            try {
                WinSetTransparent(Round(item.alpha), "ahk_id " item.gui.Hwnd)
                if (item.alpha = 0 && item.shown) {
                    item.gui.Hide()
                    item.shown := false
                }
            }
        }
        if (item.off != item.offT) {
            item.off += (item.offT - item.off) * Min(1, dt / 70)
            if (Abs(item.offT - item.off) < 0.5)
                item.off := item.offT
            if item.shown {
                try item.gui.Move(item.baseX + Round(item.off))
            }
        }
    }

    if mf.active {
        step := dt / 220 * 255
        mf.a := (mf.a < mf.t) ? Min(mf.t, mf.a + step) : Max(mf.t, mf.a - step)
        try WinSetTransparent(Round(mf.a), "ahk_id " g.Hwnd)
        if (mf.a = mf.t) {
            mf.active := false
            if mf.closing {
                ExitApp()
            } else if (mf.t = 255) {
                try WinSetTransparent("Off", "ahk_id " g.Hwnd)
            }
        }
    }

    ToastTick(now, dt)
    if motion
        AnimTick(now)
}

; ===============================================================
;  Fade engine (overlay + popup)
; ===============================================================

SetFade(item, target, instant := false) {
    item.target := target
    hw := "ahk_id " item.gui.Hwnd
    if (target > 0) {
        item.offT := 0
        if !item.shown {
            item.alpha := instant ? target : 0
            item.off := item.startOff
            WinSetTransparent(Round(item.alpha), hw)
            item.show.Call()
            item.shown := true
        } else if instant {
            item.alpha := target
            WinSetTransparent(target, hw)
        }
    } else {
        item.offT := item.startOff
        if (instant && item.shown) {
            item.alpha := 0
            item.gui.Hide()
            item.shown := false
        }
    }
}

; ===============================================================
;  Popup (top right)
; ===============================================================

; Drawing surface in unscaled units, turned into a bitmap by CanvasBitmap
NewCanvas(w, h, &bm, &gr) {
    bm := 0, gr := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", Round(w * dpi), "int", Round(h * dpi), "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
    DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
    DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
    DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", Argb(cOvBg))
    DllCall("gdiplus\GdipScaleWorldTransform", "ptr", gr, "float", dpi, "float", dpi, "int", 0)
}

CanvasBitmap(bm, gr) {
    hb := 0
    DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "ptr", bm, "ptr*", &hb, "uint", Argb(cOvBg))
    DllCall("gdiplus\GdipDeleteGraphics", "ptr", gr)
    DllCall("gdiplus\GdipDisposeImage", "ptr", bm)
    return hb
}

; Themed strip across the top of the small windows
DialogHeader(win, w, title, sub) {
    NewCanvas(w, 58, &bm, &gr)
    DrawScene(gr, themeFx, 0, 0, w, 58, cOvBlue)
    DrawLogo(gr, themeFx, cOvBlue, 20, 14, 30)
    Txt(gr, title, Argb(cOvText), 60, 8, w - 72, 24, 15, 0, 1)
    Txt(gr, sub, Argb(cOvMuted), 60, 31, w - 72, 20, 11.5)
    win.Add("Picture", "x0 y0 w" w " h58", "HBITMAP:" CanvasBitmap(bm, gr))
}

BuildToast() {
    global toasts
    list := toasts
    toasts := []    ; empty first: a timer can never hand us a toast twice
    for t in list
        DestroyToast(t)
}

ShowToast(title, sub, accent) {
    w := Round(300 * dpi), h := Round(64 * dpi), barH := Round(3 * dpi)
    t := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000000 +E0x80000 +E0x20")
    t.BackColor := cRowCard
    t.MarginX := 0, t.MarginY := 0
    picture := t.Add("Text", "x0 y0 w" w " h" (h - barH) " +0xD +0x100")
    bar := t.Add("Text", "x0 y" (h - barH) " w" w " h" barH " Background" accent)
    RoundWindow(t.Hwnd, Lerp(cOvBorder, cOvBg, 0.35))
    style := DllCall("GetClassLongPtr", "ptr", t.Hwnd, "int", -26, "ptr")
    DllCall("SetClassLongPtr", "ptr", t.Hwnd, "int", -26, "ptr", style | 0x20000)
    y := ToastY(toasts.Length + 1, h)
    WinSetTransparent(0, t.Hwnd)
    t.Show("NoActivate x" A_ScreenWidth " y" y " w" w " h" h)
    toast := {gui: t, picture: picture, bar: bar, w: w, h: h, y: y
        , title: title, sub: sub, accent: accent, born: A_TickCount, frameAt: 0, p: 0, surf: 0, text: 0, textSig: "", destroyed: false
        , lx: -1, ly: -1, la: -1, lw: -1}
    toasts.Push(toast)
    RenderToast(toast)
    if toasts.Length > 5
        DestroyToast(toasts.RemoveAt(1))
}

; Static part of a toast (scene artwork, frame, icon, texts) - cached per look and content
; Backdrop of a popup (frame + static scenery), cached per look
ToastScene() {
    static s := 0, sig := ""
    k := themeFx "|" cOvBlue "|" cOvBg "|" cRowCard "|" dpi
    if (sig = k && IsObject(s))
        return s
    if IsObject(s)
        FreeSurface(s)
    s := NewSurface(300, 61)
    gr := s.gr
    DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", Argb(cRowCard))
    DrawScene(gr, themeFx, 0, 0, 300, 61, cOvBlue, 0, "base")
    RR(gr, ScCol(0x48, cRowCard), 0, 0, 300, 61, 1)
    DllCall("gdiplus\GdipFlush", "ptr", gr, "int", 1)
    sig := k
    return s
}

; Icon and labels of a popup, drawn over the moving scenery so they never get covered
ToastText(t) {
    k := t.accent "|" t.title "|" t.sub "|" cOvText "|" cOvMuted "|" dpi
    if (t.textSig = k)
        return t.text
    FreeSurf(t.text)
    s := NewSurface(300, 61)
    gr := s.gr
    DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", 0)
    size := 38
    RR(gr, Argb(t.accent), 31 - size / 2, 31 - size / 2, size, size, size * 0.29)
    if t.accent = cGray
        RR(gr, 0xFFFFFFFF, 25, 25, 12, 12, 2)
    else
        DrawCheck(gr, 31, 31)
    Txt(gr, t.title, Argb(cOvText), 60, 7, 232, 26, 14.5, 0, 1)
    Txt(gr, t.sub, Argb(cOvMuted), 60, 32, 232, 22, 12)
    DllCall("gdiplus\GdipFlush", "ptr", gr, "int", 1)
    t.text := s, t.textSig := k
    return s
}

; Moving scenery for the toast strips, drawn once per frame and shared by every toast
ToastAnimLayer() {
    static s := 0, sig := ""
    ; popups only live a couple of seconds, so their scenery runs at a faster clock
    tt := motionTime * 2.4
    k := themeFx "|" cOvBlue "|" dpi "|" Format("{:.3f}", tt)
    if (sig = k && IsObject(s))
        return s
    if !IsObject(s)
        s := NewSurface(300, 61)
    DllCall("gdiplus\GdipGraphicsClear", "ptr", s.gr, "uint", 0)
    DrawScene(s.gr, themeFx, 0, 0, 300, 61, cOvBlue, tt, "anim")
    DllCall("gdiplus\GdipFlush", "ptr", s.gr, "int", 1)
    sig := k
    return s
}

; One frame of a toast: cached static strip + moving scenery + arrival sweep
RenderToast(t) {
    if (!IsObject(t.surf) || t.surf.pw != Round(300 * dpi) || t.surf.ph != Round(61 * dpi)) {
        FreeSurf(t.surf)
        t.surf := NewSurface(300, 61)
    }
    SurfCopy(t.surf, 0, 0, t.surf.pw, t.surf.ph, ToastScene(), 0, 0)
    g2 := t.surf.gr
    al := ToastAnimLayer()
    DllCall("gdiplus\GdipDrawImageRect", "ptr", g2, "ptr", al.bm, "float", 0, "float", 0, "float", 300, "float", 61)
    tx := ToastText(t)
    DllCall("gdiplus\GdipDrawImageRect", "ptr", g2, "ptr", tx.bm, "float", 0, "float", 0, "float", 300, "float", 61)
    age := A_TickCount - t.born
    if (motion && age < 700) {    ; light sweep as it arrives
        sx := -60 + age / 700 * 420
        ScPoly(g2, 0x22FFFFFF, [sx, 0, sx + 34, 0, sx + 4, 61, sx - 30, 61])
    }
    ShowSurface(t.picture.Hwnd, t.surf)
}

DestroyToast(t) {
    global mainBitmaps
    if (!IsObject(t) || t.destroyed)
        return
    t.destroyed := true
    try mainBitmaps.Delete(t.picture.Hwnd)
    try t.gui.Destroy()
    try FreeSurf(t.text)
    try FreeSurf(t.surf)
    t.surf := 0
}

EaseBack(p) {    ; small overshoot, then settle
    p -= 1
    return 1 + p * p * (2.7 * p + 1.7)
}

PageProgress(delay := 0) {
    return (!motion || !pageAt) ? 1 : Max(0, Min(1, (A_TickCount - pageAt - delay) / 260))
}

ToastY(i, h) {
    step := (i - 1) * (h + Round(10 * dpi))
    return toastBottom ? A_ScreenHeight - h - Round(64 * dpi) - step : Round(24 * dpi) + step
}

ShowMain(*) {
    g.Show()
    WinActivate "ahk_id " g.Hwnd
}

OptionsPage(X, top) {
    g.SetFont("s10 norm c" cOvText, "Segoe UI")
    AddBtn("Close button:  " (closeTray ? "hides to tray" : "quits"), X + 20, top + 42, CycleOption.Bind("closeTray"), 360)
    AddBtn("Popup corner:  " (toastBottom ? "bottom right" : "top right"), X + 20, top + 88, CycleOption.Bind("toastBottom"), 360)
    AddBtn("Animation: " (lowPower ? "low power" : "smooth"), X + 20, top + 222, CycleOption.Bind("lowPower"), 176)
    AddBtn("Springy drag: " (wobbly ? "on" : "off"), X + 204, top + 222, CycleOption.Bind("wobbly"), 176)
    AddBtn("Windows start: " (FileExist(StartupLink()) ? "on" : "off"), X + 20, top + 268, CycleOption.Bind("autoStart"), 176)
    AddBtn("On top: " (alwaysTop ? "on" : "off"), X + 204, top + 268, CycleOption.Bind("alwaysTop"), 176)
    AddBtn("Open hidden in tray:  " (startHidden ? "on" : "off"), X + 20, top + 314, CycleOption.Bind("startHidden"), 360)
}

StartupLink() {
    return A_Startup "\MacroLauncher.lnk"
}

CycleOption(which, *) {
    global closeTray, toastBottom, lowPower, alwaysTop, startHidden, toggleSound, wobbly, lastFrameAt
    if which = "autoStart" {
        try {
            if FileExist(StartupLink())
                FileDelete(StartupLink())
            else
                FileCreateShortcut(A_ScriptFullPath, StartupLink(), A_ScriptDir)
        } catch {
            ShowToast("Couldn't change that", "Windows blocked the startup shortcut", cGray)
        }
        Build()
        return
    }
    if which = "closeTray"
        value := closeTray := !closeTray
    else if which = "toastBottom"
        value := toastBottom := !toastBottom
    else if which = "alwaysTop"
        value := alwaysTop := !alwaysTop
    else if which = "startHidden"
        value := startHidden := !startHidden
    else if which = "wobbly"
        value := wobbly := !wobbly
    else if which = "toggleSound"
        value := toggleSound := !toggleSound
    else {
        value := lowPower := !lowPower
        lastFrameAt := 0
    }
    SafeWrite(value, "Options", which)
    Build()
    if which = "toastBottom"
        ShowToast("Popup preview", "This is how popups look", cOvBlue)
}

ToastTick(now, dt) {
    global motion, lowPower, animInterval
    i := 1
    while i <= toasts.Length {
        t := toasts[i]
        age := now - t.born
        t.p := StepVal(t.p, age < toastTime ? 1 : 0, dt, 260)
        if age >= toastTime && t.p = 0 {
            DestroyToast(t)
            toasts.RemoveAt(i)
            continue
        }

        if motion && now - t.frameAt >= (lowPower ? 66 : 33) {
            RenderToast(t)
            t.frameAt := now
        }
        e := age < toastTime ? EaseBack(t.p) : Ease(t.p)
        t.y += (ToastY(i, t.h) - t.y) * Min(1, dt / 80)
        nx := A_ScreenWidth - Round((t.w + 24 * dpi) * e), ny := Round(t.y)
        na := Min(245, Max(0, Round(245 * e)))
        nw := Max(1, Round(t.w * (1 - Min(1, age / toastTime))))
        try {
            ; sub-pixel changes are invisible; moving a layered window every tick is what makes it flicker
            if (nx != t.lx || ny != t.ly) {
                t.gui.Move(nx, ny)
                t.lx := nx, t.ly := ny
            }
            if na != t.la {
                WinSetTransparent(na, t.gui.Hwnd)
                t.la := na
            }
            if nw != t.lw {
                t.bar.Move(, , nw)
                t.lw := nw
            }
        }
        i++
    }
}

Notify(name, on) {
    if toggleSound
        PlayToggle(on)
    if !popups
        return
    sub := "Macro Launcher"
    if binds.Has(name) {
        b := binds[name]
        pre := (b.mode = "hold") ? "Hold: " : "Toggle: "
        sub := pre KeyDisplay(b.key)
    }
    suffix := on ? " enabled" : " disabled"
    ShowToast(DisplayName(name) suffix, sub, on ? cOvBlue : cGray)
}

; ===============================================================
;  Overlay (active macro list)
; ===============================================================

BuildOverlay() {
    global ov, ovPool, ovLine, ovGrip, ovDone, ovBgCtl, ovBgBmp
    if ov {
        fadeItems.Delete("ov")
        if ovBgCtl {
            old := SendMessage(0x173, 0, 0, ovBgCtl.Hwnd)
            if old
                DllCall("DeleteObject", "ptr", old)
            ovBgBmp := 0
            ovBgCtl := ""
        }
        ov.Destroy()
    }
    exs := editMode ? "" : " +E0x20"
    ov := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 +E0x80000" exs)
    ov.BackColor := cOvBg
    ov.MarginX := 0
    ov.MarginY := 0
    ov.SetFont("s11 c" cOvText, "Segoe UI")

    ovBgCtl := ov.Add("Text", "x0 y0 w10 h10 +0xE +0x04000000")
    ovLine  := ov.Add("Text", "x0 y0 w10 h1 Background" cOvBorder, "")

    ovPool := []
    files := ListMacros()
    for name in files
        PoolAdd(name, DisplayName(name), OvKeyText(name), false)
    if files.Length = 0 {
        PoolAdd("", "Example macro", "F6", true)
        PoolAdd("", "Another macro", "Hold F7", true)
    }

    ovGrip := ov.Add("Text", "x0 y0 w10 h10 Background" cOvBlue, "")
    ovGrip.OnEvent("Click", (*) => 0)
    ovDone := ov.Add("Text", "x0 y0 w10 h10 0x200 Center Background" cOvBlue, "Done")
    ovDone.OnEvent("Click", (*) => ExitEdit())

    DllCall("SetWindowPos", "ptr", ovBgCtl.Hwnd, "ptr", 1, "int", 0, "int", 0
        , "int", 0, "int", 0, "uint", 0x13)
    RoundWindow(ov.Hwnd, editMode ? cOvBlue : cOvBorder)
    fadeItems["ov"] := {gui: ov, alpha: 0, target: 0, shown: false, show: ShowOv
        , off: 0, offT: 0, startOff: 0, baseX: 0}
    UpdateOverlay(true)
}

PoolAdd(name, disp, key, sample) {
    ovPool.Push({name: name, disp: disp, keyText: key, sample: sample})
}

ShowOv() {
    ov.Show("NoActivate x" ovX " y" ovY " w" ovW " h" ovH)
}

LayoutOverlay() {
    global ovShown, ovW, ovH, ovLine, ovGrip, ovDone
    s := ovScale * dpi
    fs := Max(7, Round(11 * ovScale))
    W := Round(ovBaseW * ovScale * dpi)
    headH := Round(50 * s)
    rowH := Round(38 * s)

    realCount := 0
    for e in ovPool {
        if !e.sample
            realCount += 1
    }
    ovShown := []
    for e in ovPool {
        if e.sample
            show := editMode && realCount = 0
        else
            show := editMode || running.Has(e.name)
        if show
            ovShown.Push(e)
    }

    ovLine.Move(0, headH - 1, W, 1)

    y := headH
    for e in ovShown {
        y += rowH
    }

    ovGrip.Visible := editMode
    ovDone.Visible := editMode
    if editMode {
        barH := Round(44 * s)
        gripS := Max(10, Round(14 * s))
        dW := Round(58 * s)
        dH := Round(24 * s)
        dX := W - dW - gripS - Round(6 * s)
        ovDone.SetFont("s" Max(7, fs - 1) " bold c" cOnAcc, "Segoe UI")
        ovDone.Move(dX, y + (barH - dH) // 2 - Round(3 * s), dW, dH)
        ovGrip.Move(W - gripS, y + barH - gripS, gripS, gripS)
        y += barH
    }

    ovW := W
    ovH := y
    try ov.Move(, , W, y)
    UpdateOverlayBackdrop(W, y, headH, rowH, ovShown)
}

UpdateOverlayBackdrop(W, H, headH, rowH, shown) {
    global ovBgCtl, ovBgBmp, ovScale, motionTime, running, editMode
    bm := 0, gr := 0, hb := 0
    s := headH / 50
    t := motionTime * 1.9
    fs := Max(7, Round(11 * ovScale))
    uiScale := 4 / 3
    pad := Round(14 * s)
    dotW := Round(16 * s)
    tmW := Round(44 * s)
    keyColW := Round(88 * s)
    try {
        DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", W, "int", H, "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
        DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
        DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
        DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
        DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", Argb(cOvBg))

        DrawScene(gr, themeFx, 0, 0, W, H, cOvBlue)
        accent := Integer("0x" cOvBlue)
        for i, glow in [[W * 0.24, H * 0.34], [W * 0.78, H * 0.68], [W * 0.46, H * 0.92]] {
            cx := glow[1] + 15 * Sin(t * 0.7 + i)
            cy := glow[2] + 9 * Cos(t * 0.55 + i)
            Loop 6 {
                rad := (9 + A_Index * 9) * s
                alpha := Round(12 + 4 * Sin(t * 0.8 + A_Index * 0.7 + i))
                FillEllipse(gr, (alpha << 24) | accent, cx - rad, cy - rad, rad * 2, rad * 2)
            }
        }

        for i, star in [[0.08, 0.23], [0.17, 0.64], [0.29, 0.42], [0.41, 0.79]
            , [0.53, 0.19], [0.64, 0.56], [0.76, 0.32], [0.88, 0.72], [0.96, 0.45]] {
            phase := t * 0.8 + i * 1.4
            x := W * star[1] + 5.5 * s * Sin(phase * 0.55)
            y := H * star[2] + 4 * s * Cos(phase * 0.7)
            haloAlpha := Round(64 + 16 * Sin(phase))
            pointAlpha := Round(176 + 35 * Sin(phase))
            FillEllipse(gr, (haloAlpha << 24) | accent, x - 4 * s, y - 4 * s, 8 * s, 8 * s)
            FillEllipse(gr, (pointAlpha << 24) | cStar, x - 0.9 * s, y - 0.9 * s, 1.8 * s, 1.8 * s)
        }

        DrawOverlayContent(gr, W, H, s, headH, rowH, shown, fs, uiScale, pad, dotW, tmW, keyColW, editMode)
        DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "ptr", bm, "ptr*", &hb, "uint", Argb(cOvBg))
    }
    DllCall("gdiplus\GdipDeleteGraphics", "ptr", gr)
    DllCall("gdiplus\GdipDisposeImage", "ptr", bm)
    if !hb
        return
    old := SendMessage(0x172, 0, hb, ovBgCtl.Hwnd)
    if old
        DllCall("DeleteObject", "ptr", old)
    ovBgBmp := hb
    if SendMessage(0x173, 0, 0, ovBgCtl.Hwnd) != hb {
        DllCall("DeleteObject", "ptr", hb)
        ovBgBmp := 0
    }
    ovBgCtl.Move(0, 0, W, H)
}

; Text and rows of the overlay, drawn once and reused while nothing changes
DrawOverlayContent(target, W, H, s, headH, rowH, shown, fs, uiScale, pad, dotW, tmW, keyColW, editMode) {
    global running, themeName, cOvBlue, cOvText, cOvMuted, cNameOff, cRowCard, cOvBorder, cDotOff, dpi
    static lay := 0, sig := ""
    k := W "|" H "|" s "|" fs "|" uiScale "|" pad "|" dotW "|" tmW "|" keyColW "|" themeName "|" cOvBlue "|" cOvText "|" cOvMuted "|" cNameOff "|" cRowCard "|" cOvBorder "|" cDotOff "|" dpi "|" (editMode ? 1 : 0)
    for e in shown
        k .= "|" e.disp "~" e.keyText "~" (running.Has(e.name) ? Elapsed(e.name) : "off") "~" (e.sample ? 1 : 0)
    if (sig != k || !IsObject(lay) || lay.w != W || lay.h != H) {
        if (!IsObject(lay) || lay.w != W || lay.h != H) {
            FreeLayer(lay)
            lay := NewRawLayer(W, H)
        } else
            DllCall("gdiplus\GdipGraphicsClear", "ptr", lay.gr, "uint", 0)
        gr := lay.gr
        iconX := Round(16 * s), iconS := Round(30 * s), iconY := (headH - iconS) / 2
        RR(gr, Argb(cOvBlue), iconX, iconY, iconS, iconS, Round(9 * s))
        Txt(gr, "ML", 0xFFFFFFFF, iconX, iconY, iconS, iconS, 13 * s, 1)
        activeCount := 0
        for e in shown {
            if !e.sample && running.Has(e.name)
                activeCount += 1
        }
        titleX := Round(56 * s)
        countW := Round(68 * s)
        Txt(gr, "Active macros", Argb(cOvText), titleX, 0
            , W - titleX - pad - countW, headH, (fs + 1) * uiScale, 0, 1)
        Txt(gr, activeCount " active", Argb(cOvBlue), W - pad - countW, 0
            , countW, headH, Max(7, fs - 1) * uiScale, 2, 1)

        y := headH
        for i, e in shown {
            x := Round(10 * s)
            cardW := W - 2 * x
            cardH := rowH - Round(8 * s)
            radius := Min(cardH / 2, Round(10 * s))
            RR(gr, 0xA8000000 | Integer("0x" cOvBorder), x, y + Round(4 * s), cardW, cardH, radius)
            RR(gr, 0x78000000 | Integer("0x" cRowCard), x + 1, y + Round(5 * s), cardW - 2, cardH - 2, radius - 1)
            active := !e.sample && running.Has(e.name)
            dotSize := 3.5 * s
            dotX := pad + dotW / 2
            dotY := y + rowH / 2
            RR(gr, Argb(active ? cOvBlue : cDotOff)
                , dotX - dotSize, dotY - dotSize, dotSize * 2, dotSize * 2, dotSize)
            nameX := pad + dotW + Round(4 * s)
            hasKey := RegExMatch(e.keyText, "[^\s\p{C}\p{Z}]")
            side := hasKey ? keyColW : 0
            nameW := W - nameX - side - tmW - pad
            Txt(gr, e.disp, Argb(active ? cOvText : cNameOff)
                , nameX, y, nameW, rowH, fs * uiScale)
            Txt(gr, active ? Elapsed(e.name) : "", Argb(cOvMuted)
                , W - pad - side - tmW, y, tmW, rowH, Max(7, fs - 2) * uiScale, 2)
            if hasKey {
                keyX := W - pad - keyColW + Round(10 * s)
                pillW := Round(78 * s)
                keyH := Round(22 * s)
                keyY := y + (rowH - keyH) // 2
                pulse := 0.5    ; the pill sheen is held still so this layer can be cached
                borderMix := active ? 0.32 + 0.16 * pulse : 0.22 + 0.06 * pulse
                fillMix := active ? 0.18 + 0.10 * pulse : 0.12 + 0.04 * pulse
                RR(gr, Argb(Lerp(cOvBorder, cOvBlue, borderMix))
                    , keyX, keyY, pillW, keyH, Round(7 * s))
                RR(gr, Argb(Lerp(cRowCard, cOvBlue, fillMix))
                    , keyX + 1, keyY + 1, pillW - 2, keyH - 2, Round(6 * s))
                Txt(gr, e.keyText, Argb(active ? cOvText : cOvMuted)
                    , keyX, keyY, pillW - Round(4 * s), keyH
                    , Max(7, Round(11 * ovScale) - 1) * uiScale, 2)
            }
            y += rowH
        }
        if editMode {
            barH := H - y
            gripS := Max(10, Round(14 * s))
            dW := Round(58 * s)
            dX := W - dW - gripS - Round(6 * s)
            Txt(gr, "Drag to move`nDrag the corner to resize", Argb(cOvMuted)
                , pad, y + Round(4 * s), dX - pad - Round(6 * s)
                , barH - Round(8 * s), Max(7, fs - 2) * uiScale)
        }
        DllCall("gdiplus\GdipFlush", "ptr", lay.gr, "int", 1)
        sig := k
    }
    DllCall("gdiplus\GdipDrawImageRect", "ptr", target, "ptr", lay.bm, "float", 0, "float", 0, "float", W, "float", H)
}
; Plain ARGB layer at native pixel size (no DPI transform), for pixel-space surfaces
NewRawLayer(w, h) {
    bm := 0, gr := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", w, "int", h, "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
    DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
    DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
    DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", 0)
    return {bm: bm, gr: gr, w: w, h: h}
}
UpdateOverlay(instant := false) {
    DrawBanner()
    if !ov
        return
    LayoutOverlay()
    target := (editMode || (ovEnabled && ovShown.Length > 0)) ? ovAlpha : 0
    SetFade(fadeItems["ov"], target, instant)
}

EnterEdit() {
    global editMode
    editMode := true
    WinSetExStyle("-0x20", "ahk_id " ov.Hwnd)
    SetBorder(ov.Hwnd, cOvBlue)
    UpdateOverlay()
    try SetBtnText(moveBtn, "Done moving")
}

ExitEdit() {
    global editMode, ovX, ovY
    ov.GetPos(&ovX, &ovY)
    editMode := false
    WinSetExStyle("+0x20", "ahk_id " ov.Hwnd)
    SetBorder(ov.Hwnd, cOvBorder)
    SaveSettings(true)
    UpdateOverlay()
    try SetBtnText(moveBtn, "Move / resize")
}

OnLBtnDown(wParam, lParam, msg, hwnd) {
    global resizing, ovScale, ov, ovGrip, ovDone, page, bodyBg, sliderDragging, sliderDragTarget, g, btnMap
    if btnMap.Has(hwnd)
        btnMap[hwnd].pT := 1, btnMap[hwnd].p := 0.6
    if sliderDragging {    ; a previous drag never saw its mouse-up
        sliderDragging := false
        sliderDragTarget := ""
        DllCall("ReleaseCapture")
    }
    if ((page = "settings" || page = "themes" || page = "options" || page = "sound") && bodyBg && g
        && (hwnd = g.Hwnd || DllCall("IsChild", "ptr", g.Hwnd, "ptr", hwnd))) {
        x := lParam & 0xFFFF, y := (lParam >> 16) & 0xFFFF
        if x >= 0x8000
            x -= 0x10000
        if y >= 0x8000
            y -= 0x10000
        point := Buffer(8, 0)
        NumPut("int", x, "int", y, point)
        if hwnd != bodyBg.Hwnd
            DllCall("MapWindowPoints", "ptr", hwnd, "ptr", bodyBg.Hwnd, "ptr", point, "uint", 1)
        x := Round(NumGet(point, 0, "int") / dpi)
        y := Round(NumGet(point, 4, "int") / dpi)
        if (page = "sound" && x >= 144 && x <= 504 && y >= 160 && y <= 190) {
            sliderDragging := true
            sliderDragTarget := "volume"
            DllCall("SetCapture", "ptr", bodyBg.Hwnd)
            SetVolumeAtX(x)
            return 0
        }
        if page = "themes" {
            for i, tm in ThemeList() {
                ThemeCardPos(i, &cardX, &cardY)
                if (x >= cardX && x <= cardX + 120 && y >= cardY && y <= cardY + 66) {
                    SetTheme(tm.name)
                    return 0
                }
            }
        }
        if (page = "settings" && y >= 46 && y <= 82) {
            for i, hex in ["1E88D4", "7C5CFC", "17A673", "E0567A", "D9822B"] {
                cx := 162 + (i - 1) * 48
                if ((x - cx) ** 2 + (y - 64) ** 2 <= 18 ** 2) {
                    SetAccent(hex)
                    return 0
                }
            }
        }
        if (page = "settings" && x >= 144 && x <= 404 && y >= 356 && y <= 384) {
            sliderDragging := true
            sliderDragTarget := "main"
            DllCall("SetCapture", "ptr", bodyBg.Hwnd)
            SetMainOpacityAtX(x)
            return 0
        }
        if (page = "options" && x >= 144 && x <= 504 && y >= 122 && y <= 168) {
            sliderDragging := true
            sliderDragTarget := "popupTime"
            DllCall("SetCapture", "ptr", bodyBg.Hwnd)
            SetPopupTimeAtX(x)
            return 0
        }
        if (page = "options" && x >= 144 && x <= 504 && y >= 170 && y <= 220) {
            sliderDragging := true
            sliderDragTarget := "overlay"
            DllCall("SetCapture", "ptr", bodyBg.Hwnd)
            SetOverlayOpacityAtX(x)
            return 0
        }
    }
    if (!editMode || !ov || resizing)
        return
    if (hwnd = ovDone.Hwnd)
        return
    if (hwnd = ovGrip.Hwnd) {
        resizing := true
        ov.GetPos(&wx)
        while GetKeyState("LButton", "P") {
            MouseGetPos(&mx)
            s := Round(Max(0.6, Min(3.0, (mx - wx) / (ovBaseW * dpi))), 2)
            if (s != ovScale) {
                ovScale := s
                UpdateOverlay()
            }
            Sleep 15
        }
        resizing := false
        SaveSettings()
    } else if (hwnd = ov.Hwnd || DllCall("GetAncestor", "ptr", hwnd, "uint", 2, "ptr") = ov.Hwnd) {
        PostMessage(0xA1, 2, 0, , "ahk_id " ov.Hwnd)
    }
}

OnSliderMouseMove(wParam, lParam, msg, hwnd) {
    global sliderDragging, sliderDragTarget, bodyBg
    if (!sliderDragging || !bodyBg || !(wParam & 1))
        return
    x := lParam & 0xFFFF
    if x >= 0x8000
        x -= 0x10000
    if sliderDragTarget = "volume"
        SetVolumeAtX(Round(x / dpi))
    else if sliderDragTarget = "overlay"
        SetOverlayOpacityAtX(Round(x / dpi))
    else if sliderDragTarget = "popupTime"
        SetPopupTimeAtX(Round(x / dpi))
    else
        SetMainOpacityAtX(Round(x / dpi))
}

OnSliderMouseUp(wParam, lParam, msg, hwnd) {
    global sliderDragging, sliderDragTarget, bodyBg, btnMap
    for h, b in btnMap {
        if b.pT
            b.pT := 0
    }
    if (!sliderDragging || !bodyBg)
        return
    x := lParam & 0xFFFF
    if x >= 0x8000
        x -= 0x10000
    if sliderDragTarget = "volume" {
        SetVolumeAtX(Round(x / dpi))
        SafeWrite(soundVol, "Options", "soundVol")
        PlayToggle(true)
    } else if sliderDragTarget = "overlay" {
        SetOverlayOpacityAtX(Round(x / dpi))
        SetTimer(SaveOverlayOpacity, -400)
    } else if sliderDragTarget = "popupTime" {
        SetPopupTimeAtX(Round(x / dpi))
        SetTimer(SavePopupTime, -400)
    } else {
        SetMainOpacityAtX(Round(x / dpi))
        SetTimer(SaveMainOpacity, -400)
    }
    showPreview := sliderDragTarget = "popupTime"
    sliderDragging := false
    sliderDragTarget := ""
    DllCall("ReleaseCapture")
    DrawMainBackdrop()
    if showPreview
        ShowToast("Popup preview", "This is how popups look", cOvBlue)
    return 0
}

OnExitSizeMove(wParam, lParam, msg, hwnd) {
    global ovX, ovY
    if (ov && hwnd = ov.Hwnd) {
        ov.GetPos(&ovX, &ovY)
        SaveSettings()
    }
}

; ===============================================================
;  Hotkey dialog (right-click a row)
; ===============================================================

BindDialog(name, *) {
    global modalOpen
    cur := binds.Has(name) ? binds[name] : {key: "", mode: "toggle"}
    st := {key: cur.key, mode: cur.mode, cap: false, ih: "", mouseKey: ""}

    dg := Gui("+Owner" g.Hwnd " -MinimizeBox -MaximizeBox", "Hotkey")
    dg.BackColor := cBg
    dg.MarginX := 20
    dg.MarginY := 16
    DwmStyle(dg.Hwnd)
    g.Opt("+Disabled")

    DialogHeader(dg, 360, "Hotkey", DisplayName(name))
    dg.SetFont("s11 c" cText, "Segoe UI")
    keyBtn := dg.Add("Text", "xm w320 h44 y+10 0x200 Center Background" cCard, "")
    dg.SetFont("s10 c" cText, "Segoe UI")
    mTog  := dg.Add("Text", "xm w156 h34 y+10 0x200 Center Background" cCard, "Toggle")
    mHold := dg.Add("Text", "x+8 yp w156 h34 0x200 Center Background" cCard, "Hold")
    dg.SetFont("s9 c" cMuted, "Segoe UI")
    hint := dg.Add("Text", "xm w320 h36 y+10", "")
    dg.SetFont("s9 cF38BA8", "Segoe UI")
    err := dg.Add("Text", "xm w320 h20 y+2", "")
    dg.SetFont("s10 c" cText, "Segoe UI")
    bSave   := dg.Add("Text", "xm w100 h32 y+12 0x200 Center Background" cAccent, "Save")
    bSave.SetFont("c" cOnAcc " bold")
    bClear  := dg.Add("Text", "x+10 yp w100 h32 0x200 Center Background" cBtn, "Clear")
    bCancel := dg.Add("Text", "x+10 yp w100 h32 0x200 Center Background" cBtn, "Cancel")
    def := dg.Add("Button", "Default x-300 y0 w10 h10")

    for c in [keyBtn, mTog, mHold, bSave, bClear, bCancel]
        RoundCtl(c, 12)

    RefreshDlg(*) {
        if st.cap
            keyBtn.Text := "Press a key or M3/M4/M5...  (Esc cancels)"
        else if st.key = ""
            keyBtn.Text := "Click here to set a key"
        else
            keyBtn.Text := KeyDisplay(st.key)
        keyBtn.Opt("+Background" (st.cap ? cAccent : cCard))
        keyBtn.SetFont("c" (st.cap ? cOnAcc : cText))
        mTog.Opt("+Background" (st.mode = "toggle" ? cAccent : cCard))
        mTog.SetFont("c" (st.mode = "toggle" ? cOnAcc : cText))
        mHold.Opt("+Background" (st.mode = "hold" ? cAccent : cCard))
        mHold.SetFont("c" (st.mode = "hold" ? cOnAcc : cText))
        hint.Text := (st.mode = "toggle")
            ? "Press the key once to turn the macro on, press it again to turn it off."
            : "The macro is on only while you hold the key down."
        keyBtn.Redraw()
        mTog.Redraw()
        mHold.Redraw()
    }

    SetToggle(*) {
        st.mode := "toggle"
        RefreshDlg()
    }
    SetHold(*) {
        st.mode := "hold"
        RefreshDlg()
    }

    StartCap(*) {
        if st.cap
            return
        st.cap := true
        st.mouseKey := ""
        err.Text := ""
        RefreshDlg()
        for hk in activeHK
            try Hotkey(hk, "Off")
        if panicKey != ""
            try Hotkey("$" panicKey, "Off")
        ih := InputHook("T10")
        ih.KeyOpt("{All}", "E")
        ih.KeyOpt("{LCtrl}{RCtrl}{LAlt}{RAlt}{LShift}{RShift}{LWin}{RWin}", "-E")
        ih.OnEnd := OnCapEnd
        st.ih := ih
        for mb in ["XButton1", "XButton2", "MButton"]
            Hotkey("*" mb, MouseCap.Bind(mb), "On")
        ih.Start()
    }

    MouseCap(mb, *) {
        st.mouseKey := mb
        st.ih.Stop()
    }

    OnCapEnd(ihObj) {
        for mb in ["XButton1", "XButton2", "MButton"] {
            try Hotkey("*" mb, "Off")
        }
        st.cap := false
        RegisterBinds()
        SetPanic(panicKey)
        if st.mouseKey != "" {
            st.key := st.mouseKey
        } else if ihObj.EndReason = "EndKey" {
            k := ihObj.EndKey
            if k = "Escape" {
                ; cancelled
            } else if InStr("^!+#", k) {
                try err.Text := "That key can't be used."
            } else {
                m := ihObj.EndMods
                pre := (InStr(m, "^") ? "^" : "") (InStr(m, "!") ? "!" : "") (InStr(m, "+") ? "+" : "") (InStr(m, "#") ? "#" : "")
                st.key := pre k
            }
        }
        st.mouseKey := ""
        try RefreshDlg()
    }

    CloseDlg(*) {
        global modalOpen
        if st.cap {
            try st.ih.Stop()
        }
        g.Opt("-Disabled")
        dg.Destroy()
        modalOpen := Max(0, modalOpen - 1)
        WinActivate "ahk_id " g.Hwnd
    }

    SaveBind(*) {
        if st.cap
            return
        if st.key != "" {
            if st.key = panicKey {
                err.Text := "That's your panic key"
                return
            }
            for other, ob in binds {
                if (other != name && ob.key = st.key) {
                    err.Text := "Already used by " DisplayName(other)
                    return
                }
            }
            SafeWrite(st.key "|" st.mode, "Binds", name)
            binds[name] := {key: st.key, mode: st.mode}
        } else {
            try IniDelete(iniFile, "Binds", name)
            if binds.Has(name)
                binds.Delete(name)
        }
        RegisterBinds()
        CloseDlg()
        Build()
    }

    ClearBind(*) {
        if st.cap
            return
        st.key := ""
        err.Text := ""
        RefreshDlg()
    }

    keyBtn.OnEvent("Click", StartCap)
    mTog.OnEvent("Click", SetToggle)
    mHold.OnEvent("Click", SetHold)
    bSave.OnEvent("Click", SaveBind)
    bClear.OnEvent("Click", ClearBind)
    bCancel.OnEvent("Click", CloseDlg)
    def.OnEvent("Click", SaveBind)
    dg.OnEvent("Escape", CloseDlg)
    dg.OnEvent("Close", CloseDlg)

    RefreshDlg()
    dg.Show("AutoSize")
    modalOpen += 1
}

; ===============================================================
;  Code viewer / editor
; ===============================================================

OpenEditor(name, *) {
    if editors.Has(name) {
        try WinActivate "ahk_id " editors[name]
        return
    }
    path := macroDir "\" name
    try {
        txt := FileRead(path, "UTF-8")
    } catch as e {
        MsgBox "Could not open " name "`n`n" e.Message, "Editor", 48
        return
    }
    txt := StrReplace(StrReplace(txt, "`r`n", "`n"), "`n", "`r`n")

    state := {dirty: false, ey: 0, hwnds: []}
    title := "Edit - " DisplayName(name)

    eg := Gui("+Resize +MinSize560x360", title)
    eg.BackColor := cBg
    eg.MarginX := 20
    eg.MarginY := 16
    DwmStyle(eg.Hwnd)

    eg.SetFont("s9 c" cMuted, "Segoe UI")
    eg.Add("Text", "w760", "macros\" name "   -   running macros restart automatically when you save   -   Ctrl+S saves")
    eg.SetFont("s10 c" cText, "Consolas")
    ed := eg.Add("Edit", "xm y+8 w760 h420 Multi WantTab -Wrap HScroll VScroll Limit -E0x200 Background" cCard, txt)
    DllCall("uxtheme\SetWindowTheme", "ptr", ed.Hwnd, "str", themeDark ? "DarkMode_Explorer" : "Explorer", "ptr", 0)
    ed.GetPos(, &ey)
    state.ey := ey

    eg.SetFont("s10 bold c" cOnAcc, "Segoe UI")
    bSave := eg.Add("Text", "xm w110 h32 y+14 0x200 Center Background" cAccent, "Save")
    eg.SetFont("s10 norm c" cText, "Segoe UI")
    bClose := eg.Add("Text", "x+8 yp w110 h32 0x200 Center Background" cBtn, "Close")
    eg.SetFont("s9 c" cMuted, "Segoe UI")
    status := eg.Add("Text", "x+16 yp w300 h32 0x200", "")

    extraHover[bSave.Hwnd] := {enter: BtnColor.Bind(bSave, cAccentHov), leave: BtnColor.Bind(bSave, cAccent)}
    extraHover[bClose.Hwnd] := {enter: BtnColor.Bind(bClose, cBtnHover), leave: BtnColor.Bind(bClose, cBtn)}
    state.hwnds.Push(bSave.Hwnd, bClose.Hwnd)

    SetDirty(*) {
        if !state.dirty {
            state.dirty := true
            eg.Title := title " *"
            status.Text := "Unsaved changes"
        }
    }

    DoSave(*) {
        try {
            f := FileOpen(path, "w", "UTF-8-RAW")
            f.Write(ed.Value)
            f.Close()
        } catch as e {
            MsgBox "Could not save:`n`n" e.Message, "Editor", 48
            return false
        }
        state.dirty := false
        eg.Title := title
        msg := "Saved " FormatTime(, "HH:mm:ss")
        if running.Has(name) {
            StopMacro(name)
            StartMacro(name)
            ApplyRow(name)
            msg .= " - macro restarted"
        }
        status.Text := msg
        return true
    }

    CloseEd(*) {
        if state.dirty {
            r := MsgBox("Save changes to " name "?", "Editor", "YesNoCancel Icon?")
            if r = "Cancel"
                return true
            if r = "Yes" && !DoSave()
                return true
        }
        for h in state.hwnds
            try extraHover.Delete(h)
        editors.Delete(name)
        HotIfWinActive "ahk_id " eg.Hwnd
        try Hotkey "^s", "Off"
        HotIf
        eg.Destroy()
        return false
    }

    OnSize(guiObj, minMax, w, h) {
        if minMax = -1
            return
        ed.Move(, , w - 40, h - state.ey - 64)
        bSave.Move(, h - 50)
        bClose.Move(, h - 50)
        status.Move(, h - 50)
    }

    ed.OnEvent("Change", SetDirty)
    bSave.OnEvent("Click", DoSave)
    bClose.OnEvent("Click", CloseEd)
    eg.OnEvent("Close", CloseEd)
    eg.OnEvent("Size", OnSize)

    HotIfWinActive "ahk_id " eg.Hwnd
    Hotkey "^s", (*) => DoSave()
    HotIf

    editors[name] := eg.Hwnd
    eg.Show("w800 h560")
    ed.Focus()
    SendMessage 0xB1, 0, 0, ed
}

; ===============================================================
;  Rename (display name only)
; ===============================================================

Rename(name, *) {
    global modalOpen
    rg := Gui("+Owner" g.Hwnd " -MinimizeBox -MaximizeBox", "Rename")
    rg.BackColor := cBg
    rg.MarginX := 20
    rg.MarginY := 16
    DwmStyle(rg.Hwnd)
    g.Opt("+Disabled")

    DialogHeader(rg, 340, "Rename", name)
    rg.SetFont("s9 c" cMuted, "Segoe UI")
    rg.Add("Text", "xm y+12 w300", "Display name (file '" name "' is not renamed):")
    rg.SetFont("s11 c" cText, "Segoe UI")
    ed := rg.Add("Edit", "w300 y+8 -E0x200 Background" cCard, DisplayName(name))
    rg.SetFont("s10 c" cText, "Segoe UI")
    bSave   := rg.Add("Text", "xm w96 h32 y+16 0x200 Center Background" cAccent, "Save")
    bSave.SetFont("c" cOnAcc " bold")
    bReset  := rg.Add("Text", "x+6 yp w96 h32 0x200 Center Background" cBtn, "Reset")
    bCancel := rg.Add("Text", "x+6 yp w96 h32 0x200 Center Background" cBtn, "Cancel")
    def := rg.Add("Button", "Default x-300 y0 w10 h10")

    CloseDlg(*) {
        global modalOpen
        g.Opt("-Disabled")
        rg.Destroy()
        modalOpen := Max(0, modalOpen - 1)
        WinActivate "ahk_id " g.Hwnd
    }
    SaveName(*) {
        v := Trim(ed.Value)
        if (v = "" || v = name) {
            try IniDelete iniFile, "Names", name
        } else {
            SafeWrite(v, "Names", name)
        }
        CloseDlg()
        Build()
    }
    ResetName(*) {
        try IniDelete iniFile, "Names", name
        CloseDlg()
        Build()
    }

    bSave.OnEvent("Click", SaveName)
    bReset.OnEvent("Click", ResetName)
    bCancel.OnEvent("Click", CloseDlg)
    def.OnEvent("Click", SaveName)
    rg.OnEvent("Escape", CloseDlg)
    rg.OnEvent("Close", CloseDlg)

    rg.Show("AutoSize")
    modalOpen += 1
    ed.Focus()
    SendMessage 0xB1, 0, -1, ed
}

; ===============================================================
;  Start / stop macros
; ===============================================================

Toggle(name, *) {
    SetMacro(name, !running.Has(name))
}

SetMacro(name, on, showNotification := true) {
    if on {
        if !StartMacro(name) {
            ApplyRow(name)
            return
        }
    } else {
        StopMacro(name)
    }
    ApplyRow(name)
    UpdateOverlay()
    if showNotification
        Notify(name, on)
}

StartMacro(name) {
    if running.Has(name)
        return true
    path := macroDir "\" name
    pid := 0
    try {
        if StrLower(SubStr(name, -4)) = ".exe" {
            Run '"' path '"', macroDir, , &pid
        } else {
            if !FileExist(ahkExe) {
                MsgBox "AutoHotkey v2 was not found at:`n" ahkExe "`n`nInstall AutoHotkey v2 or use .exe macros.", "Launcher", 48
                return false
            }
            Run '"' ahkExe '" "' path '"', macroDir, , &pid
        }
    } catch as e {
        MsgBox "Could not start " name "`n`n" e.Message, "Launcher", 48
        return false
    }
    running[name] := pid
    started[name] := A_TickCount
    LogAdd(name, "ON")
    return true
}

StopMacro(name, wait := false) {
    if running.Has(name) {
        pid := running[name]
        running.Delete(name)
        LogAdd(name, "OFF after " Elapsed(name))
        ; ask it to close first so it can release keys and run OnExit
        try {
            if WinExist("ahk_class AutoHotkey ahk_pid " pid)
                WinClose()
        }
        if wait {
            ProcessWaitClose(pid, 0.7)
            if ProcessExist(pid)
                try RunWait "taskkill /F /T /PID " pid, , "Hide"
            try ProcessClose pid
        } else if ProcessExist(pid) {
            ; close politely, then force it from a timer so the menu never freezes
            SetTimer(KillMacro.Bind(pid), -700)
        }
    }
}

KillMacro(pid, *) {
    if !ProcessExist(pid)
        return
    try Run "taskkill /F /T /PID " pid, , "Hide"
    SetTimer(ReapMacro.Bind(pid), -500)
}

ReapMacro(pid, *) {
    if ProcessExist(pid)
        try ProcessClose pid
}

StopAll(updateUI := true) {
    for name in running.Clone()
        StopMacro(name, true)
    if updateUI {
        for name in rows
            ApplyRow(name)
        UpdateOverlay()
    }
}

ShutDown(*) {
    global ovX, ovY
    if editMode {
        try ov.GetPos(&ovX, &ovY)
    }
    try DoSaveSettings()
    SafeWrite(page, "Window", "tab")
    try {
        if g && WinGetMinMax("ahk_id " g.Hwnd) != -1 {
            g.GetPos(&wx, &wy)
            SafeWrite(wx, "Window", "x")
            SafeWrite(wy, "Window", "y")
        }
    }
    StopAll(false)
    return 0
}

; Marks a macro OFF if its process was closed from outside (tray, crash...)
CheckAlive() {
    Critical "On"
    for name, pid in running.Clone() {
        if !ProcessExist(pid) {
            running.Delete(name)
            LogAdd(name, "exited " Elapsed(name))
            ApplyRow(name)
            UpdateOverlay()
            Notify(name, false)
        }
    }
}
; ===============================================================
;  Activity, timers, panic key, update check
; ===============================================================

SetWindowIcon(hwnd) {
    icon := MLIcon()
    Loop 3
        SendMessage(0x80, A_Index - 1, icon, , "ahk_id " hwnd)
}

Elapsed(name) {
    sec := (A_TickCount - started.Get(name, A_TickCount)) // 1000
    if sec >= 3600
        return Format("{}:{:02}:{:02}", sec // 3600, Mod(sec // 60, 60), Mod(sec, 60))
    return Format("{:02}:{:02}", sec // 60, Mod(sec, 60))
}

LogAdd(name, what) {
    logs.InsertAt(1, {tm: FormatTime(, "HH:mm:ss"), name: DisplayName(name), note: StrReplace(what, "OFF after", "ran"), on: what = "ON"})
    if logs.Length > 100
        logs.Pop()
    RenderLog()
}

RenderLog() {
    if page = "activity" && bodyBg
        try DrawMainBackdrop()
}

DrawActivity(gr) {
    Txt(gr, "Activity", Argb(cOvText), 144, 10, 200, 26, 14, 0, 1)
    Txt(gr, logs.Length " events", Argb(cOvMuted), 390, 10, 126, 26, 11, 2)
    if !logs.Length {
        RR(gr, 0x1C000000, 144, 46, 372, 282, 16)
        RR(gr, ScCol(0x90, Lerp(cOvBorder, cOvBg, 0.25)), 144, 44, 372, 280, 16)
        RRGrad(gr, ScCol(0xE2, Lerp(cCard, cOvBg, 0.08)), ScCol(0xD2, Lerp(cCard, cOvBg, 0.30)), 145, 45, 370, 278, 15)
        cx := 330, cy := 122
        FillEllipse(gr, ScCol(0x22, cOvBlue), cx - 43, cy - 43, 86, 86)
        RRGrad(gr, Argb(Lerp(cOvBlue, "FFFFFF", 0.20)), Argb(cOvBlue), cx - 28, cy - 28, 56, 56, 17)
        Loop 3 {
            bw := A_Index = 3 ? 18 : 28
            RR(gr, A_Index = 2 ? 0xCCFFFFFF : 0xFFFFFFFF, cx - 14, cy - 11 + (A_Index - 1) * 9, bw, 4.5, 2.25)
        }
        Txt(gr, "Nothing yet", Argb(cOvText), 144, 170, 372, 26, 15.5, 1, 1)
        Txt(gr, "Turn a macro on and it shows up here.", Argb(cOvMuted), 144, 200, 372, 22, 11.5, 1)
        return
    }
    Loop Min(7, logs.Length) {
        e := logs[A_Index], y := 44 + (A_Index - 1) * 41
        RR(gr, ScCol(0x90, Lerp(cOvBorder, cOvBg, 0.30)), 144, y, 372, 37, 11)
        RRGrad(gr, e.on ? ScCol(0xDC, Lerp(cCard, cOvBlue, 0.12)) : ScCol(0xD0, Lerp(cCard, cOvBg, 0.10))
            , e.on ? ScCol(0xD4, Lerp(cCard, cOvBg, 0.06)) : ScCol(0xC4, Lerp(cCard, cOvBg, 0.30)), 145, y + 1, 370, 35, 10)
        RR(gr, e.on ? ScCol(0x44, cOvBlue) : ScCol(0x30, cOvMuted), 152, y + 8, 40, 21, 10.5)
        Txt(gr, e.on ? "ON" : "OFF", Argb(e.on ? cOvText : cOvMuted), 152, y + 8, 40, 21, 10, 1, 1)
        FillEllipse(gr, Argb(e.on ? cOvBlue : cOvMuted), 200, y + 16, 5, 5)
        Txt(gr, e.name, Argb(cOvText), 212, y, 130, 37, 12, 0, 1)
        Txt(gr, e.on ? "started" : e.note, Argb(cOvMuted), 340, y, 104, 37, 10.5)
        Txt(gr, e.tm, Argb(cOvMuted), 446, y, 60, 37, 10.5, 2)
    }
}

ActivityPage(X, top) {
    g.SetFont("s10 norm c" cOvText, "Segoe UI")
    AddBtn("Clear", X + 20, top + 338, ClearLog)
}

ClearLog(*) {
    global logs := []
    RenderLog()
}

UpdateTimes() {
    Critical "On"    ; a page rebuild must never pull the rows out from under this
    static shownCount := -1
    if g && running.Count != shownCount {
        shownCount := running.Count
        A_IconTip := "Macro Launcher - " shownCount " active"
        g.Title := shownCount ? "Macro Launcher (" shownCount " active)" : "Macro Launcher"
    }
    for name, r in rows {
        txt := running.Has(name) ? Elapsed(name) : ""
        if r.txt != txt {
            r.txt := txt
            RenderRow(name)
        }
    }
    ; with motion off nothing else redraws the overlay, so tick its timers here
    if !motion && running.Count && ov && fadeItems.Has("ov") && fadeItems["ov"].shown
        UpdateOverlay(true)
}

SetPanic(key) {
    if key != ""
        try Hotkey("$" key, Panic, "On")
}

Panic(*) {
    StopAll()
    ShowToast("All macros stopped", "Panic key", cGray)
}

SavePanic(key) {
    global panicKey
    for name, b in binds {
        if b.key = key {
            ShowToast("Key already in use", DisplayName(name), cGray)
            return
        }
    }
    if panicKey != ""
        try Hotkey("$" panicKey, "Off")
    panicKey := key
    SetPanic(key)
    RegisterBinds()
    SafeWrite(key, "Panic", "key")
    ShowToast("Panic key saved", key = "" ? "None" : KeyDisplay(key), cOvBlue)
}

StartCheck() {
    global chk
    try {
        chk := ComObject("WinHttp.WinHttpRequest.5.1")
        chk.Open("GET", "https://api.github.com/repos/" UPDATE_OWNER "/" UPDATE_REPO "/commits/" UPDATE_BRANCH, true)
        chk.SetRequestHeader("User-Agent", UPDATE_REPO)
        chk.Send()
        SetTimer PollCheck, 300
    }
}

PollCheck() {
    global latestSha, latestMsg, updWhat, page
    static tries := 0
    try {
        if !chk.WaitForResponse(0) {
            if ++tries > 40
                SetTimer PollCheck, 0
            return
        }
        txt := chk.ResponseText
        if chk.Status = 200 && RegExMatch(txt, '"sha":\s*"(\w+)"', &a) && RegExMatch(txt, '"message":\s*"((?:[^"\\]|\\.)*)"', &m) {
            latestSha := a[1]
            latestMsg := StrReplace(StrSplit(m[1], "\n")[1], '\"', '"')
            MarkUpdate()
            updWhat := WhatsNew()
            if page = "updates"
                DrawMainBackdrop()
        }
    }
    SetTimer PollCheck, 0
}

MarkUpdate() {
    global updBtn
    if latestSha != "" && latestSha != LocalVersion() {
        try updTab.Text := Chr(0x21BB) "  Updates " Chr(0x25CF)
        if IsObject(updBtn) && !updBtn.note {
            updBtn.note := true
            RenderBtn(updBtn)
        }
    }
}

WhatsNew() {
    return latestMsg = "" ? "" : "Latest change on GitHub:`n" latestMsg
}

CapturePanic(ctl, *) {
    static busy := false
    if busy
        return
    busy := true
    global panicBusy := true
    SetBtnText(ctl, "Press a key...  (Esc cancels)")
    for hk in activeHK
        try Hotkey(hk, "Off")
    if panicKey != ""
        try Hotkey("$" panicKey, "Off")
    ih := InputHook("T8")
    ih.KeyOpt("{All}", "E")
    ih.KeyOpt("{LCtrl}{RCtrl}{LAlt}{RAlt}{LShift}{RShift}{LWin}{RWin}", "-E")
    ih.Start()
    ih.Wait()
    RegisterBinds()
    SetPanic(panicKey)
    if ih.EndReason = "EndKey" && ih.EndKey != "Escape" {
        pre := ""
        for c in ["^", "!", "+", "#"]
            pre .= InStr(ih.EndMods, c) ? c : ""
        SavePanic(pre ih.EndKey)
    }
    busy := false
    panicBusy := false
    Build()
}

NoAnim(hwnd) {
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 3, "int*", 1, "int", 4)
}

; Animate the banner, page backdrop, and overlay.
; Animate the banner, page backdrop, and overlay.
; Animation frame: banner, page backdrop, rows and the overlay.
AnimTick(now) {
    global motionTime, motionLast, lowPower, lastFrameAt, lastOvDraw, frameNo, g, rows, ov, ovW, ovH, ovScale, ovShown, fadeItems, page, rowSlideDone, AnimMs, AnimLowMs, modalOpen, animInterval, moving
    dt := motionLast ? Min(now - motionLast, 100) : 16
    motionLast := now
    motionTime += dt / 1000
    ; while dragging (or in low power mode) the ambient animation keeps running at a light cadence
    if (now - lastFrameAt < (moving || lowPower ? AnimLowMs : animInterval))
        return
    lastFrameAt := now
    q0 := 0
    DllCall("QueryPerformanceCounter", "int64*", &q0)
    frameNo += 1
    if g && WinActive("ahk_pid " DllCall("GetCurrentProcessId")) {    ; our drop-down counts too
        SceneRender()
        DrawBanner()
        DrawMainBackdrop()
        ; row cards slide in while the page transition runs
        if (page = "macros" && rows.Count && (!rowSlideDone || PageProgress() < 1)) {
            if (PageProgress() >= 1)
                rowSlideDone := true
            for name in rows
                RenderRow(name)
        }
    }
    if ov && fadeItems.Has("ov") && fadeItems["ov"].shown && (now - lastOvDraw >= (lowPower ? 120 : 33)) {
        lastOvDraw := now
        UpdateOverlayBackdrop(ovW, ovH, Round(50 * ovScale * dpi)
            , Round(38 * ovScale * dpi), ovShown)
    }
    ; keep the UI responsive on slower machines: stretch the frame interval when drawing is heavy
    q1 := 0
    DllCall("QueryPerformanceCounter", "int64*", &q1)
    cost := (q1 - q0) / 10000
    if (cost > animInterval * 0.6)
        animInterval := Min(62, animInterval + 4)
    else if (cost < animInterval * 0.3)
        animInterval := Max(AnimMs, animInterval - 1)
}
ToggleMotion(*) {
    global motion := !motion, lastFrameAt := 0
    SafeWrite(motion ? 1 : 0, "Theme", "motion")
    Build()
}

SetMainOpacityAtX(x) {
    global mainOpacity, mainAlpha, mf, g
    minX := 152, maxX := 396
    x := Max(minX, Min(maxX, x))
    opacity := Round(10 + 90 * (x - minX) / (maxX - minX))
    if opacity = mainOpacity
        return
    mainOpacity := opacity
    mainAlpha := Round(255 * mainOpacity / 100)
    mf.a := mainAlpha, mf.t := mainAlpha, mf.active := false
    WinSetTransparent(mainAlpha, "ahk_id " g.Hwnd)
    DrawMainBackdrop()
    SetTimer(SaveMainOpacity, -400)
}

SetOverlayOpacityAtX(x) {
    global ovAlpha
    minX := 152, maxX := 496
    x := Max(minX, Min(maxX, x))
    alpha := Round(255 * (x - minX) / (maxX - minX))
    if alpha = ovAlpha
        return
    ovAlpha := alpha
    DrawMainBackdrop()
    UpdateOverlay()
    SetTimer(SaveOverlayOpacity, -400)
}

SetPopupTimeAtX(x) {
    global toastTime
    minX := 152, maxX := 496
    x := Max(minX, Min(maxX, x))
    duration := Round((1000 + 19000 * (x - minX) / (maxX - minX)) / 100) * 100
    if duration = toastTime
        return
    toastTime := duration
    DrawMainBackdrop()
    SetTimer(SavePopupTime, -400)
}

SaveMainOpacity() {
    global mainOpacity
    SafeWrite(mainOpacity, "Theme", "mainOpacity")
}

SavePopupTime() {
    global toastTime
    SafeWrite(toastTime, "Options", "toastTime")
}

SaveOverlayOpacity() {
    global ovAlpha
    SafeWrite(ovAlpha, "Options", "ovAlpha")
}

DrawBanner() {
    global motionTime, running, banner, banSurf, cOvBg, cOvText, cOvMuted, cOvBorder, cCard, cOvBlue
    if !banner
        return
    static layer := 0, layerSig := ""
    w := 536, h := 53
    if (!IsObject(banSurf) || banSurf.pw != Round(w * dpi) || banSurf.ph != Round(h * dpi)) {
        RetireSurf(banSurf)
        banSurf := NewSurface(w, h)
    }
    ; the shade, logo and texts only change with the theme, the accent or the number of running macros
    sig := themeName "|" cOvBlue "|" dpi "|" running.Count
    if (sig != layerSig || !IsObject(layer)) {
        if !IsObject(layer)
            layer := NewLayer(w, h)
        else
            ClearLayer(layer)
        lg := layer.gr
        ; left-to-right shade keeps the title readable while the scenery stays visible on the right
        ScGradH(lg, 0, 0, w, h, ScCol(0xCC, cOvBg), ScCol(0x38, cOvBg))
        ; soft accent glow behind the logo tile
        FillEllipse(lg, ScCol(0x22, cOvBlue), 8, 4, 46, 46)
        RRGrad(lg, Argb(Lerp(cOvBlue, "FFFFFF", 0.30)), Argb(Lerp(cOvBlue, "000000", 0.12)), 16, 12, 30, 30, 9)
        Txt(lg, "ML", 0xFFFFFFFF, 16, 12, 30, 30, 12.5, 1, 1)
        Txt(lg, "Macro Launcher", Argb(cOvText), 56, 5, 250, 27, 17.5, 0, 1)
        Txt(lg, running.Count ? "Macros are running" : "Ready when you are", Argb(cOvMuted), 57, 29, 250, 17, 11)
        ; active macro counter pill
        pillX := 428, pillY := 13, pillW := 92, pillH := 26
        RR(lg, Argb(Lerp(cOvBorder, cOvBlue, running.Count ? 0.6 : 0.12)), pillX, pillY, pillW, pillH, 13)
        RR(lg, ScCol(0xEC, Lerp(cOvBg, cCard, 0.62)), pillX + 1, pillY + 1, pillW - 2, pillH - 2, 12)
        if running.Count
            FillEllipse(lg, ScCol(0x44, cOvBlue), pillX + 8.5, pillY + 7, 12, 12)
        if !running.Count
            FillEllipse(lg, ScCol(0x30, cOvBlue), pillX + 9.5, pillY + 8, 14, 10)
        FillEllipse(lg, Argb(running.Count ? cOvBlue : Lerp(cOvMuted, cOvBlue, 0.35)), pillX + 12, pillY + 9.5, 7, 7)
        Txt(lg, running.Count " active", Argb(running.Count ? cOvText : cOvMuted), pillX + 23, pillY, pillW - 29, pillH, 11, 0, 1)
        layerSig := sig
    }
    sc := SceneRender()
    SurfCopy(banSurf, 0, 0, banSurf.pw, banSurf.ph, sc, 0, 0)
    DllCall("gdiplus\GdipDrawImageRect", "ptr", banSurf.gr, "ptr", layer.bm, "float", 0, "float", 0, "float", w, "float", h)
    ShowSurface(banner.Hwnd, banSurf)
}

DrawMainBackdrop() {
    global bodyBg, bodyBgBmp, bodyBgH, page, motionTime, themeFx, bgSurf, cOvBg
    if !bodyBg
        return
    static layer := 0, layerSig := "", lw := 0, lh := 0
    w := 536, h := bodyBgH
    if (!IsObject(bgSurf) || bgSurf.h != h || bgSurf.pw != Round(w * dpi)) {
        RetireSurf(bgSurf)
        bgSurf := NewSurface(w, h)
    }
    sc := SceneRender()
    SurfCopy(bgSurf, 0, 0, bgSurf.pw, bgSurf.ph, sc, 0, Round(54 * dpi))
    ; Everything that only changes with the page state is kept in its own cached layer.
    sig := BackdropSig(h)
    if (sig != layerSig || !IsObject(layer) || lw != w || lh != h) {
        if (!IsObject(layer) || lw != w || lh != h) {
            RetireSurf(layer)
            layer := NewLayer(w, h)
        } else
            ClearLayer(layer)
        DrawBackdropContent(layer.gr, w, h)
        layerSig := sig, lw := w, lh := h
    }
    DllCall("gdiplus\GdipDrawImageRect", "ptr", bgSurf.gr, "ptr", layer.bm, "float", 0, "float", 0, "float", w, "float", h)
    if (fade := PageProgress()) < 1
        RR(bgSurf.gr, ScCol(Round(255 * (1 - fade)), cOvBg), 132, 0, 404, h, 1)
    ShowSurface(bodyBg.Hwnd, bgSurf)
    bodyBgBmp := 1
}

ReleaseOwnerBitmap(hwnd) {
    global mainBitmaps
    if mainBitmaps.Has(hwnd)
        mainBitmaps.Delete(hwnd)
}

MainDrawItem(wParam, lParam, msg, hwnd) {
    global mainBitmaps
    hwndOffset := A_PtrSize = 8 ? 24 : 20
    itemHwnd := NumGet(lParam, hwndOffset, "ptr")
    s := mainBitmaps.Get(itemHwnd, "")
    if !IsObject(s)
        return
    hdcOffset := hwndOffset + A_PtrSize
    hdc := NumGet(lParam, hdcOffset, "ptr")
    rectOffset := hdcOffset + A_PtrSize
    left := NumGet(lParam, rectOffset, "int")
    top := NumGet(lParam, rectOffset + 4, "int")
    width := Min(NumGet(lParam, rectOffset + 8, "int") - left, s.pw)
    height := Min(NumGet(lParam, rectOffset + 12, "int") - top, s.ph)
    DllCall("BitBlt", "ptr", hdc, "int", left, "int", top, "int", width, "int", height, "ptr", s.dc, "int", 0, "int", 0, "uint", 0x00CC0020)
    return 1
}
; ===============================================================
;  Toggle sounds (generated here, played without blocking)
; ===============================================================

SoundSet() {
    ; notes: [frequency, start ms]; then length ms, fade speed, pitch slide, overtone
    static list := [
        {name: "Chime",    n: [[523, 0], [784, 75]], len: 300, fade: 13, slide: 0, over: 0.05},
        {name: "Glass",    n: [[880, 0], [1175, 60]], len: 280, fade: 16, slide: 0, over: 0.03},
        {name: "Harp",     n: [[392, 0], [494, 55], [587, 110]], len: 300, fade: 14, slide: 0, over: 0.08},
        {name: "Marimba",  n: [[392, 0], [587, 80]], len: 220, fade: 20, slide: 0, over: 0.15},
        {name: "Bubble",   n: [[320, 0]], len: 140, fade: 22, slide: 7, over: 0},
        {name: "Droplet",  n: [[600, 0]], len: 150, fade: 26, slide: 4, over: 0},
        {name: "Pop",      n: [[260, 0]], len: 90, fade: 40, slide: 5, over: 0},
        {name: "Soft tap", n: [[220, 0]], len: 80, fade: 50, slide: -3, over: 0.05}
    ]
    return list
}

SoundBuffer(on) {
    static cache := Map()
    id := soundName "|" on "|" soundVol
    if !cache.Has(id)
        cache[id] := MakeWav(on)
    return cache[id]
}

; build the sounds ahead of time so the first toggle doesn't stutter
PrepareSounds() {
    if soundVol {
        SoundBuffer(true)
        SoundBuffer(false)
    }
}

PlayToggle(on) {
    if !soundVol
        return
    DllCall("winmm\PlaySoundW", "ptr", SoundBuffer(on), "ptr", 0, "uint", 0x7)
    SetTimer PrepareSounds, -400
}

MakeWav(on) {
    snd := SoundSet()[1]
    for item in SoundSet() {
        if item.name = soundName
            snd := item
    }
    rate := 22050, total := 0
    for note in snd.n
        total := Max(total, note[2] + snd.len)
    count := Round(total * rate / 1000)
    b := Buffer(44 + count * 2, 0)
    StrPut("RIFF", b, 4, "CP0"), NumPut("uint", 36 + count * 2, b, 4)
    StrPut("WAVEfmt ", b.Ptr + 8, 8, "CP0")
    NumPut("uint", 16, "ushort", 1, "ushort", 1, "uint", rate, "uint", rate * 2, "ushort", 2, "ushort", 16, b, 16)
    StrPut("data", b.Ptr + 36, 4, "CP0"), NumPut("uint", count * 2, b, 40)
    vol := (soundVol / 100) ** 2 * 10000
    Loop count {
        t := (A_Index - 1) / rate, v := 0
        for i, note in snd.n {
            u := t - note[2] / 1000
            if u < 0 || u > snd.len / 1000
                continue
            f := on ? note[1] : snd.n[snd.n.Length - i + 1][1] * 0.8
            phase := 6.28318 * f * (u + snd.slide * u * u / 2)
            ; soft start and soft end, no clicks
            env := Min(1, u / 0.015) * Exp(-u * snd.fade) * Min(1, (snd.len / 1000 - u) / 0.03)
            v += (Sin(phase) + snd.over * Sin(phase * 2)) * env
        }
        NumPut("short", Round(Max(-32000, Min(32000, v * vol))), b, 42 + A_Index * 2)
    }
    return b
}

SetVolumeAtX(x) {
    global soundVol := Round(Max(0, Min(1, (x - 152) / 344)) * 100)
    DrawMainBackdrop()
}

SoundPage(X, top) {
    global soundBtn
    g.SetFont("s10 norm c" cOvText, "Segoe UI")
    AddBtn("Sounds: " (toggleSound ? "on" : "off"), X + 20, top + 48, CycleOption.Bind("toggleSound"), 360)
    soundBtn := AddBtn("Sound:  " soundName "  " Chr(0x25BE), X + 20, top + 94, SoundMenu, 360)
    AddBtn("Test on", X + 20, top + 202, (*) => PlayToggle(true), 176)
    AddBtn("Test off", X + 204, top + 202, (*) => PlayToggle(false), 176)
}

; drop-down that unrolls under the button
SoundMenu(*) {
    global sndMenu, sndTimer, sndHovers, soundBtn
    SoundMenuClose()
    if !IsObject(soundBtn)
        return
    WinGetPos(&x, &y, &w, &h, soundBtn.Hwnd)
    menu := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +Owner" g.Hwnd)
    menu.BackColor := cCard
    DwmStyle(menu.Hwnd)
    menu.SetFont("s10 c" cOvText, "Segoe UI")
    row := Round(32 * dpi), list := SoundSet()
    for i, item in list {
        picked := item.name = soundName
        base := picked ? cCardHover : cCard
        c := menu.Add("Text", "x4 y" (4 + (i - 1) * row) " w" (w - 8) " h" (row - 2) " 0x200 Center Background" base
            , (picked ? Chr(0x266A) "  " : "") item.name)
        c.OnEvent("Click", PickSound.Bind(item.name))
        extraHover[c.Hwnd] := {enter: BtnColor.Bind(c, Lerp(base, cOvBlue, 0.45)), leave: BtnColor.Bind(c, base)}
        sndHovers.Push(c.Hwnd)
    }
    full := list.Length * row + 8, born := A_TickCount, topY := y + h + 4
    RoundWindow(menu.Hwnd, Lerp(cOvBorder, cOvBg, 0.35))
    sndMenu := menu
    menu.OnEvent("Escape", (*) => SoundMenuClose())
    WinSetTransparent(0, menu.Hwnd)
    menu.Show("x" x " y" topY " w" w " h1")
    Step() {
        if !IsObject(sndMenu) || !WinExist("ahk_id " sndMenu.Hwnd) {
            SoundMenuClose()
            return
        }
        m := sndMenu
        if !WinActive("ahk_id " m.Hwnd) {    ; clicking anywhere else closes the list
            SoundMenuClose()
            return
        }
        p := Min(1, (A_TickCount - born) / 220)
        try {
            ; unrolls with a small bounce while fading in
            m.Move(, topY, , Max(1, Round(full * EaseBack(p))))
            WinSetTransparent(Round(250 * Ease(p)), m.Hwnd)
        } catch {
            SoundMenuClose()
            return
        }
        if p >= 1    ; done unrolling: drop to a lazy focus check instead of spinning at 15 ms
            SetTimer(Step, 70)
    }
    PickSound(name, *) {
        global soundName := name
        SafeWrite(name, "Options", "soundName")
        SoundMenuClose()
        PlayToggle(true)
        Build()
    }
    sndTimer := Step
    SetTimer Step, 15
}

SoundMenuClose() {
    global sndMenu, sndTimer, sndHovers
    if sndTimer
        try SetTimer(sndTimer, 0)
    sndTimer := ""
    for h in sndHovers
        if extraHover.Has(h)
            extraHover.Delete(h)
    sndHovers := []
    if (IsObject(sndMenu) || sndMenu != "") {
        m := sndMenu
        sndMenu := ""
        try m.Destroy()
    }
    sndMenu := ""
}

; ===============================================================
;  Wobbly drag: the real window trails the cursor on a spring
;  (no screenshots, no ghost window - animations keep running)
; ===============================================================

MoveStart(wParam, lParam, msg, hwnd) {
    global moving
    moving := true
}

MoveEnd(wParam, lParam, msg, hwnd) {
    global moving, lastFrameAt
    moving := false
    lastFrameAt := 0
}

WobbleStart(wParam, lParam, msg, hwnd) {
    global wob, wobbly, g
    if !wobbly || !g || hwnd != g.Hwnd
        return
    WobbleEnd()
    wx := 0, wy := 0
    try WinGetPos(&wx, &wy, , , "ahk_id " hwnd)
    wob := {hwnd: hwnd, x: wx + 0.0, y: wy + 0.0, tx: wx + 0.0, ty: wy + 0.0, vx: 0.0, vy: 0.0
        , last: A_TickCount, moved: A_TickCount, released: 0, px: wx, py: wy}
    SetTimer WobbleTick, 16
}

; WM_MOVING: Windows asks where the window should go - answer with the spring position
WobbleMoving(wParam, lParam, msg, hwnd) {
    global wob
    if !IsObject(wob) || hwnd != wob.hwnd
        return
    o := wob
    tx := NumGet(lParam, 0, "int"), ty := NumGet(lParam, 4, "int")
    o.tx := tx + 0.0, o.ty := ty + 0.0, o.moved := A_TickCount, o.released := 0
    WobbleSpring(o, A_TickCount)
    dx := Round(o.x) - tx, dy := Round(o.y) - ty
    if dx || dy
        NumPut("int", tx + dx, "int", ty + dy
            , "int", NumGet(lParam, 8, "int") + dx, "int", NumGet(lParam, 12, "int") + dy, "ptr", lParam)
    ; returning nothing lets DefWindowProc move the window to the adjusted rectangle
}

WobbleRelease(wParam, lParam, msg, hwnd) {
    global wob
    if IsObject(wob) && hwnd = wob.hwnd && !wob.released
        wob.released := A_TickCount
}

WobbleSpring(o, now) {
    dt := Min(48, Max(1, now - o.last)) / 1000
    o.last := now
    Loop 3 {
        h := dt / 3
        o.vx += ((o.tx - o.x) * 200 - o.vx * 21) * h
        o.vy += ((o.ty - o.y) * 200 - o.vy * 21) * h
        o.x += o.vx * h, o.y += o.vy * h
        ; like a soft rubber band: never trail the cursor by more than 38 px
        ex := o.tx - o.x, ey := o.ty - o.y
        el := Sqrt(ex * ex + ey * ey)
        if el > 38 {
            k := 38 / el
            o.x := o.tx - ex * k, o.y := o.ty - ey * k
        }
    }
}

WobbleTick() {
    global wob
    if !IsObject(wob) {
        SetTimer WobbleTick, 0
        return
    }
    o := wob, now := A_TickCount
    ; safety net: the drag loop ended without telling us
    if !o.released && !GetKeyState("LButton", "P") && now - o.moved > 200
        o.released := now
    WobbleSpring(o, now)
    nx := Round(o.x), ny := Round(o.y)
    if nx != o.px || ny != o.py {
        o.px := nx, o.py := ny
        try DllCall("SetWindowPos", "ptr", o.hwnd, "ptr", 0, "int", nx, "int", ny, "int", 0, "int", 0, "uint", 0x15)
    }
    if o.released {
        settled := Abs(o.tx - o.x) + Abs(o.ty - o.y) < 0.6 && Abs(o.vx) + Abs(o.vy) < 12
        if settled || now - o.released > 900
            WobbleEnd()
    }
}

WobbleEnd(*) {
    global wob
    if !IsObject(wob)
        return
    wob := ""
    SetTimer WobbleTick, 0
}

; ===============================================================
;  Layered rendering helpers
;  - the animated scenery is rendered once per scene frame and shared
;  - static page / banner / row content lives in cached transparent layers
;  - a reusable scratch surface composes the two before the HBITMAP step
; ===============================================================

SolidBrush(col) {
    static slots := []
    if !slots.Length {
        Loop 256
            slots.Push({col: "", br: 0})
    }
    s := slots[(col & 0xFF) + 1]
    if (s.col != col) {
        if s.br
            DllCall("gdiplus\GdipDeleteBrush", "ptr", s.br)
        br := 0
        DllCall("gdiplus\GdipCreateSolidFill", "uint", col, "ptr*", &br)
        s.col := col, s.br := br
    }
    return s.br
}

; ARGB canvas in logical (unscaled) units. Text uses greyscale anti-aliasing so it
; blends cleanly when the layer is drawn over the animated scenery.
; ARGB canvas in logical (unscaled) units. Text uses ClearType so it stays crisp when
; the layer is drawn over the animated scenery.
NewLayer(w, h) {
    bm := 0, gr := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", Round(w * dpi), "int", Round(h * dpi), "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
    DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
    DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
    DllCall("gdiplus\GdipSetInterpolationMode", "ptr", gr, "int", 5)
    DllCall("gdiplus\GdipScaleWorldTransform", "ptr", gr, "float", dpi, "float", dpi, "int", 0)
    DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", 0)
    return {bm: bm, gr: gr, w: w, h: h}
}

FreeLayer(l) {
    if !IsObject(l)
        return
    if l.gr
        DllCall("gdiplus\GdipDeleteGraphics", "ptr", l.gr)
    if l.bm
        DllCall("gdiplus\GdipDisposeImage", "ptr", l.bm)
    l.gr := 0, l.bm := 0
}

ClearLayer(l) {
    DllCall("gdiplus\GdipGraphicsClear", "ptr", l.gr, "uint", 0)
}

; ---------------- Persistent DIB surfaces ----------------
; A 32-bit top-down DIB wrapped by a GDI+ bitmap: GDI+ draws straight into the pixels GDI
; blits to the window, so animation frames need no HBITMAP conversion or scratch copies.
NewSurface(w, h) {
    pw := Max(1, Round(w * dpi)), ph := Max(1, Round(h * dpi))
    bi := Buffer(40, 0)
    NumPut("uint", 40, "int", pw, "int", -ph, "ushort", 1, "ushort", 32, "uint", 0, "uint", pw * ph * 4, bi)
    dc := DllCall("CreateCompatibleDC", "ptr", 0, "ptr")
    bits := 0
    hb := DllCall("CreateDIBSection", "ptr", dc, "ptr", bi, "uint", 0, "ptr*", &bits, "ptr", 0, "uint", 0, "ptr")
    oldb := DllCall("SelectObject", "ptr", dc, "ptr", hb, "ptr")
    bm := 0, gr := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", pw, "int", ph, "int", pw * 4, "int", 0x26200A, "ptr", bits, "ptr*", &bm)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
    DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
    DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
    DllCall("gdiplus\GdipSetInterpolationMode", "ptr", gr, "int", 5)
    DllCall("gdiplus\GdipScaleWorldTransform", "ptr", gr, "float", dpi, "float", dpi, "int", 0)
    return {dc: dc, hb: hb, oldb: oldb, bits: bits, bm: bm, gr: gr, w: w, h: h, pw: pw, ph: ph, sig: ""}
}

FreeSurface(s) {
    if !IsObject(s)
        return
    if s.gr
        DllCall("gdiplus\GdipDeleteGraphics", "ptr", s.gr)
    if s.bm
        DllCall("gdiplus\GdipDisposeImage", "ptr", s.bm)
    s.gr := 0, s.bm := 0
    if s.dc {
        if s.oldb
            DllCall("SelectObject", "ptr", s.dc, "ptr", s.oldb, "ptr")
        DllCall("DeleteDC", "ptr", s.dc)
        if s.hb
            DllCall("DeleteObject", "ptr", s.hb)
        s.dc := 0
    }
}

FreeSurf(s) {
    if !IsObject(s)
        return
    if s.HasOwnProp("dc")
        FreeSurface(s)
    else
        FreeLayer(s)
}

; Surfaces that are still referenced by the outgoing page are freed once it is gone
RetireSurf(s) {
    global retiredSurfs
    if IsObject(s)
        retiredSurfs.Push(s)
}

FlushRetired() {
    global retiredSurfs
    for s in retiredSurfs
        FreeSurf(s)
    retiredSurfs := []
}

; GDI copy between surface pixels (device pixels)
SurfCopy(dst, dx, dy, dw, dh, src, sx, sy) {
    DllCall("gdiplus\GdipFlush", "ptr", dst.gr, "int", 1)
    DllCall("gdiplus\GdipFlush", "ptr", src.gr, "int", 1)
    DllCall("BitBlt", "ptr", dst.dc, "int", dx, "int", dy, "int", dw, "int", dh, "ptr", src.dc, "int", sx, "int", sy, "uint", 0x00CC0020)
}

; Hands a finished surface to an owner-drawn control and repaints it
; Paints a finished surface straight into the control, skipping the paint-message round trip
ShowSurface(hwnd, s) {
    global mainBitmaps
    DllCall("gdiplus\GdipFlush", "ptr", s.gr, "int", 1)
    mainBitmaps[hwnd] := s
    hdc := DllCall("GetDC", "ptr", hwnd, "ptr")
    if !hdc
        return
    DllCall("BitBlt", "ptr", hdc, "int", 0, "int", 0, "int", s.pw, "int", s.ph, "ptr", s.dc, "int", 0, "int", 0, "uint", 0x00CC0020)
    DllCall("ReleaseDC", "ptr", hwnd, "ptr", hdc)
}

; Static theme artwork for the whole window (cached per theme / accent / size)
StillScene() {
    global sceneStill, themeFx, cOvBlue, cOvBg, bodyBgH
    h := 54 + bodyBgH
    if (!IsObject(sceneStill) || sceneStill.h != h || sceneStill.pw != Round(536 * dpi)) {
        if IsObject(sceneStill)
            FreeSurface(sceneStill)
        sceneStill := NewSurface(536, h)
        sceneStill.sig := ""
    }
    bsig := themeFx "|" cOvBlue "|" cOvBg "|" h "|" dpi
    if (sceneStill.sig != bsig) {
        DllCall("gdiplus\GdipGraphicsClear", "ptr", sceneStill.gr, "uint", Argb(cOvBg))
        DrawScene(sceneStill.gr, themeFx, 0, 0, 536, h, cOvBlue, 0, "base")
        DllCall("gdiplus\GdipFlush", "ptr", sceneStill.gr, "int", 1)
        sceneStill.sig := bsig
    }
    return sceneStill
}

; One animation frame of the ambient scenery: cached static artwork + moving theme parts,
; drifting glows and sparkles. Shared by the banner, the page backdrop and the row cards.
SceneRender() {
    global sceneSurf, themeFx, cOvBlue, cOvBg, bodyBgH, motionTime, motion, cStar
    base := StillScene()
    h := base.h
    fsig := base.sig "|" (motion ? Format("{:.4f}", motionTime) : "still")
    if (IsObject(sceneSurf) && sceneSurf.sig = fsig && sceneSurf.h = h && sceneSurf.pw = base.pw)
        return sceneSurf
    if (!IsObject(sceneSurf) || sceneSurf.h != h || sceneSurf.pw != base.pw) {
        if IsObject(sceneSurf)
            FreeSurface(sceneSurf)
        sceneSurf := NewSurface(536, h)
    }
    SurfCopy(sceneSurf, 0, 0, sceneSurf.pw, sceneSurf.ph, base, 0, 0)
    g2 := sceneSurf.gr
    animT := motion ? motionTime : 0.35
    DrawScene(g2, themeFx, 0, 0, 536, h, cOvBlue, animT, "anim")
    tint := Integer("0x" cOvBlue)
    at := motion ? animT : 0
    ; drifting glows and specks over the header
    t := at * 0.53
    Loop 3 {
        i := A_Index
        cx := 90 + (i - 1) * 180 + 70 * Sin(t * (0.5 + i * 0.17) + i * 2)
        cy := 30 + 18 * Cos(t * 0.7 + i)
        Loop 6 {
            rad := 12 + A_Index * 11
            FillEllipse(g2, 0x07000000 | tint, cx - rad, cy - rad, rad * 2, rad * 2)
        }
    }
    Loop 10 {
        px := Mod(A_Index * 57 + t * (6 + A_Index), 536)
        py := 26 + 20 * Sin(t * 0.8 + A_Index * 1.7)
        FillEllipse(g2, 0x55000000 | tint, px, py, 3, 3)
    }
    ; soft accent glows and sparse stars for the content area
    tb := at * 1.9
    for i, glow in [[310, 78, 118], [495, 254, 92], [205, 326, 72]] {
        cx := glow[1] + 20 * Sin(tb + i * 1.4)
        cy := glow[2] + 14 * Cos(tb * 0.75 + i * 1.2) + 54
        Loop 7 {
            lv := 8 - A_Index
            rad := glow[3] * lv / 7
            alpha := Round((2 + (8 - lv) * 0.65) * (0.82 + 0.18 * Sin(tb * 0.65 + i)))
            FillEllipse(g2, (alpha << 24) | tint, cx - rad, cy - rad, rad * 2, rad * 2)
        }
    }
    if InStr("|starlight|nebula|meteor|aurora|snow|", "|" themeFx "|") {
        for i, star in [[150, 48], [208, 122], [298, 187], [390, 66], [480, 142]
            , [170, 258], [265, 304], [356, 222], [450, 338], [510, 278]
            , [235, 366], [405, 382]] {
            phase := tb * 0.7 + i * 1.3
            x := star[1] + 3 * Sin(phase * 0.5)
            y := star[2] + 2.5 * Cos(phase * 0.6) + 54
            haloAlpha := Round(36 + 10 * Sin(phase))
            pointAlpha := Round(145 + 25 * Sin(phase))
            FillEllipse(g2, (haloAlpha << 24) | tint, x - 3, y - 3, 6, 6)
            FillEllipse(g2, (pointAlpha << 24) | cStar, x - 0.8, y - 0.8, 1.6, 1.6)
        }
    }
    DllCall("gdiplus\GdipFlush", "ptr", g2, "int", 1)
    sceneSurf.sig := fsig
    return sceneSurf
}

; Static page backdrop (static scenery + scrims) used behind the row cards
BackdropScrim(w, h) {
    static s := 0, sig := ""
    global themeFx, cOvBlue
    k := themeFx "|" cOvBlue "|" cOvBg "|" w "|" h "|" dpi
    if (sig = k && IsObject(s))
        return s
    if IsObject(s)
        FreeSurface(s)
    base := StillScene()
    s := NewSurface(w, h)
    SurfCopy(s, 0, 0, s.pw, s.ph, base, 0, Round(54 * dpi))
    ScrimFill(s.gr, w, h)
    DllCall("gdiplus\GdipFlush", "ptr", s.gr, "int", 1)
    sig := k
    return s
}

ScrimFill(gr, w, h) {
    global cOvBg
    ScGradCol(gr, 0, 0, w, h, ScCol(0x9A, cOvBg), ScCol(0x66, cOvBg))
    ScGradCol(gr, 0, 0, 124, h, ScCol(0x52, cOvBg), ScCol(0x30, cOvBg))
}
; Signature of everything the static part of the page backdrop depends on
; Signature of everything the static part of the page backdrop depends on
BackdropSig(h) {
    global page, themeName, themeFx, cOvBlue, noMacros, mainOpacity, ovAlpha, toastTime
        , updateVersion, updStatus, updWhat, logs, soundVol, motion, motionTime, themeHover, panicKey
    sig := page "|" themeName "|" themeFx "|" cOvBlue "|" h "|" dpi "|" (motion ? 1 : 0) "|" (noMacros ? 1 : 0) "|" panicKey
    sig .= "|" popKey Round(PopAmount(popKey) * 20) "|" sliderDragging sliderDragTarget
    if page = "settings"
        sig .= "|" mainOpacity
    else if page = "options"
        sig .= "|" toastTime "|" ovAlpha
    else if page = "sound"
        sig .= "|" soundVol
    else if page = "themes"
        sig .= "|" (motion ? Floor(motionTime * 3) : 0) "|" themeHover
    else if page = "updates"
        sig .= "|" updateVersion "|" updStatus "|" updWhat
    else if page = "activity" {
        sig .= "|" logs.Length
        Loop Min(7, logs.Length) {
            e := logs[A_Index]
            sig .= "|" e.tm e.name e.note e.on
        }
    }
    return sig
}

; Static page content drawn on a transparent layer above the animated backdrop
; Static page content drawn on a transparent layer above the animated scenery
DrawBackdropContent(gr, w, h) {
    global page, noMacros, bodyBgH, mainOpacity, ovAlpha, toastTime, updateVersion, updStatus, updWhat, cOvBlue, soundVol, panicKey, themeHover
    ; translucent scrims keep every page readable while the theme scenery stays visible underneath
    ScrimFill(gr, w, h)
    ; sidebar footer: panic key reminder
    py := h - 60
    RR(gr, ScCol(0x34, cOvBorder), 12, py, 100, 46, 11)
    RRGrad(gr, ScCol(0x9C, Lerp(cCard, cOvBg, 0.35)), ScCol(0x80, Lerp(cCard, cOvBg, 0.52)), 13, py + 1, 98, 44, 10)
    Txt(gr, "PANIC KEY", Argb(Lerp(cOvMuted, cOvBg, 0.08)), 13, py + 6, 98, 14, 9.2, 1, 1)
    Txt(gr, KeyDisplay(panicKey) = "" ? "Not set" : KeyDisplay(panicKey), Argb(cOvMuted), 13, py + 20, 98, 20, 10.5, 1, 1)
    uiScale := 1.25
    if page = "macros" && noMacros {
        ; welcome card shown until the first macro is added
        px := 148, py2 := 56, pw := 376, ph := 200
        RR(gr, 0x20000000, px, py2 + 4, pw, ph, 16)
        RR(gr, ScCol(0x98, Lerp(cOvBorder, cOvBg, 0.25)), px, py2, pw, ph, 16)
        RRGrad(gr, ScCol(0xE4, Lerp(cCard, cOvBg, 0.08)), ScCol(0xD4, Lerp(cCard, cOvBg, 0.30)), px + 1, py2 + 1, pw - 2, ph - 2, 15)
        RR(gr, 0x16FFFFFF, px + 16, py2 + 1, pw - 32, 1, 0.5)
        cx := px + pw / 2
        FillEllipse(gr, ScCol(0x1E, cOvBlue), cx - 42, py2 + 16, 84, 84)
        RRGrad(gr, Argb(Lerp(cOvBlue, "FFFFFF", 0.20)), Argb(cOvBlue), cx - 26, py2 + 26, 52, 52, 16)
        ScPoly(gr, 0xFFFFFFFF, [cx - 7, py2 + 39, cx - 7, py2 + 65, cx + 15, py2 + 52])
        Txt(gr, "No macros yet", Argb(cOvText), px, py2 + 98, pw, 26, 16, 1, 1)
        Txt(gr, "Drag .ahk or .exe files onto this window."
            , Argb(cOvMuted), px + 20, py2 + 128, pw - 40, 20, 11, 1)
        Txt(gr, "Then click a macro to toggle it."
            , Argb(cOvMuted), px + 20, py2 + 148, pw - 40, 20, 11, 1)
        Txt(gr, "Right-click a macro to set its hotkey."
            , Argb(cOvMuted), px + 20, py2 + 168, pw - 40, 20, 11, 1)
    } else if page = "macros" {
        FillEllipse(gr, Argb(cOvBlue), 150, h - 80.5, 5, 5)
        Txt(gr, "Click: toggle  -  Right-click: hotkey  -  Drop: add", Argb(cOvMuted), 163, h - 92, 250, 28, 11)
    } else if page = "settings" {
        SectionPanel(gr, 132, 6, 392, 84)
        SectionPanel(gr, 132, 100, 392, 82)
        SectionPanel(gr, 132, 192, 392, 82)
        SectionPanel(gr, 132, 280, 392, 44)
        SectionPanel(gr, 132, 330, 392, 56)
        accentColors := ["1E88D4", "7C5CFC", "17A673", "E0567A", "D9822B"]
        for i, hex in accentColors {
            swatchX := 162 + (i - 1) * 48
            state := ScaleAround(gr, swatchX, 64, 1 + 0.22 * PopAmount(hex))
            FillEllipse(gr, ScCol(0x50, cOvBg), swatchX - 19, 45, 38, 38)
            FillEllipse(gr, Argb(hex), swatchX - 17, 47, 34, 34)
            FillEllipse(gr, ScCol(0x38, Lerp(hex, "FFFFFF", 0.45)), swatchX - 12, 50, 12, 8)
            if hex = cOvBlue {
                EllipseStroke(gr, 0xFFFFFFFF, swatchX - 18.5, 45.5, 37, 37, 2)
                DrawCheck(gr, swatchX, 64)
            }
            DllCall("gdiplus\GdipRestoreGraphics", "ptr", gr, "uint", state)
        }
        Txt(gr, "Accent color", Argb(cOvText), 144, 14, 300, 24, 12, 0, 1)
        Txt(gr, "In-game overlay", Argb(cOvText), 144, 108, 300, 24, 12, 0, 1)
        Txt(gr, "Panic key (stops every macro)", Argb(cOvText), 144, 200, 360, 24, 12, 0, 1)
        Txt(gr, "Main menu opacity", Argb(cOvMuted), 144, 338, 150, 22, 11)
        Txt(gr, "10 - 100", Argb(Lerp(cOvMuted, cOvBg, 0.30)), 250, 339, 140, 20, 9)
        Txt(gr, mainOpacity "%", Argb(cOvBlue), 410, 338, 48, 22, 11, 2, 1)
        DrawSlider(gr, 152, 370, 244, (mainOpacity - 10) / 90)
    } else if page = "options" {
        SectionPanel(gr, 132, 6, 392, 374)
        Txt(gr, "Options", Argb(cOvText), 144, 14, 300, 24, 12, 0, 1)
        Txt(gr, "Popup time", Argb(cOvMuted), 144, 128, 220, 22, 11)
        Txt(gr, Round(toastTime / 1000, 1) " s", Argb(cOvBlue), 456, 128, 48, 22, 11, 2, 1)
        DrawSlider(gr, 152, 156, 344, (toastTime - 1000) / 19000)
        Txt(gr, "Overlay opacity", Argb(cOvMuted), 144, 174, 220, 22, 11)
        Txt(gr, Round(ovAlpha / 255 * 100) "%", Argb(cOvBlue), 456, 174, 48, 22, 11, 2, 1)
        DrawSlider(gr, 152, 206, 344, ovAlpha / 255)
        RR(gr, ScCol(0x22, cOvBorder), 144, 350, 368, 1, 0.5)
        Txt(gr, "Springy drag: the window follows the cursor on a soft spring.", Argb(Lerp(cOvMuted, cOvBg, 0.04)), 144, 357, 372, 18, 10.5)
    } else if page = "sound" {
        SectionPanel(gr, 132, 6, 392, 250)
        Txt(gr, "Toggle sounds", Argb(cOvText), 144, 14, 300, 24, 12, 0, 1)
        Txt(gr, "Volume", Argb(cOvMuted), 144, 140, 220, 22, 11)
        Txt(gr, soundVol "%", Argb(cOvBlue), 456, 140, 48, 22, 11, 2, 1)
        DrawSlider(gr, 152, 172, 344, soundVol / 100)
        Txt(gr, "Pick a sound, set the level, then preview it with the buttons below.", Argb(Lerp(cOvMuted, cOvBg, 0.05)), 144, 265, 372, 20, 10.5)
    } else if page = "themes" {
        DrawThemePage(gr)
    } else if page = "updates" {
        SectionPanel(gr, 132, 6, 392, 182)
        if updWhat != ""
            SectionPanel(gr, 132, 194, 392, 100)
        Txt(gr, "Updates", Argb(cOvText), 144, 14, 360, 24, 12, 0, 1)
        Txt(gr, "Installed version", Argb(cOvMuted), 144, 46, 160, 22, 11)
        RR(gr, ScCol(0x40, cOvBlue), 300, 43, 72, 24, 12)
        RR(gr, ScCol(0xD8, Lerp(cCard, cOvBg, 0.12)), 301, 44, 70, 22, 11)
        Txt(gr, updateVersion, Argb(cOvText), 300, 43, 72, 24, 10.5, 1, 1)
        Txt(gr, updStatus, Argb(cOvMuted), 144, 78, 370, 56, 11)
        Txt(gr, updWhat, Argb(cOvMuted), 144, 200, 370, 80, 11)
    } else if page = "activity" {
        DrawActivity(gr)
    }
}

; Rounded rectangle filled with a vertical gradient (colours are full ARGB values)
RRGrad(gr, cTop, cBot, x, y, w, h, rad) {
    path := 0, d := rad * 2, br := 0
    DllCall("gdiplus\GdipCreatePath", "int", 0, "ptr*", &path)
    for a in [[x, y, 180], [x + w - d, y, 270], [x + w - d, y + h - d, 0], [x, y + h - d, 90]]
        DllCall("gdiplus\GdipAddPathArc", "ptr", path, "float", a[1], "float", a[2], "float", d, "float", d, "float", a[3], "float", 90)
    DllCall("gdiplus\GdipClosePathFigure", "ptr", path)
    p1 := ScPoints([x, y]), p2 := ScPoints([x, y + h])
    DllCall("gdiplus\GdipCreateLineBrush", "ptr", p1, "ptr", p2, "uint", cTop, "uint", cBot, "int", 3, "ptr*", &br)
    DllCall("gdiplus\GdipFillPath", "ptr", gr, "ptr", br, "ptr", path)
    DllCall("gdiplus\GdipDeleteBrush", "ptr", br)
    DllCall("gdiplus\GdipDeletePath", "ptr", path)
}

ScGradCol(gr, x, y, w, h, cTop, cBot) {
    br := 0, p1 := ScPoints([x, y]), p2 := ScPoints([x, y + h])
    DllCall("gdiplus\GdipCreateLineBrush", "ptr", p1, "ptr", p2, "uint", cTop, "uint", cBot, "int", 3, "ptr*", &br)
    DllCall("gdiplus\GdipFillRectangle", "ptr", gr, "ptr", br, "float", x, "float", y, "float", w, "float", h)
    DllCall("gdiplus\GdipDeleteBrush", "ptr", br)
}

ScGradH(gr, x, y, w, h, cLeft, cRight) {
    br := 0, p1 := ScPoints([x, y]), p2 := ScPoints([x + w, y])
    DllCall("gdiplus\GdipCreateLineBrush", "ptr", p1, "ptr", p2, "uint", cLeft, "uint", cRight, "int", 3, "ptr*", &br)
    DllCall("gdiplus\GdipFillRectangle", "ptr", gr, "ptr", br, "float", x, "float", y, "float", w, "float", h)
    DllCall("gdiplus\GdipDeleteBrush", "ptr", br)
}

EllipseStroke(gr, col, x, y, w, h, width) {
    pen := 0
    DllCall("gdiplus\GdipCreatePen1", "uint", col, "float", width, "int", 2, "ptr*", &pen)
    DllCall("gdiplus\GdipDrawEllipse", "ptr", gr, "ptr", pen, "float", x, "float", y, "float", w, "float", h)
    DllCall("gdiplus\GdipDeletePen", "ptr", pen)
}

; Slim modern slider: rounded trough, accent fill and a soft two-tone thumb
DrawSlider(gr, x, y, w, frac) {
    global cOvBlue
    frac := Max(0, Min(1, frac))
    px := x + w * frac
    RR(gr, ScCol(0xC0, Lerp(cOvBg, cOvBorder, 0.30)), x, y - 2, w, 4, 2)
    if (frac > 0)
        RR(gr, Argb(cOvBlue), x, y - 2, Max(4, px - x), 4, 2)
    held := sliderDragging && y = Map("main", 370, "popupTime", 156, "overlay", 206, "volume", 172).Get(sliderDragTarget, 0)
    state := ScaleAround(gr, px, y, held ? 1.35 : 1)
    FillEllipse(gr, 0x30000000, px - 8, y - 7, 16, 16)
    FillEllipse(gr, Argb(cOvBlue), px - 7, y - 7, 14, 14)
    FillEllipse(gr, Argb(Lerp(cOvBlue, "FFFFFF", 0.6)), px - 3, y - 3, 6, 6)
    DllCall("gdiplus\GdipRestoreGraphics", "ptr", gr, "uint", state)
}
