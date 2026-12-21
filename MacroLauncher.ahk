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
cOvMuted   := "7F93AD"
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

cRow       := "0B1220"
cRowHover  := "111C32"
cDotOff    := "2A3A52"
cNameOff   := "9AA9C0"
cPillOff   := "1A2740"
cPillOffHov := "263B5E"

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
mf := {a: 255, t: 255, active: false, closing: false}

; Overlay state
ov := "", ovPool := [], ovShown := []
ovTitle := "", ovCount := "", ovLine := "", ovHint := "", ovGrip := "", ovDone := ""
ovW := 0, ovH := 0
ovBaseW := 270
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
tabBar := "", updStatus := ""
UPDATE_OWNER := "Taxeess", UPDATE_REPO := "MacroLauncher", UPDATE_BRANCH := "main"
logs := [], started := Map()
actCtl := "", updTab := "", updWhat := ""
latestSha := "", latestMsg := "", chk := ""
panicKey := IniRead(iniFile, "Panic", "key", "^!End")
ApplyAccent(IniRead(iniFile, "Theme", "accent", "1E88D4"))

ahkExe := A_IsCompiled ? A_ProgramFiles "\AutoHotkey\v2\AutoHotkey64.exe" : A_AhkPath

LoadSettings()
LoadBinds()
RegisterBinds()
OnMessage(0x201, OnLBtnDown)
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
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 20, "int*", 1, "int", 4)
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 33, "int*", 2, "int", 4)
    SetDwmColor(hwnd, 34, cOvBorder)
    SetDwmColor(hwnd, 35, cOvBg)
    SetDwmColor(hwnd, 36, cOvText)
}

RoundWindow(hwnd, borderHex) {
    DllCall("dwmapi\DwmSetWindowAttribute", "ptr", hwnd, "int", 33, "int*", 2, "int", 4)
    SetBorder(hwnd, borderHex)
}

RoundCtl(ctl, r) {
    ctl.GetPos(, , &w, &h)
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
    return v != "" ? v : name
}

; ===============================================================
;  Main window
; ===============================================================

Build(fadeIn := false) {
    global actCtl, updTab, updWhat, g, rows, hoverMap, curGrp, ctlName, btns, hdrCount, tabBar, updStatus, macroPage
    old := g
    pos := ""
    if old && WinGetMinMax("ahk_id " old.Hwnd) != -1 {
        old.GetPos(&px, &py)
        pos := "x" px " y" py
    }
    rows := Map(), hoverMap := Map(), ctlName := Map()
    btns := [], curGrp := 0, updStatus := ""
    actCtl := "", updWhat := ""

    files := ListMacros()
    SW := 124, W := 412, rowH := 46, headH := 54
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

    ; header, sidebar, divider lines
    g.SetFont("s13 bold c" cOvText, "Segoe UI")
    tx0 := 20
    if FileExist(IconFile()) {
        g.Add("Picture", "x16 y13 w28 h28", IconFile())
        tx0 := 54
    }
    g.Add("Text", "x" tx0 " y0 w250 h" headH " 0x200", "Macro Launcher")
    g.SetFont("s10 bold c" cOvBlue)
    hdrCount := g.Add("Text", "x" (SW + 292) " y0 w100 h" (headH - 2) " 0x200 Right", running.Count " active")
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
    else if files.Length = 0 {
        g.SetFont("s10 norm c" cOvMuted)
        g.Add("Text", "x" (X + 20) " y" (headH + 16) " w372 h40", "No macros yet. Click 'Open folder' and add your .ahk files.")
    }
    if page != "macros"
        shown := []

    for idx, name in shown {
        y := headH + (idx - 1) * (rowH + 1)
        editable := (StrLower(SubStr(name, -4)) = ".ahk")

        g.SetFont("s9 norm c" cDotOff, "Segoe UI Symbol")
        dotC := g.Add("Text", "x" (X + 0) " y" y " w34 h" rowH " 0x200 Center Background" cRow, Chr(0x25CF))
        g.SetFont("s11 norm c" cOvText, "Segoe UI")
        nameC := g.Add("Text", "x" (X + 34) " y" y " w128 h" rowH " 0x200 Background" cRow, DisplayName(name))
        g.SetFont("s9 norm c" cOvMuted, "Segoe UI")
        timeC := g.Add("Text", "x" (X + 162) " y" y " w48 h" rowH " 0x200 Right Background" cRow, running.Has(name) ? Elapsed(name) : "")
        g.SetFont("s11 norm c" cRow, "Segoe UI Symbol")
        pen := g.Add("Text", "x" (X + 210) " y" y " w26 h" rowH " 0x200 Center Background" cRow, Chr(0x270E))
        g.SetFont("s9 bold c" cRow, "Consolas")
        code := g.Add("Text", "x" (X + 236) " y" y " w30 h" rowH " 0x200 Center Background" cRow, editable ? "</>" : "")
        g.SetFont("s9 norm c" cRow, "Segoe UI")
        keyC := g.Add("Text", "x" (X + 266) " y" y " w74 h" rowH " 0x200 Center Background" cRow, binds.Has(name) ? KeyDisplay(binds[name].key) : "+ key")
        swC := g.Add("Text", "x" (X + 340) " y" y " w72 h" rowH " +0x4000000 Background" cRow, "")
        g.SetFont("s9 bold c" cOvMuted, "Segoe UI")
        pill := g.Add("Text", "x" (X + 350) " y" (y + 11) " w52 h24 0x200 Center Background" cPillOff, "OFF")
        RoundCtl(pill, 24)
        g.Add("Text", "x" X " y" (y + rowH) " w" W " h1 Background" cOvBorder)

        isOn := running.Has(name)
        r := {tm: timeC, dot: dotC, nm: nameC, pen: pen, code: code, key: keyC, sw: swC, pill: pill
            , bgs: [timeC, dotC, nameC, pen, code, keyC, swC]
            , editable: editable, bound: binds.Has(name)
            , h: 0, hT: 0, o: isOn ? 1 : 0, oT: isOn ? 1 : 0, ptxt: "OFF"}
        rows[name] := r
        RenderRow(name)

        grp := {enter: EnterRow.Bind(name), leave: LeaveRow.Bind(name)}
        for c in [timeC, dotC, nameC, pen, code, keyC, swC, pill] {
            hoverMap[c.Hwnd] := grp
            ctlName[c.Hwnd] := name
        }
        for c in [timeC, dotC, nameC, swC, pill]
            c.OnEvent("Click", Toggle.Bind(name))
        pen.OnEvent("Click", Rename.Bind(name))
        keyC.OnEvent("Click", BindDialog.Bind(name))
        if editable
            code.OnEvent("Click", OpenEditor.Bind(name))
    }

    if page = "macros" {
        yb := headH + bodyH - 90
        g.SetFont("s9 norm c" cOvMuted, "Segoe UI")
        g.Add("Text", "x" (X + 20) " y" yb " w250 h28 0x200", "Click: toggle  -  Right-click: hotkey")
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
    if fadeIn
        WinSetTransparent(0, "ahk_id " g.Hwnd)
    g.Show(pos " w" (SW + W) " h" (headH + bodyH))
    if old
        old.Destroy()
    if fadeIn {
        mf.a := 0
        mf.t := 255
        mf.active := true
    }
    BuildOverlay()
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
    g.SetFont("s11 bold c" cOvText, "Segoe UI")
    g.Add("Text", "x" (X + 20) " y" (top + 14) " w300 h24", "Accent color")
    g.SetFont("s12 bold c" cOnAcc)
    for i, hex in ["1E88D4", "7C5CFC", "17A673", "E0567A", "D9822B"] {
        sw := g.Add("Text", "x" (X + 20 + (i - 1) * 48) " y" (top + 46) " w36 h36 0x200 Center Background" hex, hex = cOvBlue ? Chr(0x2713) : "")
        RoundCtl(sw, 36)
        sw.OnEvent("Click", SetAccent.Bind(hex))
    }
    g.SetFont("s11 bold c" cOvText)
    g.Add("Text", "x" (X + 20) " y" (top + 108) " w300 h24", "In-game overlay")
    g.SetFont("s10 norm c" cOvText)
    bOv := AddBtn("Overlay: " (ovEnabled ? "ON" : "OFF"), X + 20, top + 142, (*) => 0)
    bPop := AddBtn("Popups: " (popups ? "ON" : "OFF"), X + 148, top + 142, (*) => 0)
    AddBtn("Move / resize", X + 276, top + 142, (*) => (editMode ? ExitEdit() : EnterEdit()))
    g.SetFont("s11 bold c" cOvText)
    g.Add("Text", "x" (X + 20) " y" (top + 200) " w360 h24", "Panic key (stops every macro)")
    g.SetFont("s10 norm c000000")
    hkC := g.Add("Hotkey", "x" (X + 20) " y" (top + 235) " w200", panicKey)
    g.SetFont("s10 norm c" cOvText)
    AddBtn("Save key", X + 236, top + 230, (*) => SavePanic(hkC.Value))
    bOv.OnEvent("Click", ToggleOverlay.Bind(bOv))
    bPop.OnEvent("Click", TogglePopups.Bind(bPop))
}

ApplyAccent(hex) {
    global cOvBlue, cAccent, cAccentHov
    if !RegExMatch(hex, "i)^[0-9A-F]{6}$")
        hex := "1E88D4"
    cOvBlue := hex, cAccent := hex
    if FileExist(IconFile())
        TraySetIcon(IconFile(), , true)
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
    global updStatus
    ver := LocalVersion()
    g.SetFont("s11 bold c" cOvText, "Segoe UI")
    g.Add("Text", "x" (X + 20) " y" (top + 14) " w360 h24", "Updates")
    g.SetFont("s10 norm c" cOvMuted)
    g.Add("Text", "x" (X + 20) " y" (top + 44) " w360 h22", "Installed version: " (ver = "" ? "unknown" : SubStr(ver, 1, 7)))
    updStatus := g.Add("Text", "x" (X + 20) " y" (top + 74) " w370 h60", "Gets the latest version from GitHub. Your hotkeys and settings are kept.")
    updWhat := g.Add("Text", "x" (X + 20) " y" (top + 200) " w370 h80", WhatsNew())
    g.SetFont("s10 norm c" cOvText)
    AddBtn("Update", X + 20, top + 146, DoUpdate, 140, cAccent, cAccentHov)
}

SetStatus(msg) {
    try updStatus.Text := msg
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
    if mf.closing
        return 1
    mf.closing := true
    try WinSetTransparent(255, "ahk_id " g.Hwnd)
    mf.a := 255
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
    try {
        eh := Ease(r.h)
        eo := Ease(r.o)
        bg := Lerp(cRow, cRowHover, eh)
        for c in r.bgs
            c.Opt("+Background" bg)
        r.dot.SetFont("c" Lerp(cDotOff, cOvBlue, eo))
        r.nm.SetFont("c" Lerp(cNameOff, cOvText, eo))
        r.pen.SetFont("c" Lerp(bg, cOvBlue, eh))
        if r.editable
            r.code.SetFont("c" Lerp(bg, cOvBlue, eh))
        if r.bound
            r.key.SetFont("c" Lerp(cOvMuted, cOvText, eh))
        else
            r.key.SetFont("c" Lerp(bg, cOvMuted, eh))

        pb := Lerp(cPillOff, cOvBlue, eo)
        ph := Lerp(cPillOffHov, cAccentHov, eo)
        r.pill.Opt("+Background" Lerp(pb, ph, eh))
        r.pill.SetFont("c" Lerp(cOvMuted, cOnAcc, eo))
        txt := (eo >= 0.5) ? "ON" : "OFF"
        if txt != r.ptxt {
            r.ptxt := txt
            r.pill.Text := txt
        }
        for c in r.bgs
            c.Redraw()
        r.pill.Redraw()
    }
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

    if toastActive {
        frac := (toastEnd - now) / toastDur
        if (frac <= 0) {
            HideToast()
        } else {
            try tProg.Move(, , Max(1, Round(tw * frac)))
        }
    }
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
    global tg, tBar, tProg, tTitle, tSub, tx, ty, tw, th
    global toastActive
    if tg {
        toastActive := false
        tg.Destroy()
    }
    tw := Round(300 * dpi)
    th := Round(62 * dpi)
    tx := A_ScreenWidth - tw - Round(24 * dpi)
    ty := Round(24 * dpi)
    barW := Round(5 * dpi)
    progH := Max(2, Round(3 * dpi))
    textX := Round(18 * dpi)
    textW := tw - Round(30 * dpi)
    titleY := Round(8 * dpi)
    titleH := Round(26 * dpi)
    subY := Round(34 * dpi)
    subH := Round(20 * dpi)

    tg := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 +E0x80000 +E0x20")
    tg.BackColor := cOvBg
    tg.MarginX := 0
    tg.MarginY := 0
    tBar := tg.Add("Text", "x0 y0 w" barW " h" (th - progH) " Background" cOvBlue, "")
    tg.SetFont("s11 bold c" cOvText, "Segoe UI")
    tTitle := tg.Add("Text", "x" textX " y" titleY " w" textW " h" titleH " 0x200", "")
    tg.SetFont("s9 norm c" cOvMuted, "Segoe UI")
    tSub := tg.Add("Text", "x" textX " y" subY " w" textW " h" subH " 0x200", "")
    tProg := tg.Add("Text", "x0 y" (th - progH) " w" tw " h" progH " Background" cOvBlue, "")
    RoundWindow(tg.Hwnd, cOvBlue)
    fadeItems["toast"] := {gui: tg, alpha: 0, target: 0, shown: false, show: ShowToastWin
        , off: 0, offT: 0, startOff: Round(34 * dpi), baseX: tx}
}

ShowToastWin() {
    tg.Show("NoActivate x" (tx + Round(fadeItems["toast"].off)) " y" ty " w" tw " h" th)
}

ShowToast(title, sub, accent) {
    global toastEnd, toastActive
    tTitle.Text := title
    tSub.Text := sub
    tBar.Opt("+Background" accent)
    tProg.Opt("+Background" accent)
    tProg.Move(, , tw)
    tBar.Redraw()
    tProg.Redraw()
    toastEnd := A_TickCount + toastDur
    toastActive := true
    SetFade(fadeItems["toast"], toastAlpha)
}

HideToast() {
    global toastActive
    toastActive := false
    SetFade(fadeItems["toast"], 0)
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
    global ov, ovPool, ovTitle, ovCount, ovLine, ovHint, ovGrip, ovDone
    if ov {
        fadeItems.Delete("ov")
        ov.Destroy()
    }
    exs := editMode ? "" : " +E0x20"
    ov := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000 +E0x80000" exs)
    ov.BackColor := cOvBg
    ov.MarginX := 0
    ov.MarginY := 0
    ov.SetFont("s11 c" cOvText, "Segoe UI")

    ovTitle := ov.Add("Text", "x0 y0 w10 h10 0x200", "Active macros")
    ovCount := ov.Add("Text", "x0 y0 w10 h10 0x200 Right", "0")
    ovLine  := ov.Add("Text", "x0 y0 w10 h1 Background" cOvBorder, "")

    ovPool := []
    files := ListMacros()
    for name in files
        PoolAdd(name, DisplayName(name), OvKeyText(name), false)
    if files.Length = 0 {
        PoolAdd("", "Example macro", "F6", true)
        PoolAdd("", "Another macro", "Hold F7", true)
    }

    ovHint := ov.Add("Text", "x0 y0 w10 h10", "Drag to move`nDrag the corner to resize")
    ovGrip := ov.Add("Text", "x0 y0 w10 h10 Background" cOvBlue, "")
    ovGrip.OnEvent("Click", (*) => 0)
    ovDone := ov.Add("Text", "x0 y0 w10 h10 0x200 Center Background" cOvBlue, "Done")
    ovDone.OnEvent("Click", (*) => ExitEdit())

    RoundWindow(ov.Hwnd, editMode ? cOvBlue : cOvBorder)
    fadeItems["ov"] := {gui: ov, alpha: 0, target: 0, shown: false, show: ShowOv
        , off: 0, offT: 0, startOff: 0, baseX: 0}
    UpdateOverlay(true)
}

PoolAdd(name, disp, key, sample) {
    ov.SetFont("s8 c" cOvBlue, "Segoe UI Symbol")
    d := ov.Add("Text", "x0 y0 w8 h8 0x200 Center", Chr(0x25CF))
    ov.SetFont("s11 c" cOvText, "Segoe UI")
    n := ov.Add("Text", "x0 y0 w10 h10 0x200", disp)
    k := ov.Add("Text", "x0 y0 w10 h10 0x200 Right", key)
    ovPool.Push({name: name, dot: d, nm: n, key: k, sample: sample})
}

ShowOv() {
    ov.Show("NoActivate x" ovX " y" ovY " w" ovW " h" ovH)
}

LayoutOverlay() {
    global ovShown, ovW, ovH
    s := ovScale * dpi
    fs := Max(7, Round(11 * ovScale))
    W := Round(ovBaseW * ovScale * dpi)
    headH := Round(34 * s)
    rowH := Round(32 * s)
    pad := Round(14 * s)
    dotW := Round(16 * s)
    keyW := Round(96 * s)
    cntW := Round(34 * s)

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

    ovTitle.SetFont("s" fs " bold c" cOvText, "Segoe UI")
    ovTitle.Move(pad, 0, W - pad * 2 - cntW, headH)
    ovCount.SetFont("s" fs " bold c" cOvBlue, "Segoe UI")
    ovCount.Move(W - pad - cntW, 0, cntW, headH)
    ovCount.Text := ovShown.Length
    ovLine.Move(0, headH - 1, W, 1)

    for e in ovPool {
        e.dot.Visible := false
        e.nm.Visible := false
        e.key.Visible := false
    }

    y := headH
    for e in ovShown {
        e.dot.SetFont("s" Max(6, fs - 3) " c" cOvBlue, "Segoe UI Symbol")
        e.nm.SetFont("s" fs " norm c" cOvText, "Segoe UI")
        e.key.SetFont("s" Max(7, fs - 1) " norm c" cOvMuted, "Segoe UI")
        e.dot.Move(pad, y, dotW, rowH)
        nx := pad + dotW + Round(4 * s)
        e.nm.Move(nx, y, W - nx - keyW - pad, rowH)
        e.key.Move(W - pad - keyW, y, keyW, rowH)
        e.dot.Visible := true
        e.nm.Visible := true
        e.key.Visible := true
        y += rowH
    }

    ovHint.Visible := editMode
    ovGrip.Visible := editMode
    ovDone.Visible := editMode
    if editMode {
        barH := Round(44 * s)
        gripS := Max(10, Round(14 * s))
        dW := Round(58 * s)
        dH := Round(24 * s)
        dX := W - dW - gripS - Round(6 * s)
        ovHint.SetFont("s" Max(7, fs - 2) " norm c" cOvMuted, "Segoe UI")
        ovHint.Move(pad, y + Round(6 * s), dX - pad - Round(6 * s), barH - Round(8 * s))
        ovDone.SetFont("s" Max(7, fs - 1) " bold c" cOnAcc, "Segoe UI")
        ovDone.Move(dX, y + (barH - dH) // 2 - Round(3 * s), dW, dH)
        ovGrip.Move(W - gripS, y + barH - gripS, gripS, gripS)
        y += barH
    }

    ovW := W
    ovH := y
    try ov.Move(, , W, y)
}

UpdateOverlay(instant := false) {
    try hdrCount.Text := running.Count " active"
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
    global resizing, ovScale
    if (!editMode || !ov || resizing)
        return
    if (hwnd = ov.Hwnd) {
        PostMessage(0xA1, 2, 0, , "ahk_id " hwnd)   ; drag the window
    } else if (hwnd = ovGrip.Hwnd) {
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
    }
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

Elapsed(name) {
    sec := (A_TickCount - started.Get(name, A_TickCount)) // 1000
    if sec >= 3600
        return Format("{}:{:02}:{:02}", sec // 3600, Mod(sec // 60, 60), Mod(sec, 60))
    return Format("{:02}:{:02}", sec // 60, Mod(sec, 60))
}

LogAdd(name, what) {
    logs.InsertAt(1, FormatTime(, "HH:mm:ss") "   " DisplayName(name) "  -  " what)
    if logs.Length > 200
        logs.Pop()
    try actCtl.Value := LogText()
}

LogText() {
    out := ""
    for line in logs
        out .= line "`r`n"
    return out = "" ? "Nothing yet. Turn a macro on." : out
}

ActivityPage(X, top) {
    global actCtl
    g.SetFont("s11 bold c" cOvText, "Segoe UI")
    g.Add("Text", "x" (X + 20) " y" (top + 14) " w300 h24", "Activity")
    g.SetFont("s9 norm c" cOvText, "Consolas")
    actCtl := g.Add("Edit", "x" (X + 20) " y" (top + 46) " w372 h280 ReadOnly Multi -E0x200 Background" cCard, LogText())
    g.SetFont("s10 norm c" cOvText, "Segoe UI")
    AddBtn("Clear", X + 20, top + 338, ClearLog)
}

ClearLog(*) {
    global logs := []
    try actCtl.Value := LogText()
}

UpdateTimes() {
    for name, r in rows {
        txt := running.Has(name) ? Elapsed(name) : ""
        try {
            if r.tm.Text != txt
                r.tm.Text := txt
        }
    }
    for e in ovPool {
        if running.Has(e.name) {
            txt := DisplayName(e.name) "   " Elapsed(e.name)
            try {
                if e.nm.Text != txt
                    e.nm.Text := txt
            }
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
    global latestSha, latestMsg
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
            try updWhat.Text := WhatsNew()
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
