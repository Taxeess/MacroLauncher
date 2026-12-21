#Requires AutoHotkey v2.0
#SingleInstance Force

; ---------------------------------------------------------------
; Macro Launcher (navy theme) + in-game overlay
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
storedOpacity := Integer(IniRead(iniFile, "Theme", "mainOpacity", "100"))
mainOpacity := storedOpacity >= 95 && storedOpacity <= 100 ? storedOpacity : 100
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
mainBitmaps := Map()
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
noMacros := false
opacityDragging := false
latestSha := "", latestMsg := "", chk := ""
panicKey := IniRead(iniFile, "Panic", "key", "^!End")
ApplyAccent(IniRead(iniFile, "Theme", "accent", "1E88D4"))

ahkExe := A_IsCompiled ? A_ProgramFiles "\AutoHotkey\v2\AutoHotkey64.exe" : A_AhkPath

toasts := [], banner := ""
motion := IniRead(iniFile, "Theme", "motion", "1") = "1"
motionTime := 0
motionLast := A_TickCount
SetTimer BannerTick, 33
DllCall("LoadLibrary", "str", "gdiplus")
si := Buffer(24, 0), NumPut("uint", 1, si), gdipToken := 0
DllCall("gdiplus\GdiplusStartup", "ptr*", &gdipToken, "ptr", si, "ptr", 0)
LoadSettings()
LoadBinds()
RegisterBinds()
OnMessage(0x201, OnLBtnDown)
OnMessage(0x200, OnOpacityMouseMove)
OnMessage(0x202, OnOpacityMouseUp)
OnMessage(0x2B, MainDrawItem)
OnMessage(0x232, OnExitSizeMove)
OnExit(ShutDown)
SetPanic(panicKey)
SetTimer UpdateTimes, 500
SetTimer CheckAlive, 1500
SetTimer CheckHover, 40
SetTimer Tick, 15
BuildToast()
Build(true)
StartCheck()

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
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 20, "int*", 1, "int", 4)
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 33, "int*", 2, "int", 4)
    SetDwmColor(hwnd, 34, cOvBorder)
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
        if parts.Length >= 1 && parts[1] != ""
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
    global banner, bodyBg, bodyBgBmp, bodyBgH, actCtl, updTab, updWhat, updateVersion, noMacros, g, rows, hoverMap, curGrp, ctlName, btns, hdrCount, tabBar, updStatus, macroPage, mainAlpha, opacityDragging
    if opacityDragging
        DllCall("ReleaseCapture")
    opacityDragging := false
    old := g
    pos := ""
    if old && WinGetMinMax("ahk_id " old.Hwnd) != -1 {
        old.GetPos(&px, &py)
        pos := "x" px " y" py
    }
    if banner
        ReleaseOwnerBitmap(banner.Hwnd)
    if bodyBgBmp {
        ReleaseOwnerBitmap(bodyBg.Hwnd)
        bodyBgBmp := 0
    }
    for n, r in rows {
        ReleaseOwnerBitmap(r.ctl.Hwnd)
    }
    rows := Map(), hoverMap := Map(), ctlName := Map()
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

    g := Gui("-MaximizeBox", "Macro Launcher")
    g.BackColor := cOvBg
    g.MarginX := 0
    g.MarginY := 0
    DwmStyle(g.Hwnd)
    SetWindowIcon(g.Hwnd)

    ; header, sidebar, divider lines
    banner := g.Add("Text", "x0 y0 w" (SW + W) " h" (headH - 1) " +0xD")
    bodyBgH := bodyH
    bodyBg := g.Add("Text", "x0 y" headH " w" (SW + W) " h" bodyH " +0xD +0x100 +0x04000000")
    hdrCount := ""
    DrawBanner()
    g.Add("Text", "x0 y" (headH - 1) " w" (SW + W) " h1 Background" cOvBorder)
    g.Add("Text", "x" (SW - 1) " y" headH " w1 h" bodyH " Background" cOvBorder)
    g.SetFont("s10 norm c" cOvText)
    for i, t in ["Macros", "Activity", "Settings", "Updates"] {
        ty0 := headH + 12 + (i - 1) * 44
        on := (StrLower(t) = page)
        AddBtn(t, 12, ty0, SwitchPage.Bind(StrLower(t)), 100, on ? cCard : cOvBg, on ? cCard : cCardHover)
        if t = "Updates" {
            updTab := btns[btns.Length].ctl
            MarkUpdate()
        }
        if on
            tabBar := {ctl: g.Add("Text", "x3 y" (ty0 + 17) " w3 h0 Background" cOvBlue), y: ty0, t: 0}
    }

    X := SW
    if page = "activity"
        ActivityPage(X, headH)
    else if page = "settings"
        SettingsPage(X, headH)
    else if page = "updates"
        UpdatesPage(X, headH)
    if page != "macros"
        shown := []

    for idx, name in shown {
        y := headH + 6 + (idx - 1) * (rowH + 1)
        c := g.Add("Text", "x" X " y" y " w" W " h" rowH " +0xD +0x100")
        isOn := running.Has(name)
        rows[name] := {ctl: c, editable: StrLower(SubStr(name, -4)) = ".ahk", bound: binds.Has(name)
            , h: 0, hT: 0, o: isOn ? 1 : 0, oT: isOn ? 1 : 0, txt: ""}
        RenderRow(name)
        hoverMap[c.Hwnd] := {enter: EnterRow.Bind(name), leave: LeaveRow.Bind(name)}
        ctlName[c.Hwnd] := name
        c.OnEvent("Click", RowClick.Bind(name))
        c.OnEvent("DoubleClick", RowClick.Bind(name))
    }

    if page = "macros" {
        yb := headH + bodyH - 90
        g.SetFont("s10 norm c" cOvText)
        if total > 1 {
            AddBtn("<", X + 290, yb, PageStep.Bind(-1), 46)
            AddBtn(">", X + 346, yb, PageStep.Bind(1), 46)
        }
        AddBtn("Refresh", X + 18, yb + 40, (*) => Build())
        AddBtn("Open folder", X + 146, yb + 40, (*) => Run(macroDir))
        AddBtn("Disable all", X + 274, yb + 40, (*) => StopAll())
    }

    g.OnEvent("ContextMenu", MainContext)
    g.OnEvent("Close", CloseMain)
    DllCall("SetWindowPos", "ptr", bodyBg.Hwnd, "ptr", 1, "int", 0, "int", 0
        , "int", 0, "int", 0, "uint", 0x13)
    DrawMainBackdrop()
    if fadeIn
        WinSetTransparent(0, "ahk_id " g.Hwnd)
    else
        WinSetTransparent(mainAlpha, "ahk_id " g.Hwnd)
    g.Show(pos " w" (SW + W) " h" (headH + bodyH))
    SetWindowIcon(g.Hwnd)
    WinRedraw(g.Hwnd)
    if old
        old.Destroy()
    if fadeIn {
        mf.a := 0
        mf.t := mainAlpha
        mf.active := true
    }
    static ovSig := ""
    sig := cOvBlue
    for n in ListMacros()
        sig .= "|" n DisplayName(n) OvKeyText(n)
    if sig != ovSig {
        ovSig := sig
        BuildOverlay()
    } else
        UpdateOverlay(true)
}

AddBtn(text, x, y, cb, wd := 120, bg0 := "", bg1 := "") {
    bg0 := bg0 = "" ? cBtn : bg0
    bg1 := bg1 = "" ? cBtnHover : bg1
    c := g.Add("Text", "x" x " y" y " w" wd " h34 0x200 Center Background" bg0, text)
    RoundCtl(c, 10)
    c.OnEvent("Click", cb)
    bo := {ctl: c, h: 0, hT: 0, c0: bg0, c1: bg1}
    btns.Push(bo)
    hoverMap[c.Hwnd] := {enter: BtnHover.Bind(bo, 1), leave: BtnHover.Bind(bo, 0)}
    return c
}

BtnHover(bo, v, *) {
    bo.hT := v
}

SwitchPage(p, *) {
    global page
    if p != page {
        page := p
        Build()
    }
}

PageStep(d, *) {
    global macroPage
    macroPage += d
    Build()
}

SettingsPage(X, top) {
    g.SetFont("s10 norm c" cOvText)
    AddBtn("Overlay: " (ovEnabled ? "ON" : "OFF"), X + 20, top + 142, ToggleOverlay)
    AddBtn("Popups: " (popups ? "ON" : "OFF"), X + 148, top + 142, TogglePopups)
    AddBtn("Move / resize", X + 276, top + 142, (*) => (editMode ? ExitEdit() : EnterEdit()))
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
    if FileExist(IconFile())
        TraySetIcon(IconFile(), 1, true)
    cAccentHov := Lerp(hex, "FFFFFF", 0.2)
}

SetAccent(hex, *) {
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
    g.SetFont("s10 norm c" cOvText)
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
    ctl.Text := "Overlay: " (ovEnabled ? "ON" : "OFF")
    SaveSettings()
    UpdateOverlay()
}

TogglePopups(ctl, *) {
    global popups
    popups := !popups
    ctl.Text := "Popups: " (popups ? "ON" : "OFF")
    SaveSettings()
}

; ===============================================================
;  Row rendering / hover / animation
; ===============================================================

RenderRow(name) {
    if !rows.Has(name)
        return
    r := rows[name]
    pw := Round(412 * dpi), ph := Round(52 * dpi), bm := 0, gr := 0, hb := 0
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", pw, "int", ph, "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
    DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
    DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
    DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", Argb(cOvBg))
    DllCall("gdiplus\GdipScaleWorldTransform", "ptr", gr, "float", dpi, "float", dpi, "int", 0)
    eh := Ease(r.h), eo := Ease(r.o), top := 4 - eh
    ; soft shadow, border, card
    Loop 3
        RR(gr, 0x22000000, 12 - A_Index, top + A_Index, 388 + 2 * A_Index, 42 + A_Index, 12 + A_Index)
    RR(gr, Argb(Lerp(cOvBorder, cOvBlue, Max(eh * 0.7, eo * 0.55))), 12, top, 388, 43, 12)
    card := Lerp("111B2E", "182844", eh)
    RR(gr, Argb(card), 13, top + 1, 386, 41, 11)
    RR(gr, Argb(Lerp(cDotOff, cOvBlue, eo)), 24, top + 18, 7, 7, 3.5)
    Txt(gr, DisplayName(name), Argb(Lerp(cNameOff, cOvText, eo)), 40, top, 132, 43, 14)
    if running.Has(name)
        Txt(gr, Elapsed(name), Argb(cOvMuted), 172, top, 46, 43, 11, 2)
    Txt(gr, Chr(0x270E), Argb(Lerp(card, cOvBlue, eh)), 220, top, 24, 43, 15, 1)
    if r.editable
        Txt(gr, "</>", Argb(Lerp(card, cOvBlue, eh)), 244, top, 28, 43, 11, 1)
    pillEdge := r.bound ? 0.24 + eh * 0.12 : 0.08 + eh * 0.16
    pillFill := r.bound ? 0.14 + eh * 0.10 : 0.04 + eh * 0.12
    RR(gr, Argb(Lerp(card, cOvBlue, pillEdge)), 276, top + 10, 60, 23, 7)
    RR(gr, Argb(Lerp(card, cOvBlue, pillFill)), 277, top + 11, 58, 21, 6)
    Txt(gr, r.bound ? KeyDisplay(binds[name].key) : "+ key", Argb(r.bound ? cOvText : cOvMuted), 276, top + 10, 60, 23, 11, 1)
    ; switch
    RR(gr, Argb(Lerp("2A3A52", cOvBlue, eo)), 346, top + 11, 42, 22, 11)
    RR(gr, 0x40000000, 349 + 20 * eo, top + 15, 16, 16, 8)
    RR(gr, 0xFFFFFFFF, 349 + 20 * eo, top + 14, 16, 16, 8)
    DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "ptr", bm, "ptr*", &hb, "uint", Argb(cOvBg))
    DllCall("gdiplus\GdipDeleteGraphics", "ptr", gr)
    DllCall("gdiplus\GdipDisposeImage", "ptr", bm)
    SetOwnerBitmap(r.ctl.Hwnd, hb)
}

Argb(hex) {
    return Integer("0xFF" hex)
}

RR(gr, col, x, y, w, h, rad) {
    path := 0, br := 0, d := rad * 2
    DllCall("gdiplus\GdipCreatePath", "int", 0, "ptr*", &path)
    for a in [[x, y, 180], [x + w - d, y, 270], [x + w - d, y + h - d, 0], [x, y + h - d, 90]]
        DllCall("gdiplus\GdipAddPathArc", "ptr", path, "float", a[1], "float", a[2], "float", d, "float", d, "float", a[3], "float", 90)
    DllCall("gdiplus\GdipClosePathFigure", "ptr", path)
    DllCall("gdiplus\GdipCreateSolidFill", "uint", col, "ptr*", &br)
    DllCall("gdiplus\GdipFillPath", "ptr", gr, "ptr", br, "ptr", path)
    DllCall("gdiplus\GdipDeleteBrush", "ptr", br)
    DllCall("gdiplus\GdipDeletePath", "ptr", path)
}

FillEllipse(gr, col, x, y, w, h) {
    br := 0
    DllCall("gdiplus\GdipCreateSolidFill", "uint", col, "ptr*", &br)
    DllCall("gdiplus\GdipFillEllipse", "ptr", gr, "ptr", br
        , "float", x, "float", y, "float", w, "float", h)
    DllCall("gdiplus\GdipDeleteBrush", "ptr", br)
}

SectionPanel(gr, x, y, w, h) {
    RR(gr, 0x182A3D59, x - 3, y - 3, w + 6, h + 6, 15)
    RR(gr, 0x702A3D59, x, y, w, h, 12)
    RR(gr, 0x7814213A, x + 1, y + 1, w - 2, h - 2, 11)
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

Txt(gr, text, col, x, y, w, h, size, align := 0, fontStyle := 0, wrap := false) {
    fam := 0, font := 0, fmt := 0, br := 0
    DllCall("gdiplus\GdipCreateFontFamilyFromName", "wstr", "Segoe UI", "ptr", 0, "ptr*", &fam)
    DllCall("gdiplus\GdipCreateFont", "ptr", fam, "float", size, "int", fontStyle, "int", 2, "ptr*", &font)
    DllCall("gdiplus\GdipCreateStringFormat", "int", wrap ? 0 : 0x1000, "int", 0, "ptr*", &fmt)
    DllCall("gdiplus\GdipSetStringFormatAlign", "ptr", fmt, "int", align)
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "ptr", fmt, "int", 1)
    DllCall("gdiplus\GdipSetStringFormatTrimming", "ptr", fmt, "int", 3)
    DllCall("gdiplus\GdipCreateSolidFill", "uint", col, "ptr*", &br)
    rc := Buffer(16)
    NumPut("float", x, "float", y, "float", w, "float", h, rc)
    DllCall("gdiplus\GdipDrawString", "ptr", gr, "wstr", text, "int", -1, "ptr", font, "ptr", rc, "ptr", fmt, "ptr", br)
    DllCall("gdiplus\GdipDeleteBrush", "ptr", br)
    DllCall("gdiplus\GdipDeleteStringFormat", "ptr", fmt)
    DllCall("gdiplus\GdipDeleteFont", "ptr", font)
    DllCall("gdiplus\GdipDeleteFontFamily", "ptr", fam)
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
        rows[name].oT := running.Has(name) ? 1 : 0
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
    global curGrp
    if !g
        return
    hwnd := 0
    try {
        MouseGetPos(, , , &hwnd, 2)
    }
    grp := hoverMap.Get(hwnd, 0)
    if !grp
        grp := extraHover.Get(hwnd, 0)
    if (grp ? ObjPtr(grp) : 0) = (curGrp ? ObjPtr(curGrp) : 0)
        return
    if curGrp
        curGrp.leave.Call()
    if grp
        grp.enter.Call()
    curGrp := grp
}

; One timer drives every animation (hover, switches, fades, slides)
Tick() {
    global lastTick
    Critical "On"
    now := A_TickCount
    dt := lastTick ? Min(now - lastTick, 60) : 16
    lastTick := now

    for name, r in rows {
        ch := false
        if (r.h != r.hT) {
            r.h := StepVal(r.h, r.hT, dt, 140)
            ch := true
        }
        if (r.o != r.oT) {
            r.o := StepVal(r.o, r.oT, dt, 220)
            ch := true
        }
        if ch
            RenderRow(name)
    }

    for bo in btns {
        if (bo.h != bo.hT) {
            bo.h := StepVal(bo.h, bo.hT, dt, 130)
            try {
                bo.ctl.Opt("+Background" Lerp(bo.c0, bo.c1, Ease(bo.h)))
                bo.ctl.Redraw()
            }
        }
    }

    ; accent bar grows in beside the open tab
    if tabBar && tabBar.t < 1 {
        tabBar.t := StepVal(tabBar.t, 1, dt, 220)
        bh := Round(24 * Ease(tabBar.t))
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
        try         WinSetTransparent(Round(mf.a), "ahk_id " g.Hwnd)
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

BuildToast() {
    global toasts
    for t in toasts
        try t.gui.Destroy()
    toasts := []
}

ShowToast(title, sub, accent) {
    w := Round(300 * dpi), h := Round(64 * dpi)
    t := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 +E0x80000 +E0x20")
    t.BackColor := "111B2E"
    t.MarginX := 0, t.MarginY := 0
    t.SetFont("s13 bold cFFFFFF", "Segoe UI Symbol")
    icon := t.Add("Text", "x" Round(12 * dpi) " y" Round(12 * dpi) " w" Round(38 * dpi) " h" Round(38 * dpi) " 0x200 Center Background" accent, Chr(accent = cGray ? 0x25A0 : 0x2713))
    t.SetFont("s11 bold c" cOvText, "Segoe UI")
    t.Add("Text", "x" Round(62 * dpi) " y" Round(8 * dpi) " w" Round(228 * dpi) " h" Round(26 * dpi) " 0x200", title)
    t.SetFont("s9 norm c" cOvMuted)
    t.Add("Text", "x" Round(62 * dpi) " y" Round(33 * dpi) " w" Round(228 * dpi) " h" Round(20 * dpi) " 0x200", sub)
    bar := t.Add("Text", "x0 y" (h - Round(3 * dpi)) " w" w " h" Round(3 * dpi) " Background" accent)
    RoundCtl(icon, 14)
    RoundWindow(t.Hwnd, cOvBorder)
    style := DllCall("GetClassLongPtr", "ptr", t.Hwnd, "int", -26, "ptr")
    DllCall("SetClassLongPtr", "ptr", t.Hwnd, "int", -26, "ptr", style | 0x20000)
    y := Round(24 * dpi) + toasts.Length * (h + Round(10 * dpi))
    WinSetTransparent(0, t.Hwnd)
    t.Show("NoActivate x" A_ScreenWidth " y" y " w" w " h" h)
    toasts.Push({gui: t, bar: bar, w: w, h: h, y: y, born: A_TickCount, p: 0})
    if toasts.Length > 5
        toasts.RemoveAt(1).gui.Destroy()
}

ToastTick(now, dt) {
    i := 1
    while i <= toasts.Length {
        t := toasts[i]
        age := now - t.born
        t.p := StepVal(t.p, age < 2600 ? 1 : 0, dt, 260)
        if age >= 2600 && t.p = 0 {
            t.gui.Destroy()
            toasts.RemoveAt(i)
            continue
        }
        e := Ease(t.p)
        t.y += (Round(24 * dpi) + (i - 1) * (t.h + Round(10 * dpi)) - t.y) * Min(1, dt / 80)
        try {
            t.gui.Move(A_ScreenWidth - Round((t.w + 24 * dpi) * e), Round(t.y))
            WinSetTransparent(Round(245 * e), t.gui.Hwnd)
            t.bar.Move(, , Max(1, Round(t.w * (1 - Min(1, age / 2600)))))
        }
        i++
    }
}

Notify(name, on) {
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
        if ovBgBmp {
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

        accent := Integer("0x" cOvBlue)
        for i, glow in [[W * 0.24, H * 0.34], [W * 0.78, H * 0.68], [W * 0.46, H * 0.92]] {
            cx := glow[1] + 15 * Sin(t * 0.7 + i)
            cy := glow[2] + 9 * Cos(t * 0.55 + i)
            Loop 6 {
                rad := (9 + A_Index * 9) * s
                alpha := Round(12 + 4 * Sin(t * 0.8 + A_Index * 0.7 + i))
                RR(gr, (alpha << 24) | accent, cx - rad, cy - rad, rad * 2, rad * 2, rad)
            }
        }

        for i, star in [[0.08, 0.23], [0.17, 0.64], [0.29, 0.42], [0.41, 0.79]
            , [0.53, 0.19], [0.64, 0.56], [0.76, 0.32], [0.88, 0.72], [0.96, 0.45]] {
            phase := t * 0.8 + i * 1.4
            x := W * star[1] + 5.5 * s * Sin(phase * 0.55)
            y := H * star[2] + 4 * s * Cos(phase * 0.7)
            haloAlpha := Round(64 + 16 * Sin(phase))
            pointAlpha := Round(176 + 35 * Sin(phase))
            RR(gr, (haloAlpha << 24) | accent, x - 4 * s, y - 4 * s, 8 * s, 8 * s, 4 * s)
            RR(gr, (pointAlpha << 24) | 0xE9E3FF, x - 0.9 * s, y - 0.9 * s, 1.8 * s, 1.8 * s, 0.9 * s)
        }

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
            RR(gr, 0xA81C2A40, x, y + Round(4 * s), cardW, cardH, radius)
            RR(gr, 0x78111B2E, x + 1, y + Round(5 * s), cardW - 2, cardH - 2, radius - 1)
            active := !e.sample && running.Has(e.name)
            dotSize := 3.5 * s
            dotX := pad + dotW / 2
            dotY := y + rowH / 2
            RR(gr, Argb(active ? cOvBlue : cDotOff)
                , dotX - dotSize, dotY - dotSize, dotSize * 2, dotSize * 2, dotSize)
            nameX := pad + dotW + Round(4 * s)
            nameW := W - nameX - keyColW - tmW - pad
            Txt(gr, e.disp, Argb(active ? cOvText : cNameOff)
                , nameX, y, nameW, rowH, fs * uiScale)
            Txt(gr, active ? Elapsed(e.name) : "", Argb(cOvMuted)
                , W - pad - keyColW - tmW, y, tmW, rowH, Max(7, fs - 2) * uiScale, 2)
            keyX := W - pad - keyColW + Round(10 * s)
            pillW := Round(78 * s)
            keyH := Round(22 * s)
            keyY := y + (rowH - keyH) // 2
            pulse := (Sin(t * 2 + i) + 1) / 2
            borderMix := active ? 0.32 + 0.16 * pulse : 0.22 + 0.06 * pulse
            fillMix := active ? 0.18 + 0.10 * pulse : 0.12 + 0.04 * pulse
            RR(gr, Argb(Lerp(cOvBorder, cOvBlue, borderMix))
                , keyX, keyY, pillW, keyH, Round(7 * s))
            RR(gr, Argb(Lerp("10192A", cOvBlue, fillMix))
                , keyX + 1, keyY + 1, pillW - 2, keyH - 2, Round(6 * s))
            Txt(gr, e.keyText, Argb(active ? cOvText : cOvMuted)
                , keyX, keyY, pillW - Round(4 * s), keyH
                , Max(7, Round(11 * ovScale) - 1) * uiScale, 2)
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
}

ExitEdit() {
    global editMode, ovX, ovY
    ov.GetPos(&ovX, &ovY)
    editMode := false
    WinSetExStyle("+0x20", "ahk_id " ov.Hwnd)
    SetBorder(ov.Hwnd, cOvBorder)
    SaveSettings(true)
    UpdateOverlay()
}

OnLBtnDown(wParam, lParam, msg, hwnd) {
    global resizing, ovScale, ov, ovGrip, ovDone, page, bodyBg, opacityDragging, g
    if (page = "settings" && bodyBg && g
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
        if (y >= 46 && y <= 82) {
            for i, hex in ["1E88D4", "7C5CFC", "17A673", "E0567A", "D9822B"] {
                cx := 162 + (i - 1) * 48
                if ((x - cx) ** 2 + (y - 64) ** 2 <= 18 ** 2) {
                    SetAccent(hex)
                    return 0
                }
            }
        }
        if (x >= 144 && x <= 404 && y >= 356 && y <= 384) {
            opacityDragging := true
            DllCall("SetCapture", "ptr", bodyBg.Hwnd)
            SetMainOpacityAtX(x)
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

OnOpacityMouseMove(wParam, lParam, msg, hwnd) {
    global opacityDragging, bodyBg
    if (!opacityDragging || !bodyBg || hwnd != bodyBg.Hwnd)
        return
    x := lParam & 0xFFFF
    if x >= 0x8000
        x -= 0x10000
    SetMainOpacityAtX(Round(x / dpi))
}

OnOpacityMouseUp(wParam, lParam, msg, hwnd) {
    global opacityDragging, bodyBg
    if (!opacityDragging || !bodyBg || hwnd != bodyBg.Hwnd)
        return
    x := lParam & 0xFFFF
    if x >= 0x8000
        x -= 0x10000
    SetMainOpacityAtX(Round(x / dpi))
    opacityDragging := false
    DllCall("ReleaseCapture")
    SetTimer(SaveMainOpacity, -400)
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
    cur := binds.Has(name) ? binds[name] : {key: "", mode: "toggle"}
    st := {key: cur.key, mode: cur.mode, cap: false, ih: "", mouseKey: ""}

    dg := Gui("+Owner" g.Hwnd " -MinimizeBox -MaximizeBox", "Hotkey")
    dg.BackColor := cBg
    dg.MarginX := 20
    dg.MarginY := 16
    DwmStyle(dg.Hwnd)
    g.Opt("+Disabled")

    dg.SetFont("s9 c" cMuted, "Segoe UI")
    dg.Add("Text", "w320", "Hotkey for '" DisplayName(name) "'")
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
        if st.cap {
            try st.ih.Stop()
        }
        g.Opt("-Disabled")
        dg.Destroy()
        WinActivate "ahk_id " g.Hwnd
    }

    SaveBind(*) {
        if st.cap
            return
        if st.key != "" {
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
    DllCall("uxtheme\SetWindowTheme", "ptr", ed.Hwnd, "str", "DarkMode_Explorer", "ptr", 0)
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
    rg := Gui("+Owner" g.Hwnd " -MinimizeBox -MaximizeBox", "Rename")
    rg.BackColor := cBg
    rg.MarginX := 20
    rg.MarginY := 16
    DwmStyle(rg.Hwnd)
    g.Opt("+Disabled")

    rg.SetFont("s9 c" cMuted, "Segoe UI")
    rg.Add("Text", "w300", "Display name (file '" name "' is not renamed):")
    rg.SetFont("s11 c" cText, "Segoe UI")
    ed := rg.Add("Edit", "w300 y+8 -E0x200 Background" cCard, DisplayName(name))
    rg.SetFont("s10 c" cText, "Segoe UI")
    bSave   := rg.Add("Text", "xm w96 h32 y+16 0x200 Center Background" cAccent, "Save")
    bSave.SetFont("c" cOnAcc " bold")
    bReset  := rg.Add("Text", "x+6 yp w96 h32 0x200 Center Background" cBtn, "Reset")
    bCancel := rg.Add("Text", "x+6 yp w96 h32 0x200 Center Background" cBtn, "Cancel")
    def := rg.Add("Button", "Default x-300 y0 w10 h10")

    CloseDlg(*) {
        g.Opt("-Disabled")
        rg.Destroy()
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

StopMacro(name) {
    if running.Has(name) {
        pid := running[name]
        running.Delete(name)
        LogAdd(name, "OFF after " Elapsed(name))
        ; ask it to close first so it can release keys and run OnExit
        try {
            if WinExist("ahk_class AutoHotkey ahk_pid " pid) {
                WinClose()
                ProcessWaitClose(pid, 0.7)
            }
        }
        if ProcessExist(pid)
            try RunWait "taskkill /F /T /PID " pid, , "Hide"
        try ProcessClose pid
    }
}

StopAll(updateUI := true) {
    for name in running.Clone()
        StopMacro(name)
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
    StopAll(false)
    return 0
}

; Marks a macro OFF if its process was closed from outside (tray, crash...)
CheckAlive() {
    for name, pid in running.Clone() {
        if !ProcessExist(pid) {
            running.Delete(name)
            LogAdd(name, "stopped on its own after " Elapsed(name))
            ApplyRow(name)
            UpdateOverlay()
            Notify(name, false)
        }
    }
}
; ===============================================================
;  Activity, timers, panic key, update check
; ===============================================================

IconFile() {
    return A_ScriptDir "\icons\ml_" StrUpper(cOvBlue) ".ico"
}

SetWindowIcon(hwnd) {
    global windowIcons, cOvBlue
    if !windowIcons.Has(cOvBlue) {
        path := IconFile()
        if !FileExist(path)
            return
        smallSize := DllCall("GetSystemMetrics", "int", 49, "int")
        largeSize := DllCall("GetSystemMetrics", "int", 11, "int")
        small := DllCall("LoadImageW", "ptr", 0, "wstr", path, "uint", 1
            , "int", smallSize, "int", smallSize, "uint", 0x10, "ptr")
        large := DllCall("LoadImageW", "ptr", 0, "wstr", path, "uint", 1
            , "int", largeSize, "int", largeSize, "uint", 0x10, "ptr")
        if (!small || !large)
            throw Error("Unable to load accent icon: " path)
        windowIcons[cOvBlue] := {small: small, large: large}
    }
    icons := windowIcons[cOvBlue]
    SendMessage(0x80, 0, icons.small, , "ahk_id " hwnd)
    SendMessage(0x80, 1, icons.large, , "ahk_id " hwnd)
    SendMessage(0x80, 2, icons.large, , "ahk_id " hwnd)
}

Elapsed(name) {
    sec := (A_TickCount - started.Get(name, A_TickCount)) // 1000
    if sec >= 3600
        return Format("{}:{:02}:{:02}", sec // 3600, Mod(sec // 60, 60), Mod(sec, 60))
    return Format("{:02}:{:02}", sec // 60, Mod(sec, 60))
}

LogAdd(name, what) {
    logs.InsertAt(1, {tm: FormatTime(, "HH:mm:ss"), m: DisplayName(name) "  " what, on: what = "ON"})
    if logs.Length > 100
        logs.Pop()
    RenderLog()
}

RenderLog() {
    if !actCtl
        return
    try {
        for i, c in actCtl {
            has := i <= logs.Length
            c.d.SetFont("c" (has && logs[i].on ? cOvBlue : cGray))
            c.d.Text := has ? Chr(0x25CF) : ""
            c.m.Text := has ? logs[i].m : (i = 1 ? "Nothing yet. Turn a macro on." : "")
            c.tm.Text := has ? logs[i].tm : ""
        }
    }
}

ActivityPage(X, top) {
    global actCtl
    actCtl := []
    Loop 8 {
        y := top + 46 + (A_Index - 1) * 35
        g.SetFont("s9 norm c" cOvBlue, "Segoe UI Symbol")
        d := g.Add("Text", "x" (X + 20) " y" y " w28 h31 0x200 Center Background" cCard)
        g.SetFont("s10 norm c" cOvText, "Segoe UI")
        m := g.Add("Text", "x" (X + 48) " y" y " w270 h31 0x200 Background" cCard)
        g.SetFont("s9 c" cOvMuted)
        tm := g.Add("Text", "x" (X + 318) " y" y " w74 h31 0x200 Center Background" cCard)
        actCtl.Push({d: d, m: m, tm: tm})
    }
    RenderLog()
    g.SetFont("s10 norm c" cOvText, "Segoe UI")
    AddBtn("Clear", X + 20, top + 338, ClearLog)
}

ClearLog(*) {
    global logs := []
    RenderLog()
}

UpdateTimes() {
    for name, r in rows {
        txt := running.Has(name) ? Elapsed(name) : ""
        if r.txt != txt {
            r.txt := txt
            RenderRow(name)
        }
    }
    for e in ovPool {
        txt := running.Has(e.name) ? Elapsed(e.name) : ""
        try {
            if e.tm.Text != txt
                e.tm.Text := txt
        }
    }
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
    if latestSha != "" && latestSha != LocalVersion()
        try updTab.Text := "Updates  " Chr(0x25CF)
}

WhatsNew() {
    return latestMsg = "" ? "" : "Latest change on GitHub:`n" latestMsg
}

CapturePanic(ctl, *) {
    static busy := false
    if busy
        return
    busy := true
    ctl.Text := "Press a key...  (Esc cancels)"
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
    Build()
}

NoAnim(hwnd) {
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 3, "int*", 1, "int", 4)
}

; Animate the banner, page backdrop, and overlay.
BannerTick() {
    global motionTime, motionLast
    now := A_TickCount
    dt := motionLast ? Min(now - motionLast, 100) : 33
    motionLast := now
    if !motion
        return
    motionTime += dt / 1000
    if ov && fadeItems.Has("ov") && fadeItems["ov"].shown {
        UpdateOverlayBackdrop(ovW, ovH, Round(50 * ovScale * dpi)
            , Round(38 * ovScale * dpi), ovShown)
    }
    if g && WinActive("ahk_id " g.Hwnd) {
        DrawBanner()
        DrawMainBackdrop()
    }
}

ToggleMotion(*) {
    global motion := !motion
    SafeWrite(motion ? 1 : 0, "Theme", "motion")
    Build()
}

SetMainOpacityAtX(x) {
    global mainOpacity, mainAlpha, mf, g
    minX := 152, maxX := 396
    x := Max(minX, Min(maxX, x))
    opacity := Round(95 + 5 * (x - minX) / (maxX - minX))
    if opacity = mainOpacity
        return
    mainOpacity := opacity
    mainAlpha := Round(255 * mainOpacity / 100)
    mf.a := mainAlpha, mf.t := mainAlpha, mf.active := false
    WinSetTransparent(mainAlpha, "ahk_id " g.Hwnd)
    DrawMainBackdrop()
    SetTimer(SaveMainOpacity, -400)
}

SaveMainOpacity() {
    global mainOpacity
    SafeWrite(mainOpacity, "Theme", "mainOpacity")
}

DrawBanner() {
    global motionTime
    if !banner
        return
    t := motionTime * 0.53
    bm := 0, gr := 0, hb := 0
    try {
        DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", Round(536 * dpi), "int", Round(53 * dpi), "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
        DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
        DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
        DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
        DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", Argb(cOvBg))
        DllCall("gdiplus\GdipScaleWorldTransform", "ptr", gr, "float", dpi, "float", dpi, "int", 0)
        tint := Integer("0x" cOvBlue)
        ; three slow drifting glows
        Loop 3 {
            i := A_Index
            cx := 90 + (i - 1) * 180 + 70 * Sin(t * (0.5 + i * 0.17) + i * 2)
            cy := 30 + 18 * Cos(t * 0.7 + i)
            Loop 6 {
                rad := 12 + A_Index * 11
                RR(gr, 0x07000000 | tint, cx - rad, cy - rad, rad * 2, rad * 2, rad)
            }
        }
        ; a few floating specks
        Loop 10 {
            px := Mod(A_Index * 57 + t * (6 + A_Index), 536)
            py := 26 + 20 * Sin(t * 0.8 + A_Index * 1.7)
            RR(gr, 0x55000000 | tint, px, py, 3, 3, 1.5)
        }
        RR(gr, 0xFF000000 | tint, 16, 12, 30, 30, 9)
        Txt(gr, "ML", 0xFFFFFFFF, 16, 12, 30, 30, 13, 1)
        Txt(gr, "Macro Launcher", Argb(cOvText), 56, 0, 250, 53, 18)
        Txt(gr, running.Count " active", Argb(cOvBlue), 400, 0, 120, 53, 13, 2)
        DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "ptr", bm, "ptr*", &hb, "uint", Argb(cOvBg))
        SetOwnerBitmap(banner.Hwnd, hb)
    }
    DllCall("gdiplus\GdipDeleteGraphics", "ptr", gr)
    DllCall("gdiplus\GdipDisposeImage", "ptr", bm)
}

DrawMainBackdrop() {
    global bodyBg, bodyBgBmp, bodyBgH, page, motionTime, noMacros, mainOpacity
        , updateVersion, updStatus, updWhat
    if !bodyBg
        return
    t := motionTime * 1.9
    uiScale := 1.25
    w := 536, h := bodyBgH
    bm := 0, gr := 0, hb := 0
    try {
        DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", Round(w * dpi), "int", Round(h * dpi), "int", 0, "int", 0x26200A, "ptr", 0, "ptr*", &bm)
        DllCall("gdiplus\GdipGetImageGraphicsContext", "ptr", bm, "ptr*", &gr)
        DllCall("gdiplus\GdipSetSmoothingMode", "ptr", gr, "int", 4)
        DllCall("gdiplus\GdipSetTextRenderingHint", "ptr", gr, "int", 5)
        DllCall("gdiplus\GdipGraphicsClear", "ptr", gr, "uint", Argb(cOvBg))
        DllCall("gdiplus\GdipScaleWorldTransform", "ptr", gr, "float", dpi, "float", dpi, "int", 0)

        ; Low-contrast accent glows and sparse stars carry the header theme into the content area.
        tint := Integer("0x" cOvBlue)
        for i, glow in [[310, 78, 118], [495, 254, 92], [205, 326, 72]] {
            cx := glow[1] + 20 * Sin(t + i * 1.4)
            cy := glow[2] + 14 * Cos(t * 0.75 + i * 1.2)
            Loop 7 {
                layer := 8 - A_Index
                rad := glow[3] * layer / 7
                alpha := Round((2 + (8 - layer) * 0.65) * (0.82 + 0.18 * Sin(t * 0.65 + i)))
                RR(gr, (alpha << 24) | tint, cx - rad, cy - rad, rad * 2, rad * 2, rad)
            }
        }
        for i, star in [[150, 48], [208, 122], [298, 187], [390, 66], [480, 142]
            , [170, 258], [265, 304], [356, 222], [450, 338], [510, 278]
            , [235, 366], [405, 382]] {
            phase := t * 0.7 + i * 1.3
            x := star[1] + 3 * Sin(phase * 0.5)
            y := star[2] + 2.5 * Cos(phase * 0.6)
            haloAlpha := Round(36 + 10 * Sin(phase))
            pointAlpha := Round(145 + 25 * Sin(phase))
            RR(gr, (haloAlpha << 24) | tint, x - 3, y - 3, 6, 6, 3)
            RR(gr, (pointAlpha << 24) | 0xBCCBFF, x - 0.8, y - 0.8, 1.6, 1.6, 0.8)
        }
        if page = "macros" && noMacros {
            Txt(gr, "No macros yet. Click 'Open folder' and add your .ahk files."
                , Argb(cOvMuted), 144, 16, 372, 40, 10 * uiScale, 0, 0, true)
        } else if page = "macros" {
            Txt(gr, "Click: toggle  -  Right-click: hotkey", Argb(cOvMuted)
                , 144, bodyBgH - 90, 250, 28, 10 * uiScale)
        } else if page = "settings" {
            SectionPanel(gr, 132, 6, 392, 84)
            SectionPanel(gr, 132, 100, 392, 82)
            SectionPanel(gr, 132, 192, 392, 82)
            SectionPanel(gr, 132, 280, 392, 44)
            SectionPanel(gr, 132, 330, 392, 56)
            accentColors := ["1E88D4", "7C5CFC", "17A673", "E0567A", "D9822B"]
            for i, hex in accentColors {
                swatchX := 162 + (i - 1) * 48
                FillEllipse(gr, Argb(hex), swatchX - 18, 46, 36, 36)
                if hex = cOvBlue
                    DrawCheck(gr, swatchX, 64)
            }
            Txt(gr, "Accent color", Argb(cOvText), 144, 14, 300, 24, 10 * uiScale, 0, 1)
            Txt(gr, "In-game overlay", Argb(cOvText), 144, 108, 300, 24, 10 * uiScale, 0, 1)
            Txt(gr, "Panic key (stops every macro)", Argb(cOvText), 144, 200, 360, 24, 10 * uiScale, 0, 1)
            Txt(gr, "Main menu opacity", Argb(cOvMuted), 144, 338, 220, 22, 10 * uiScale)
            Txt(gr, mainOpacity "%", Argb(cOvText), 410, 338, 48, 22, 10 * uiScale, 2)
            sliderMinX := 152, sliderMaxX := 396, sliderY := 370
            sliderPos := Round(sliderMinX + (mainOpacity - 95) / 5 * (sliderMaxX - sliderMinX))
            RR(gr, Argb(cCard), sliderMinX, sliderY - 2, sliderMaxX - sliderMinX, 4, 2)
            if sliderPos > sliderMinX
                RR(gr, Argb(cOvBlue), sliderMinX, sliderY - 2, sliderPos - sliderMinX, 4, 2)
            RR(gr, Argb(cOvBlue), sliderPos - 6, sliderY - 8, 12, 16, 6)
        } else if page = "updates" {
            SectionPanel(gr, 132, 6, 392, 182)
            if updWhat != ""
                SectionPanel(gr, 132, 194, 392, 100)
            Txt(gr, "Updates", Argb(cOvText), 144, 14, 360, 24, 10 * uiScale, 0, 1)
            Txt(gr, "Installed version: " updateVersion, Argb(cOvMuted), 144, 44, 360, 22, 10 * uiScale)
            Txt(gr, updStatus, Argb(cOvMuted), 144, 74, 370, 60, 10 * uiScale, 0, 0, true)
            Txt(gr, updWhat, Argb(cOvMuted), 144, 200, 370, 80, 10 * uiScale, 0, 0, true)
        } else if page = "activity" {
            Txt(gr, "Activity", Argb(cOvText), 144, 14, 300, 24, 10 * uiScale, 0, 1)
        }
        DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "ptr", bm, "ptr*", &hb, "uint", Argb(cOvBg))
    }
    DllCall("gdiplus\GdipDeleteGraphics", "ptr", gr)
    DllCall("gdiplus\GdipDisposeImage", "ptr", bm)
    if !hb
        return
    SetOwnerBitmap(bodyBg.Hwnd, hb)
    bodyBgBmp := hb
}

SetOwnerBitmap(hwnd, hb) {
    global mainBitmaps
    old := mainBitmaps.Get(hwnd, 0)
    mainBitmaps[hwnd] := hb
    DllCall("InvalidateRect", "ptr", hwnd, "ptr", 0, "int", false)
    DllCall("UpdateWindow", "ptr", hwnd)
    if old && old != hb
        DllCall("DeleteObject", "ptr", old)
}

ReleaseOwnerBitmap(hwnd) {
    global mainBitmaps
    if mainBitmaps.Has(hwnd) {
        DllCall("DeleteObject", "ptr", mainBitmaps[hwnd])
        mainBitmaps.Delete(hwnd)
    }
}

MainDrawItem(wParam, lParam, msg, hwnd) {
    global mainBitmaps
    hwndOffset := A_PtrSize = 8 ? 24 : 20
    itemHwnd := NumGet(lParam, hwndOffset, "ptr")
    if !mainBitmaps.Has(itemHwnd)
        return
    hdcOffset := hwndOffset + A_PtrSize
    hdc := NumGet(lParam, hdcOffset, "ptr")
    rectOffset := hdcOffset + A_PtrSize
    left := NumGet(lParam, rectOffset, "int")
    top := NumGet(lParam, rectOffset + 4, "int")
    width := NumGet(lParam, rectOffset + 8, "int") - left
    height := NumGet(lParam, rectOffset + 12, "int") - top
    memDC := DllCall("CreateCompatibleDC", "ptr", hdc, "ptr")
    if !memDC
        return 1
    bitmap := mainBitmaps[itemHwnd]
    previous := DllCall("SelectObject", "ptr", memDC, "ptr", bitmap, "ptr")
    DllCall("BitBlt", "ptr", hdc, "int", left, "int", top, "int", width, "int", height
        , "ptr", memDC, "int", 0, "int", 0, "uint", 0x00CC0020)
    DllCall("SelectObject", "ptr", memDC, "ptr", previous, "ptr")
    DllCall("DeleteDC", "ptr", memDC)
    return 1
}
