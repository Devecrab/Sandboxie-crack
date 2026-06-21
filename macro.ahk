#Persistent
CoordMode, Imagesearch, Window
SetDefaultMouseSpeed, 0
SetBatchLines, -1

#Include Gdip_all.ahk
pToken := Gdip_StartUp()

; =========================================================
; [필수] 클라이언트 좌표계를 스크린 좌표로 변환하기 위한 헬퍼
; =========================================================
GetClientOrigin(hwnd, ByRef ox, ByRef oy)
{
    VarSetCapacity(pt, 8, 0)
    NumPut(0, pt, 0, "Int")
    NumPut(0, pt, 4, "Int")
    ; ClientToScreen(hwnd, &pt) : pt(0,0)을 스크린 기준으로 변환
    if !DllCall("User32.dll\ClientToScreen", "Ptr", hwnd, "Ptr", &pt)
        return 0
    ox := NumGet(pt, 0, "Int")
    oy := NumGet(pt, 4, "Int")
    return 1
}

; 클라이언트 좌표 (x1,y1,x2,y2) 로 캡처 비트맵 만들기
CaptureClientRect(hwnd, x1, y1, x2, y2)
{
    if (!GetClientOrigin(hwnd, ox, oy))
        return 0

    ; 끝점 포함 (+1)
    w := (x2 - x1) + 1
    h := (y2 - y1) + 1
    if (w <= 0 || h <= 0)
        return 0

    sx := ox + x1
    sy := oy + y1
    return Gdip_BitmapFromScreen(sx "|" sy "|" w "|" h)
}

; ===== 이미지 비트맵 메모리 로드 =====
global monsterBitmaps := []
global gyBitmaps := []

global monsterFiles := ["hnmin01.bmp","hnmin02.bmp","hnmin03.bmp","hnmin04.bmp", "hngek01.bmp","hngek02.bmp","hngek03.bmp","hngek04.bmp", "hndo01.bmp","hndo02.bmp","hndo03.bmp","hndo04.bmp"]

global gyFiles := ["gyfront.bmp", "gyright.bmp", "gyleft.bmp", "gyback.bmp"]

; 시작 시 모든 이미지를 메모리에 로드
LoadAllBitmaps()
{
	debugN := "이미지메모리"
    global monsterBitmaps, monsterFiles, gyBitmaps, gyFiles

    Loop, % monsterFiles.Length()
    {
        filepath := monsterFiles[A_Index]
        pBitmap := Gdip_CreateBitmapFromFile(filepath)
        if (pBitmap)
        {
            monsterBitmaps.Push(pBitmap)
        }
        else
        {
            MsgBox, "몬스터 이미지 로드 실패": %filepath%
        }
    }

    Loop, % gyFiles.Length()
    {
        filepath := gyFiles[A_Index]
        pBitmap := Gdip_CreateBitmapFromFile(filepath)
        if (pBitmap)
        {
            gyBitmaps.Push(pBitmap)
        }
        else
        {
            MsgBox, "GY 이미지 로드 실패": %filepath%
        }
    }
}

LoadAllBitmaps()

; =========================================================
; [수정됨] 빠른 이미지 서치 - LockBits 사용
; =========================================================

; 비트맵 데이터를 잠그고 포인터 반환
LockBitmapData(pBitmap, ByRef width, ByRef height, ByRef stride, ByRef scan0)
{
    Gdip_GetImageDimensions(pBitmap, width, height)
    if (width <= 0 || height <= 0)
        return 0

    VarSetCapacity(BitmapData, 32, 0)
    VarSetCapacity(Rect, 16, 0)
    NumPut(width, Rect, 8, "UInt")
    NumPut(height, Rect, 12, "UInt")

    ; ImageLockModeRead = 1, PixelFormat32bppARGB = 0x26200A
    result := DllCall("gdiplus\GdipBitmapLockBits", "Ptr", pBitmap, "Ptr", &Rect, "UInt", 1, "Int", 0x26200A, "Ptr", &BitmapData)
    if (result != 0)
        return 0

    stride := NumGet(BitmapData, 8, "Int")
    scan0 := NumGet(BitmapData, 16, "Ptr")
    return &BitmapData
}

UnlockBitmapData(pBitmap, pBitmapData)
{
    DllCall("gdiplus\GdipBitmapUnlockBits", "Ptr", pBitmap, "Ptr", pBitmapData)
}

; 빠른 픽셀 읽기 (LockBits 사용)
GetPixelFast(scan0, stride, x, y)
{
    return NumGet(scan0 + y * stride + x * 4, 0, "UInt")
}

; 빠른 색상 비교
ColorMatchFast(color1, color2, variation)
{
    r1 := (color1 >> 16) & 0xFF
    g1 := (color1 >> 8) & 0xFF
    b1 := color1 & 0xFF

    r2 := (color2 >> 16) & 0xFF
    g2 := (color2 >> 8) & 0xFF
    b2 := color2 & 0xFF

    return (Abs(r1-r2) <= variation && Abs(g1-g2) <= variation && Abs(b1-b2) <= variation)
}

; [수정됨] 빠른 이미지 서치 - LockBits 버전
FastImageSearch(pBitmapHaystack, pBitmapNeedle, variation := 10)
{
    ; Haystack 잠금
    pDataHay := LockBitmapData(pBitmapHaystack, hayW, hayH, hayStride, hayScan0)
    if (!pDataHay)
        return 0

    ; Needle 잠금
    pDataNeedle := LockBitmapData(pBitmapNeedle, needleW, needleH, needleStride, needleScan0)
    if (!pDataNeedle) {
        UnlockBitmapData(pBitmapHaystack, pDataHay)
        return 0
    }

    if (needleW > hayW || needleH > hayH) {
        UnlockBitmapData(pBitmapHaystack, pDataHay)
        UnlockBitmapData(pBitmapNeedle, pDataNeedle)
        return 0
    }

    result := 0
    needleFirstPixel := GetPixelFast(needleScan0, needleStride, 0, 0)

    ; 스텝 크기 (속도 vs 정확도 트레이드오프)
    stepX := 2
    stepY := 2

    y := 0
    while (y <= hayH - needleH)
    {
        x := 0
        while (x <= hayW - needleW)
        {
            hayPixel := GetPixelFast(hayScan0, hayStride, x, y)

            if (ColorMatchFast(hayPixel, needleFirstPixel, variation))
            {
                ; 첫 픽셀 매치 - 나머지 확인
                matched := 1
                checkStep := Max(1, Floor(needleW / 8))

                ny := 0
                while (ny < needleH && matched)
                {
                    nx := 0
                    while (nx < needleW && matched)
                    {
                        hayColor := GetPixelFast(hayScan0, hayStride, x + nx, y + ny)
                        needleColor := GetPixelFast(needleScan0, needleStride, nx, ny)

                        if (!ColorMatchFast(hayColor, needleColor, variation))
                            matched := 0

                        nx += checkStep
                    }
                    ny += checkStep
                }

                if (matched)
                {
                    result := x "," y
                    goto FastSearchDone
                }
            }
            x += stepX
        }
        y += stepY
    }

    FastSearchDone:
    UnlockBitmapData(pBitmapHaystack, pDataHay)
    UnlockBitmapData(pBitmapNeedle, pDataNeedle)
    return result
}

; [수정됨] 빠른 영역 내 이미지 서치
FastImageSearchArea(pBitmapHaystack, pBitmapNeedle, startX, startY, variation := 10)
{
    pDataHay := LockBitmapData(pBitmapHaystack, hayW, hayH, hayStride, hayScan0)
    if (!pDataHay)
        return 0

    pDataNeedle := LockBitmapData(pBitmapNeedle, needleW, needleH, needleStride, needleScan0)
    if (!pDataNeedle) {
        UnlockBitmapData(pBitmapHaystack, pDataHay)
        return 0
    }

    if (needleW > hayW || needleH > hayH) {
        UnlockBitmapData(pBitmapHaystack, pDataHay)
        UnlockBitmapData(pBitmapNeedle, pDataNeedle)
        return 0
    }

    result := 0
    needleFirstPixel := GetPixelFast(needleScan0, needleStride, 0, 0)

    y := startY
    while (y <= hayH - needleH)
    {
        if (y = startY)
            x := startX
        else
            x := 0

        while (x <= hayW - needleW)
        {
            hayPixel := GetPixelFast(hayScan0, hayStride, x, y)

            if (ColorMatchFast(hayPixel, needleFirstPixel, variation))
            {
                matched := 1
                checkStep := Max(1, Floor(needleW / 8))

                ny := 0
                while (ny < needleH && matched)
                {
                    nx := 0
                    while (nx < needleW && matched)
                    {
                        hayColor := GetPixelFast(hayScan0, hayStride, x + nx, y + ny)
                        needleColor := GetPixelFast(needleScan0, needleStride, nx, ny)

                        if (!ColorMatchFast(hayColor, needleColor, variation))
                            matched := 0

                        nx += checkStep
                    }
                    ny += checkStep
                }

                if (matched)
                {
                    result := x "," y
                    goto FastSearchAreaDone
                }
            }
            x += 1
        }
        y += 1
    }

    FastSearchAreaDone:
    UnlockBitmapData(pBitmapHaystack, pDataHay)
    UnlockBitmapData(pBitmapNeedle, pDataNeedle)
    return result
}

; =========================================================
; [교체] 빠른 이미지 탐지 (FastImageSearch 사용)
; =========================================================

FindMonsterOptimized(hwnd, x1, y1, x2, y2, ByRef foundX := "", ByRef foundY := "", variation := 10)
{
	debugN := "몬스터최적화"
    global monsterBitmaps

    pBitmapScreen := CaptureClientRect(hwnd, x1, y1, x2, y2)
    if (!pBitmapScreen)
        return 0

    found := 0
    Loop, % monsterBitmaps.Length()
    {
        pNeedle := monsterBitmaps[A_Index]
        pos := FastImageSearch(pBitmapScreen, pNeedle, variation)

        if (pos)
        {
            coords := StrSplit(pos, ",")
            foundX := x1 + coords[1]
            foundY := y1 + coords[2]
            found := 1
            break
        }
    }

    Gdip_DisposeImage(pBitmapScreen)
    return found
}

FindGyOptimized(hwnd, x1, y1, x2, y2, ByRef ssx := "", ByRef ssy := "", variation := 10)
{
	debugN := "케릭최적화"
    global gyBitmaps

    pBitmapScreen := CaptureClientRect(hwnd, x1, y1, x2, y2)
    if (!pBitmapScreen)
        return 0

    found := 0
    Loop, % gyBitmaps.Length()
    {
        pNeedle := gyBitmaps[A_Index]
        pos := FastImageSearch(pBitmapScreen, pNeedle, variation)
        if (pos)
        {
            coords := StrSplit(pos, ",")
            ssx := x1 + coords[1]
            ssy := y1 + coords[2]
            found := 1
            break
        }
    }

    Gdip_DisposeImage(pBitmapScreen)
    return found
}


CountMonstersOptimized(ByRef totalCount, ByRef sameCount, wideX1, wideY1, wideX2, wideY2, nearX1, nearY1, nearX2, nearY2)
{
	debugN := "몬-카운트"
    global monsterBitmaps

    totalCount := 0
    sameCount := 0

    pBitmapScreen := Gdip_BitmapFromScreen(wideX1 "|" wideY1 "|" (wideX2-wideX1) "|" (wideY2-wideY1))

    if (!pBitmapScreen)
    {
        return 0
    }

    nearRelX1 := nearX1 - wideX1
    nearRelY1 := nearY1 - wideY1
    nearRelX2 := nearX2 - wideX1
    nearRelY2 := nearY2 - wideY1

    foundPositions := []

    Loop, % monsterBitmaps.Length()
    {
        pBitmapNeedle := monsterBitmaps[A_Index]
        searchX := 0
        searchY := 0

        Loop, 20
        {
            pos := FastImageSearchArea(pBitmapScreen, pBitmapNeedle, searchX, searchY, 10)

            if (!pos)
            {
                break
            }

            coords := StrSplit(pos, ",")
            fx := coords[1]
            fy := coords[2]

            isDuplicate := 0
            for idx, prevPos in foundPositions
            {
                if (Abs(fx - prevPos.x) < 40 && Abs(fy - prevPos.y) < 40)
                {
                    isDuplicate := 1
                    break
                }
            }

            if (!isDuplicate)
            {
                foundPositions.Push({x: fx, y: fy})
                totalCount += 1

                if (fx >= nearRelX1 && fx <= nearRelX2 && fy >= nearRelY1 && fy <= nearRelY2)
                {
                    sameCount += 1
                }
            }

            searchX := fx + 40

            Gdip_GetImageDimensions(pBitmapScreen, screenW, screenH)
            if (searchX >= screenW)
            {
                searchX := 0
                searchY := fy + 40
                if (searchY >= screenH)
                {
                    break
                }
            }
        }
    }

    Gdip_DisposeImage(pBitmapScreen)
    return 1
}


; --- 텔레그램 알림 설정 ---
tg_token  := "8553630379:AAHkOlfBy2sz0f0Nq7lTFrD2ObFR0NalQ3s"
tg_chatid := "6077911248"

SendTelegram(msg)
{
    global tg_token, tg_chatid
    cmd := "curl -s -X POST ""https://api.telegram.org/bot" . tg_token . "/sendMessage"" "
        . "-d ""chat_id=" . tg_chatid . """ "
        . "-d ""text=" . msg . """"
    RunWait, %ComSpec% /c %cmd%,, Hide
}

;────────────────────────────────────────────
; 전역 변수 초기화
debugN			:= "초기화"

movecount       := 1
movecompassline := 0
movecompassst   := 1
movecounton     := 0
movecountona    := 0
lineoff         := 0
ssstoff         := 0
movecompassston := 0
MMXone          := 0

px              := 0
py              := 0

nextt           := 0
hpup            := 1
intabc          := 1
freez           := 0
lighting        := 0
cuz             := 0
poi             := 0
healing         := 0
deltime         := 20
Counton         := 0
action          := 3
moveon          := 0
moveonA         := 0
tabon           := 0
manaup          := 0
onaction        := 0
ChecklowX       := 0
ChecklowY       := 0
Mcx             := 0
Mcy             := 0
lowhp			:= 0

startMM         := 1
tempnext        := 0

MMXC            := 0
MMYC            := 0
MMX             := 0
MMY             := 0
Mx              := 0
Mxx             := 0
Mxxx            := 0
My              := 0
Myy             := 0
Myyy            := 0

preswitch       := 0
preMMX          := 0
preMMY          := 0
MMcount         := 0
MMcountd        := 0
MMcountout      := 0

NoneMonsterAX   := 150
NoneMonsterAY   := 80
NoneMonsterBX   := 1360
NoneMonsterBY   := 750

NoneMonsterAX1   := 150
NoneMonsterAY1   := 80
NoneMonsterBX1   := 680
NoneMonsterBY1   := 750

NoneMonsterAX2   := 680
NoneMonsterAY2   := 80
NoneMonsterBX2   := 1360
NoneMonsterBY2   := 750

totalCount := 0
sameCount := 0

findAX          := 150
findAY          := 80
findBX          := 1360
findBY          := 750
findABOFF       := 0

MoveCheckDifferX:= 0
MoveCheckDifferY:= 0

next_move       := 0
MoveCheck       := 0

dgeulcheckr     := 0
dgeulchecks     := 0

gateon          := 1
intabc          := 0
actionoff       := 0
actionstack     := 0
actionstackoff  := 0

next_mapon      := 1
movecountA      := 1
nextmapout      := 1
nextmapouton    := 1
pickup          := 1

othertarget     := 0
hellfire        := 1
same            := 1
sameon 			:= 1
jipok           := 1
pokryu          := 1
talmyeong       := 1

magi            := 1
manpa           := 1
hoche           := 1
bomu			:= 0
hondon			:= 1

saywhat         := 1
redsaywhat      := 1
bluesaywhat     := 1
sajahud         := 1
sajahudsay      := 1
noattact        := 0

checkstate		:= 0

cu              := 5
Ahp             := 0
A               := 0
PreviousA       := 0
gojumo          := 0

tempnext        := 0
MoveCf			:= 0
wayon           := 0
MMXP 			:= 0
MMYP 			:= 0

;────────────────────────────────────────────
; 좌표 배열
pxArr := [29, 29, -1,  7,  7, 10, 10, -1,  8,  8, -1,  8,  8,  5,  5,  5, 10, 10, 30, 12, 12,  9,  9, 20,  5,  5, 40, 35, 35, 40, 13, 13, 15, 15, 21, 21, 21,  8,  8, -1, 35, 35,  8,  8, -1, 13, 13, 15, 15, -1,  9,  9, 10, 10, -1, 11, 11, 23, 23, 10, 10,  4,  4,  4, 10, 10, 31, 31, 40, 21, 21,  9,  9, 30,  9,  9,  3,  3, 16, 16,  6, 16, 16,  3,  3,  6,  6, 16,  9,  9, 16, 16, 10, 10, -1,  9,  9, 21, 21, -1, 31, 31, 10, 10,  4,  4,  4, 10, 10, 23, 23, 11, 11, 41, 10, 10,  9,  9, 21, 15, 15, 13, 13, 31,  8,  8, 35, 35, 41,  8,  8, 21, 21, 21, 15, 15, 13, 13, -1, 35, 35, -1,  5,  5, -1,  9,  9, 12, 12, -1, 10, 10,  5,  5,  5,  8,  8, 31,  8,  8, 21, 10, 10,  7,  7, 41, 29, 29]
pyArr := [31,  8,  8, 36, 16, 16,  6,  6, 37,  6,  6, 27, 12, 12, -1, 14, 14,  5,  5, 36, 26, 26,  5,  5, 36,  5,  5, 36,  6,  6, 47, 32, 32, 16, 16, -1, 37, 37,  6,  6, 17, 10, 10,  6,  6, 27, 16, 16,  5,  5, 36, 15, 15,  6,  6, 37, 24, 24, 14, 14, 10, 10, -1, 30, 30, 11, 11,  2,  2, 33, 18, 18,  5,  5, 36, 23, 23, 10, 10, -1, 20, 20,  7,  7, 20, 20, 31,  9,  9, 14, 14, 23, 23, 36, 36,  5, 17, 17, 33, 33,  2, 11, 11, 30, 30, 41, 10, 10, 14, 14, 24, 24, 37, 37,  6, 15, 15, 36, 36,  5, 16, 16, 27, 27,  6, 10, 10, 17, 17,  6, 37, 37, 51, 16, 16, 32, 32, 47, 47,  6, 36, 36,  5, 36, 36,  5, 26, 26, 36, 36,  5, 14, 14, 31, 12, 12, 27, 27,  6, 37, 37,  6, 16, 16, 36, 36,  8, 31]

;────────────────────────────────────────────
; 목표 윈도우 제목 및 타이머 설정
targetTitle := "MapleStory Worlds-옛날바람"

SetTimer, saywhat, 5100
SetTimer, redsaywhat, 5100
SetTimer, pickup, 20000
SetTimer, bomu, 160000
SetTimer, hondon, 2400
SetTimer, CheckActiveWindow, 2000
return

saywhat:
    saywhat := 0
return

hondon:
    hondon := 0
return

redsaywhat:
    redsaywhat := 0
return

bomu:
	bomu := 0
return

pickup:
    pickup := 0
return

CheckActiveWindow:
    WinGetTitle, currentWindow, A
    if (currentWindow != targetTitle)
    {
        WinActivate, %targetTitle%
    }
return


;────────────────────────────────────────────
; 메인 루프 (F3키 실행)
F3::
Loop
{
	;caps 항상끄기
	SetCapsLockState, Off

	debugN := "감지기"
	; ====== 공통 헬퍼 ======
	ImgFound(x1, y1, x2, y2, opt, file) {
		global x, y
		ImageSearch, x, y, %x1%, %y1%, %x2%, %y2%, %opt% %file%
		return (ErrorLevel = 0)
	}

	AlertAndRelease(tag, beepHz := 750, beepMs := 1200, delay := 40) {
		SendTelegram(tag)
		SoundBeep, %beepHz%, %beepMs%
		Sleep, %delay%
		HandleHealRelease()
		Sleep, %delay%
	}

	SetAction5(delay := 40) {
		global action
		Sleep, %delay%
		action := 5
	}

	; ====== 본문 로직 ======
	debugN := "감지1"

	; 2) hpbar 감지 → 퍼즐 상황 처리
	if (ImgFound(940, 780, 1034, 840, "*Fast *40", "hupoong4.bmp")) {
		AlertAndRelease("puzzle")
		action := 5
		; 여기서 더 진행할지 여부는 취향.
		; 바로 아래 death 체크까지는 봐야 한다면 return하지 말고 그대로 둠.
	}
	debugN := "감지2"
	; 3) oldmpzero 감지 → 사망/부활 처리
	if (ImgFound(1741, 870, 1765, 884, "*20", "oldmpzero.bmp")) {
		SendTelegram("death")
		SoundBeep, 750, 1200
		Sleep, 40
		debugN := "감지3"
		; revive.bmp가 "없을 때만" 부활 시도
		if (!ImgFound(500, 200, 800, 500, "*30", "revive.bmp")) {
			; 힐 해제
			Sleep, 40
			HandleHealRelease()
			Sleep, 40

			; Shift+Z, Shift+Q
			Send, {Shift Down}
			Sleep, 40
			Send, z
			Sleep, 40
			Send, q
			Sleep, 400
			Send, {Shift Up}

			; 방향+엔터
			Sleep, 1400
			SendInput, 우
			Sleep, 100
			SendInput, {Enter}
			Sleep, 200

			action := 5
		}
	}

	debugN := "감지2.5"
	hwnd := WinExist(targetTitle)
	if (!hwnd) {
		debugN := "윈도우없음"
		Sleep, 100
		continue
	}

	debugN := "케릭찾기"
	if (FindGyOptimized(hwnd, findAX, findAY, findBX, findBY, ssx, ssy))
	{
		debugN := "감지4"
		NoneMonsterAX := ssx - 60
		NoneMonsterAY := ssy - 60
		NoneMonsterBX := ssx + 60
		NoneMonsterBY := ssy + 100

		if (NoneMonsterAX < 150)
		{
			NoneMonsterAX := 150
		}
		if (NoneMonsterAY < 80)
		{
			NoneMonsterAY := 80
		}
		if (NoneMonsterBX > 1360)
		{
			NoneMonsterBX := 1360
		}
		if (NoneMonsterBY > 750)
		{
			NoneMonsterBY := 750
		}

		NoneMonsterAX1 := ssx - 220
		NoneMonsterAY1 := ssy - 200
		NoneMonsterBX1 := ssx + 220
		NoneMonsterBY1 := ssy + 260

		if (NoneMonsterAX1 < 150)
		{
			NoneMonsterAX1 := 150
		}
		if (NoneMonsterAY1 < 80)
		{
			NoneMonsterAY1 := 80
		}
		if (NoneMonsterBX1 > 1360)
		{
			NoneMonsterBX1 := 1360
		}
		if (NoneMonsterBY1 > 750)
		{
			NoneMonsterBY1 := 750
		}
	}

    if (action = 3)
    {
		; 1) 500억 경험치시 귀환 (최우선)
		if (ImgFound(1575, 920, 1584, 933, "*Fast *1", "500.bmp")) {
			; expfull 알림 + 힐 해제
			AlertAndRelease("expfull")

			; 귀환/확인 키 (U, A)
			Sleep, 40
			Send, {u}
			Sleep, 40
			Send, {a}

			action := 5
			Sleep, 600000
			return  ; 루프 안이면 return 대신 continue/goto로 교체
		}

		Imagesearch, x, y, 1715, 267, 1731, 289, *Fast *120 yeom.bmp
		if (ErrorLevel = 1)
		{
			debugN := "케릭발견"
			SendTelegram("char_on")
			HandleHealRelease()
			sleep, 100
			send, {s}
			Sleep, 200
			gojumo := 1
			action := 5
		}

		;누가  말걸면 안녕하세요 하고 주막으로 가기
		if (saywhat = 0)
		{
			Imagesearch, ssx, ssy, 190, 840, 212, 971, *40 saywhatud2.bmp
			if (ErrorLevel = 0)
			{
				samx := ssx
				samy := ssy + 16
			}
			else
			{
				samx := 190
				samy := 840
			}
			Imagesearch, ssx, ssy, %samx%, %samy%, 212, 971, *40 saywhatud2.bmp
			if (ErrorLevel = 1)
			{
				Imagesearch, ssx, ssy, 216, %samy%, 294, 971, *40 saywhatudo.bmp
				if (ErrorLevel = 0)
				{
					debugN := "일반채팅"
					SendTelegram("nomal_hello")
					HandleHealRelease()
					gojumo := 1
					saywhat := 1
					action := 5
				}
			}
		}

		if (redsaywhat = 0)
		{
			Imagesearch, ssx, ssy, 216, 840, 294, 971, *40 redsaywhatudo.bmp
			if (ErrorLevel = 0)
			{
				debugN := "외치기"
				SendTelegram("shout_hello")
				HandleHealRelease()
				gojumo := 1
				redsaywhat := 1
			}
		}

		if (gojumo = 1)
		{
			loop, 3
			{
				send, {esc}
				sleep, 10
				send, {9 up}
				sleep, 10
				Send, {right up}
				sleep, 10
				Send, {down up}
				sleep, 10
				Send, {left up}
				sleep, 10
				Send, {up up}
				sleep, 10
				send, {9 up}
				sleep, 40
			}
			sleep, 40
			send, {esc}
			sleep, 200
			Send, {Alt down}
			Sleep, 10
			Send, {2}
			Sleep, 10
			Send, {Alt up}
			sleep, 200
			send, {enter}
			sleep, 400
			send, {esc}
			sleep, 1400
			send, {u}
			sleep, 400
			send, {a}
			sleep, 200
			action := 5
			gojumo := 0
		}

		debugN := "이동상태"

		; 컴퍼스 읽기 (수평 성분)
		if (movecompassline = 0)
		{
			Loop, 10
			{
				targetFile := "P" . (A_Index - 1) . ".bmp"
				Imagesearch, x, y, 1652,974,1655,978, *Fast *1 %targetFile%
				if (ErrorLevel = 0)
					Mx := (A_Index - 1)
			}
			Loop, 5
			{
				targetFile := "P" . (A_Index - 1) . ".bmp"
				Imagesearch, x, y, 1634,974,1637,978, *Fast *1 %targetFile%
				if (ErrorLevel = 0)
					Mxx := (A_Index - 1) * 10
			}
		}
		; 컴퍼스 읽기 (수직 성분)
		if (movecompassst = 0)
		{
			Loop, 10
			{
				targetFile := "P" . (A_Index - 1) . ".bmp"
				Imagesearch, x, y, 1742,974,1745,978, *Fast *1 %targetFile%
				if (ErrorLevel = 0)
					My := (A_Index - 1)
			}
			Loop, 6
			{
				targetFile := "P" . (A_Index - 1) . ".bmp"
				Imagesearch, x, y, 1724,974,1727,978, *Fast *1 %targetFile%
				if (ErrorLevel = 0)
					Myy := (A_Index - 1) * 10
			}
		}

		MMX := Mx + Mxx
		MMY := My + Myy
		MMXC := Abs(MMX - preMMX)
		MMYC := Abs(MMY - preMMY)

		;풀피되면 힐 멈추기 - 마력 아끼기
		PixelSearch, x, y, 1594, 889, 1594, 889, 0x080408,,Fast RGB
		if (Errorlevel = 1)
		{
			Sleep, 80
			SendInput, {9 up}
			Sleep, 40
		}

        if (nextmapout = 0)
        {
            if (MMXC > 5)
                MMX := preMMX
            if (MMYC > 5)
                MMY := preMMY
        }
        if (nextmapout = 1)
        {
            Loop, 10
            {
                targetFile := "P" . (A_Index - 1) . ".bmp"
                Imagesearch, x, y, 1742,974,1745,978, *Fast *1 %targetFile%
                if (ErrorLevel = 0)
                    My := (A_Index - 1)
            }
            Loop, 6
            {
                targetFile := "P" . (A_Index - 1) . ".bmp"
                Imagesearch, x, y, 1724,974,1727,978, *Fast *1 %targetFile%
                if (ErrorLevel = 0)
                    Myy := (A_Index - 1) * 10
            }
            MMY := My + Myy
            nextmapout := 0
        }

        if (preMMX = MMX && preMMY = MMY)
        {
            MMcount++
			MMcountout++
            PixelSearch, x, y, 1592,889,1592,889, 0x080408,,Fast RGB
            if (ErrorLevel = 0)
                MMcountd := 0
            else
                MMcountd++
        }
        else
        {
            MMcount := 0, MMcountd := 0, MMcountout := 0, MoveCf := 0
        }

        if (MMcount > 7)
        {
            action   := 1
            noattact := 0
            moveon   := 0
            MMcount  := 0, MMcountd := 0
        }
		if (MMcountout > 14)
        {
            sleep, 220
			send, {u}
			sleep, 400
			send, {a}
			sleep, 400
			action := 5
        }
        preMMX := MMX, preMMY := MMY

        ; movecount에 따른 목표 좌표를 pxArr, pyArr에서 읽음
        if (movecount >= 1 && movecount <= 168)
        {
            currPx := pxArr[movecount]
            currPy := pyArr[movecount]
        }
        else if (movecount = 169)
        {
            movecount := 1
            Sleep, 40
            goto, gotofirst
        }

		MMXP := Abs(MMX - currPx)
		MMYP := Abs(MMY - currPy)

        if (MMX = currPx || currPx = 99)
        {
            Send, {right up}{left up}
            movecompassline := 1, movecompassst := 0
            if (tempnext = 0)
                nextmapout := 1, tempnext := 1
        }
        if (MMY = currPy)
        {
            Send, {down up}{up up}
            movecompassline := 0, movecompassst := 1
            if (tempnext = 0)
                nextmapout := 1, tempnext := 1
        }

        if (MMX = currPx && MMY = currPy && MMX >= 0)
        {
            movecount++
            movecompassline := 0, movecompassst := 1
			sleep, 5
			Send, {right up}{right up}
			sleep, 5
			Send, {down up}{down up}
			sleep, 5
			Send, {left up}{left up}
			sleep, 5
			Send, {up up}{up up}
        }

		if (currPx = 99 && MMY = currPy)
        {
            movecount++
            movecompassline := 0, movecompassst := 1
			sleep, 5
			Send, {right up}{right up}
			sleep, 5
			Send, {down up}{down up}
			sleep, 5
			Send, {left up}{left up}
			sleep, 5
			Send, {up up}{up up}
        }

		; 지도 이동 (Mapoper) ? 전진/후진 매핑 배열을 이용하여 처리
        for index, mapping in mappingForward
        {
            if (movecount = mapping.from)
            {
                currMappingFile := mapping.file
                Imagesearch, x, y, 826,61,836,80, *Fast *5 %currMappingFile%
                if (ErrorLevel = 0)
                {
                    movecount := mapping.to
                    movecompassline := 0, movecompassst := 1, nextmapout := 1
					sleep, 5
					Send, {right up}{right up}
					sleep, 5
					Send, {down up}{down up}
					sleep, 5
					Send, {left up}{left up}
					sleep, 5
					Send, {up up}{up up}
					sleep, 5
                    goto, gotofirst
                }
            }
        }
        for index, mapping in mappingBackward
        {
            if (movecount = mapping.from)
            {
                currMappingFile := mapping.file
                Imagesearch, x, y, 826,61,836,80, *Fast *5 %currMappingFile%
                if (ErrorLevel = 0)
                {
                    movecount := mapping.to
                    movecompassline := 0, movecompassst := 1, nextmapout := 1
					sleep, 5
					Send, {right up}{right up}
					sleep, 5
					Send, {down up}{down up}
					sleep, 5
					Send, {left up}{left up}
					sleep, 5
					Send, {up up}{up up}
					sleep, 5
                    goto, gotofirst
                }
            }
        }

		if (movecompassline = 0)
		{
			if (MMX < currPx)
			{
				if (MMXP <= 1)
				{
					Send, {right up}
					sleep, 1
					Send, {right}
				}
				else
				{
					Send, {right down}
				}
			}
			if (MMX > currPx)
			{
				if (MMXP <= 1)
				{
					Send, {left up}
					sleep, 1
					Send, {left}
				}
				else
				{
					Send, {left down}
				}
			}
			if (MMcountd > 7)
				movecompassline := 1, movecompassst := 0, MMcountd := 0
		}
		if (movecompassst = 0)
		{
			if (MMY < currPy)
			{
				if (MMYP <= 1)
				{
					Send, {down up}
					sleep, 1
					Send, {down}
				}
				else
				{
					Send, {down down}
				}
			}
			if (MMY > currPy)
			{
				if (MMYP <= 1)
				{
					Send, {up up}
					sleep, 1
					Send, {up}
				}
				else
				{
					Send, {up down}
				}
			}
			if (MMcountd > 7)
				movecompassline := 0, movecompassst := 1, MMcountd := 0
		}

        if (FindMonsterOptimized(hwnd, NoneMonsterAX, NoneMonsterAY, NoneMonsterBX, NoneMonsterBY))
		{
			debugN := "몹발견"
			action   := 1
			noattact := 0
			moveon   := 0
			MMcount  := 0
			MMcountd := 0
		}
    }

    if (action = 0)
    {
		debugN := "몬스터체크(최적화)"

		CountMonstersOptimized(totalCount, sameCount, NoneMonsterAX1, NoneMonsterAY1, NoneMonsterBX1, NoneMonsterBY1, NoneMonsterAX, NoneMonsterAY, NoneMonsterBX, NoneMonsterBY)

		if (sameCount >= 3)
		{
			sameon := 0
		}

		debugN := "딜체크"
		Imagesearch, x, y, 1198, 700, 1201, 1010, *1 helldelay.bmp
		if (Errorlevel = 0)
		{
			hellfire := 1
			startX := x + 106
			startY := y
			endX := x + 107
			endY := y + 15
			Imagesearch, x, y, %startX%, %startY%, %endX%, %endY%, *Fast *1 hellzero.bmp
			if (ErrorLevel = 0)
			{
				startX := x + 8
				startY := y
				endX := x + 9
				endY := y + 15
				Imagesearch, x, y, %startX%, %startY%, %endX%, %endY%, *Fast *1 hellzero.bmp
				if (ErrorLevel = 0)
				{
					hellfire := 0
				}
			}
		}
		else
		{
			hellfire := 0
		}


		Imagesearch, x, y, 1296, 700, 1297, 1010, *1 talmyeong.bmp
		if (Errorlevel = 1)
		{
			talmyeong := 0
		}
		else
		{
			talmyeong := 1
		}

		Imagesearch, x, y, 1220, 700, 1221, 1010, *1 samedelay.bmp
		if (Errorlevel = 1)
		{
			same := 0
		}
		else
		{
			same := 1
		}

		Imagesearch, x, y, 1202, 700, 1203, 1010, *1 jipok2.bmp
		if (Errorlevel = 1)
		{
			jipok := 0
		}
		else
		{
			jipok := 1
		}

		Imagesearch, x, y, 1234, 700, 1235, 1010, *1 pokryu2.bmp
		if (Errorlevel = 1)
		{
			pokryu := 0
		}
		else
		{
			pokryu := 1
		}

		Imagesearch, x, y, 1280, 700, 1281, 1010, *1 magi.bmp
		if (Errorlevel = 1)
		{
			magi := 0
		}
		else
		{
			magi := 1
		}

		Imagesearch, x, y, 1232, 700, 1233, 1010, *1 hoche.bmp
		if (Errorlevel = 1)
		{
			hoche := 0
		}
		else
		{
			hoche := 1
		}

		Imagesearch, x, y, 1270, 700, 1270, 1010, *1 manpa.bmp
		if (Errorlevel = 1)
		{
			manpa := 0
		}
		else
		{
			manpa := 1
		}

		Imagesearch, x, y, 1741, 896, 1765, 910, *10 oldmpzero.bmp
		if (Errorlevel = 0)
		{
			debugN := "마나0"
			Send, {Ctrl down}
			Sleep, 10
			Send, {u}
			Sleep, 10
			Send, {Ctrl up}
		}
		else
		{
			PixelSearch, x, y, 1600, 915, 1600, 915, 0x080408,,Fast RGB
			if (Errorlevel = 0)
			{
				debugN := "공증1"
				;마력을 쓰면 MMcountout 리셋
				MMcountout := 0
				tabonCome()
				debugN := "공증2"
				Sleep, 40
				SendShiftedKey("z", 5, 5, 10)
				Send, {l}
				Sleep, 5
				;체력 씹히는거 리셋 키
				debugN := "공증3"
				SendInput, {9 up}
				sleep, 40
				SendInput, {9 down}
				sleep, 40
				While (true)  ; 무한 반복 시작
				{
					PixelSearch, x, y, 1752, 889, 1752, 889, 0x080408,, Fast RGB
					if (ErrorLevel = 1)
					{
						debugN := "공증4"
						break
						Sleep, 40
					}
					PixelSearch, x, y, 1741, 870, 1765, 884, *20 oldmpzero.bmp
					if (ErrorLevel = 0)
					{
						break
						Sleep, 40
					}
				}
				SendInput, {4 down}

				;헬파 후 마나가 29 이하로 남았을 때 동동주 먹게하는 코드
				PixelSearch, x, y, 1600, 915, 1600, 915, 0x080408,,Fast RGB
				if (Errorlevel = 0)
				{
					Send, {Ctrl down}
					Sleep, 10
					Send, {u}
					Sleep, 10
					Send, {Ctrl up}
				}
			}
			Else
			{
				PixelSearch, x, y, 1750, 889, 1750, 889, 0x080408,,Fast RGB
				if (Errorlevel = 0)
				{
					debugN := "체력체크"
					;마력이 풀이고 모든 마법이 딜이 있는 상태에 체력이 깎였을 때 다시 체 올리는 코드
					if (tabon = 0)
					{
						debugN := "탭온체력"
						tabonCome()
						sleep, 40
						;체력 씹히는거 리셋 키
						SendInput, {9 up}
						sleep, 40
						SendInput, {9 down}
						sleep, 40
						While (true)  ; 무한 반복 시작
						{
							PixelSearch, x, y, 1750, 889, 1750, 889, 0x080408,, Fast RGB
							if (ErrorLevel = 1)
							{
								debugN := "탭체온"
								break
								Sleep, 40
							}
							PixelSearch, x, y, 1741, 870, 1765, 884, *20 oldmpzero.bmp
							if (ErrorLevel = 0)
							{
								break
								Sleep, 40
							}
						}
						SendInput, {4 down}
					}

					;빨탭이 잘못지정되었거나 키씹힘 등으로 체력이 "저체력"상태일 경우 체 올리는 코드
					PixelSearch, x, y, 1758, 889, 1758, 889, 0x080408,,Fast RGB
					if (Errorlevel = 0)
					{
						debugN := "저체력"
						sleep, 40
						;체력 씹히는거 리셋 키
						SendInput, {4 up}
						SendInput, {9 up}
						sleep, 40
						SendInput, {9 down}
						While (true)  ; 무한 반복 시작
						{
							debugN := "저회복"
							PixelSearch, x, y, 1732, 889, 1732, 889, 0x080408,, Fast RGB
							if (ErrorLevel = 1)
							{
								break
								Sleep, 40
							}
							Sleep, 140
							PixelSearch, x, y, 1741, 870, 1765, 884, *20 oldmpzero.bmp
							if (ErrorLevel = 0)
							{
								break
								Sleep, 40
							}
							Sleep, 40
						}
						PixelSearch, x, y, 400, 990, 400, 990, 0xFFFFFF,, Fast RGB
						if (ErrorLevel = 0)
						{
							send, {home}
							Sleep, 40
							send, {tab}
						}
					}
				}
				else
				{
					debugN := "마법시전"
					;제대로 힐을 멈추게 하기 위한 슬립 추가
					HandleHealRelease()

					if (bomu = 0)
					{
						bomu := 1
						sleep, 40
						;체력 씹히는거 리셋 키
						SendInput, {4 up}
						SendInput, {9 up}

						sleep, 40
						send, {s}
						Sleep, 80

						tabonCome()
						sleep, 40
						SendInput, {9 down}
						sleep, 480

						SendShiftedKey("z", 5, 5, 10)
						Sleep, 40
						Send, {o}
						Sleep, 620

						SendShiftedKey("z", 5, 5, 10)
						Sleep, 40
						Send, {p}
						Sleep, 80

						HandleHealRelease()
					}
					else
					{
						Imagesearch, x, y, 1419, 464, 1454, 590, *120 bo25.bmp
						if (Errorlevel = 1)
						{
							send, {s}
							Sleep, 80
							;체력 씹히는거 리셋 키
							SendInput, {4 up}
							SendInput, {9 up}
						}
						Imagesearch, x, y, 1419, 464, 1454, 590, *120 mu25.bmp
						if (Errorlevel = 1)
						{
							send, {s}
							Sleep, 80
							;체력 씹히는거 리셋 키
							SendInput, {4 up}
							SendInput, {9 up}
						}
						Imagesearch, x, y, 1419, 464, 1454, 590, *120 bo25.bmp
						if (Errorlevel = 1)
						{
							tabonCome()
							sleep, 40
							SendInput, {9 down}
							sleep, 480

							SendShiftedKey("z", 5, 5, 10)
							Send, {o}
							Sleep, 80

							HandleHealRelease()
						}
						Imagesearch, x, y, 1419, 464, 1454, 590, *120 mu25.bmp
						if (Errorlevel = 1)
						{
							tabonCome()
							sleep, 40
							SendInput, {9 down}
							sleep, 480

							SendShiftedKey("z", 5, 5, 10)
							Send, {p}
							Sleep, 80
							HandleHealRelease()
						}
					}

					if (magi = 0)
					{
						if (totalCount >= 2)
						{
							SendShiftedKey("z", 5, 5, 10)
							Sleep, 40
							Send, {v}
							sleep, 480
							magi := 1
							goto movetops
						}
					}

					if (pokryu = 0)
					{
						if (totalCount >= 7)
						{
							debugN := "폭류유성"
							Sleep, 40
							tabonCome()
							Sleep, 40
							SendInput, {9 down}
							SendInput, {4 down}
							Sleep, 1800

							HandleHealRelease()

							Send, {Shift Down}
							Sleep, 10
							Send, {z}
							Sleep, 10
							Send, {Shift Up}
							Sleep, 40
							Send, {n}
							sleep, 40
							pokryu := 1
							goto movetops
						}
					}

					if (jipok = 0)
					{
						if (totalCount >= 7)
						{
							debugN := "지폭지술"
							Sleep, 40
							tabonCome()
							Sleep, 40
							SendInput, {9 down}
							SendInput, {4 down}
							Sleep, 1800

							HandleHealRelease()

							Send, {Shift Down}
							Sleep, 10
							Send, {z}
							Sleep, 10
							Send, {Shift Up}
							Sleep, 40
							Send, {x}
							sleep, 40
							jipok := 1
							goto movetops
						}
					}

					if (same = 0)
					{
						if (sameCount >= 3)
						{
							if (sameon = 0)
							{
								debugN := "삼매"
								Sleep, 40
								tabonCome()
								Sleep, 40
								SendInput, {9 down}
								SendInput, {4 down}
								Sleep, 140

								HandleHealRelease()

								same := 1
								sameon := 1
								Sleep, 40
								send, {2}
								Sleep, 40
								send, {home}
								Sleep, 40
								send, {Enter}
								Sleep, 40
								goto, movetops
							}
						}
					}

					if (hellfire = 0)
					{
						debugN := "헬파"
						Sleep, 80
						send, {4}
						Sleep, 10
						send, {home}
						Sleep, 10
						keys := ["{up}", "{right}", "{down}", "{left}"]
						Send, % keys[Mod(wayon++, 4) + 1]
						Sleep, 10
						send, {Enter}
						Sleep, 40
						send, {1}
						Sleep, 40
						send, {Enter}
						hellfire := 1
						goto, movetops
					}

					if (talmyeong = 0)
					{
						debugN := "탈명"
						send, {4}
						Sleep, 10
						send, {right}
						Sleep, 40
						send, {Enter}
						Sleep, 40
						Send, {0}
						Sleep, 40
						send, {Enter}
						Sleep, 80
						talmyeong := 1
						goto, movetops
					}

					Imagesearch, x, y, %NoneMonsterAX%, %NoneMonsterAY%, %NoneMonsterBX%, %NoneMonsterBY%, *5 allblack.bmp
					if (Errorlevel = 0)
					{
						SendInput, {5}
						SendInput, {8}
					}

					PixelSearch, x, y, 1758, 889, 1758, 889, 0x080408,,Fast RGB
					if (Errorlevel = 1)
					{
						if (hondon = 0)
						{
							hondon := 1
							;내 케릭 주변 1칸씩 몹이 4마리 이상일 때 혼돈해서 한번에 4방 맞고 공증하다가 죽지 않게하기
							if (sameCount >= 3)
							{
								debugN := "혼돈***"
								Sleep, 40
								send, {7}
								Sleep, 80
								send, {home}
								Sleep, 80
								keys := ["{up}", "{right}", "{down}", "{left}"]
								Send, % keys[Mod(wayon++, 4) + 1]
								Sleep, 140
								send, {enter}
								Sleep, 40
							}
						}
						else
						{
							loop, 3
							{
								debugN := "중독"
								Sleep, 80
								send, {3}
								Sleep, 20
								send, {right}
								Sleep, 20
								send, {Enter}

								PixelSearch, x, y, 1756, 889, 1756, 889, 0x080408,, Fast RGB
								if (ErrorLevel = 0)
								{
									break
								}

								PixelSearch, x, y, 1700, 915, 1700, 915, 0x080408,,Fast RGB
								if (Errorlevel = 0)
								{
									Imagesearch, x, y, 1500, 788, 1504, 792, *1 notargetd.bmp
									if (Errorlevel = 0)
									{
										break
									}
								}
							}
						}
					}

					movetops:
					{
						debugN := "마법마무리"
						Imagesearch, x, y, 1497, 664, 1506, 799, *2 notargetc.bmp
						if (Errorlevel = 0)
						{
							Sleep, 80
							SendInput, {tab}
							Sleep, 40
							SendInput, {right}
							Sleep, 40
							SendInput, {enter}
							Sleep, 40
							action := 3
							sameon := 1
							tabonCome()
							Sleep, 10
							SendInput, {9 down}
							SendInput, {4 down}
						}
					}
				}
			}
		}
    }

    if (action = 1)
    {
		debugN := "이동키업"
		Send, {right up}
		sleep, 10
		Send, {down up}
		sleep, 10
		Send, {left up}
		sleep, 10
		Send, {up up}
		sleep, 10
		HandleHealRelease()
		action := 0
    }

    gotofirst:

	if (action = 5)
    {
		send, {esc}
		sleep, 10
		Send, {right up}
		sleep, 10
		Send, {down up}
		sleep, 10
		Send, {left up}
		sleep, 10
		Send, {up up}
		sleep, 10
		Imagesearch, x, y, 500, 200, 800, 500, *30 revive.bmp
		if (ErrorLevel = 0)
		{
			Imagesearch, x, y, 1741, 870, 1765, 884, *20 oldmpzero.bmp
			if (ErrorLevel = 0)
			{
				Send, {Alt down}
				Sleep, 10
				Send, {9}
				Sleep, 10
				Send, {Alt up}
				Sleep, 10
			}
			else
			{
				Send, {Alt down}
				Sleep, 10
				Send, {3}
				Sleep, 10
				Send, {Alt up}
				Sleep, 800
				Send, {u}
				Sleep, 10
				Send, {a}
				Sleep, 40
				action := 7
			}
		}
		else
		{
			sleep, 80
			Imagesearch, x, y, 940, 780, 1034, 840, *Fast *40 hupoong4.bmp
			if (ErrorLevel = 1)
			{
				Sleep, 40
				MMcountout := 0
				action := 6
			}
		}
	}

	if (action = 6)
    {
		Send, {right up}
		sleep, 10
		Send, {down up}
		sleep, 10
		Send, {left up}
		sleep, 10
		Send, {up up}
		sleep, 10
		HandleHealRelease()
		Sleep, 40
		if (FindMonsterOptimized(hwnd, NoneMonsterAX, NoneMonsterAY, NoneMonsterBX, NoneMonsterBY))
		{
			action   := 1
			noattact := 0
			moveon   := 0
			MMcount  := 0
			MMcountd := 0
		}
	}
}
return


windowon()
{
    global targetTitle
    WinGetTitle, currentWindow, A
    if (currentWindow != targetTitle)
	{
        WinActivate, %targetTitle%
    }
}

tabonCome()
{
	global tabon, debugN
	debugN := "탭온"
	tabon := 1
	Sleep, 80
	Send, {tab}
	Sleep, 80
	Send, {home}
	Sleep, 80
	Send, {tab}
}

SendShiftedKey(key, preSleep := 5, postSleep := 5, finalSleep := 0)
{
    Send, {Shift down}
    if (preSleep > 0)
    {
        Sleep, %preSleep%
    }
    Send, {%key%}
    if (postSleep > 0)
    {
        Sleep, %postSleep%
    }
    Send, {Shift up}
    if (finalSleep > 0)
    {
        Sleep, %finalSleep%
    }
}

HandleHealRelease()
{
	global tabon, debugN
	debugN := "키 리셋"
	tabon := 0
	Sleep, 5
	SendInput, {4 up}
	Sleep, 5
	SendInput, {9 up}
	Sleep, 5
	Send, {esc}
}



;────────────────────────────────────────────
; 단축키

F2::Pause
F4::ExitApp

F5::
Send, {esc}
Sleep, 80
Send, {Shift Down}
Sleep, 40
Send, {z}
Sleep, 40
Send, {Shift Up}
Sleep, 80
Send, {z}
Sleep, 180
Send, {3}
Sleep, 180
Send, {Enter}
return

F6::
Loop
{
	Imagesearch, x, y, 1260, 700, 1230, 1010, *1 samedelay.bmp
	if (Errorlevel = 0)
	{
		x := x - 4
		y := y + 18
		same := 1
		MouseMove, %x%, %y%
		Imagesearch, x, y, %x%, %y%, 1283, 1010, *1 samedelay2.bmp
		if (Errorlevel = 0)
		{
			same := 0
			MouseMove, %x%, %y%
		}
	}
	else
	{
		same := 1
		MouseMove, %x%, %y%
	}
}
return

F7::
Loop
{
	Imagesearch, x, y, 940, 780, 1034, 840, *Fast *40 hupoong4.bmp
	if (ErrorLevel = 0)
	{
		SoundBeep, 900, 1200
		Sleep, 400
	}
	MouseMove, 940, 780
	Sleep, 400
	MouseMove, 1034, 780
	Sleep, 400
	MouseMove, 1034, 840
	Sleep, 400
	MouseMove, 940, 840
	Sleep, 400
}
return

NumpadDiv::
Imagesearch, x, y, 1715, 267, 1731, 289, *Fast *30 yeom.bmp
if (ErrorLevel = 0)
{
    MouseMove, %x%, %y%
    Sleep, 400
    MsgBox, %x% %y%
}
return

NumpadMult::
Imagesearch, aa, bb, 880, 816, 1652, 1000, *Fast *30 500.bmp
if (ErrorLevel = 0)
{
	SoundBeep, 750, 800
	action := 5
}
return


Ins::
Sleep, 140
SendShiftedKey("z", 5, 5, 10)
Send, {s}
Sleep, 140
return

Del::
Sleep, 140
Send, {Alt down}
Sleep, 40
Send, {4}
Sleep, 40
Send, {Alt up}
Sleep, 140
return

home::
Sleep, 140
SendShiftedKey("z", 5, 5, 10)
Send, {z}
Sleep, 140
Send, {2}
Sleep, 140
Send, {enter}
Sleep, 140
return

F11::
Sleep, 140
SendShiftedKey("z", 5, 5, 10)
Send, {z}
Sleep, 140
Send, {2}
Sleep, 140
Send, {enter}
Sleep, 140
return

Pgup::
Sleep, 140
SendShiftedKey("z", 5, 5, 10)
Send, {z}
Sleep, 140
Send, {4}
Sleep, 140
Send, {enter}
Sleep, 140
return

PgDn::
Sleep, 140
SendShiftedKey("z", 5, 5, 10)
Send, {z}
Sleep, 140
Send, {3}
Sleep, 140
Send, {enter}
Sleep, 140
return

End::
action := 5
Sleep, 140
HandleHealRelease()
Sleep, 140
Send, {Ctrl down}
Sleep, 40
Send, {u}
Sleep, 40
Send, {Ctrl up}
Sleep, 140
SendShiftedKey("z", 5, 5, 10)
Sleep, 40
Send, {Shift down}
Sleep, 40
Send, {m}
Sleep, 40
Send, {Shift up}
return

;────────────────────────────────────────────
; GUI
F1::
Gui, 2:New, +AlwaysOnTop
Gui, 2:Add, Text, x10 y10 w250 h20 vMoveonText, moveon 상태: %moveon%
Gui, 2:Add, Text, x10 y30 w250 h20 vMovecountText, movecount: %movecount%
Gui, 2:Add, Text, x10 y50 w250 h20 vpxText, px: %currPx%
Gui, 2:Add, Text, x10 y70 w250 h20 vpyText, py: %currPy%
Gui, 2:Add, Text, x10 y90 w250 h20 vMMXText, MMX: %MMX%
Gui, 2:Add, Text, x10 y110 w250 h20 vMMYText, MMY: %MMY%
Gui, 2:Add, Text, x10 y130 w250 h20 vactionText, action: %action%
Gui, 2:Add, Text, x10 y150 w250 h20 vtabonText, tabon: %tabon%
Gui, 2:Add, Text, x10 y170 w250 h20 vlowhpText, lowhp: %lowhp%
Gui, 2:Add, Text, x10 y190 w250 h20 vdebugNText, debugN: %debugN%
Gui, 2:Add, Text, x10 y210 w250 h20 vhondon, hondon: %hondon%
Gui, 2:Add, Text, x10 y230 w250 h20 vsameonText, sameon: %sameon%
Gui, 2:Add, Text, x10 y250 w250 h20 vMMcountoutText, MMcountout: %MMcountout%
Gui, 2:Add, Text, x10 y270 w250 h20 vsameCountText, sameCount: %sameCount%
Gui, 2:Add, Text, x10 y290 w250 h20 vtotalCountText, totalCount: %totalCount%
Gui, 2:Show, x1787 y693 w130 h310, 상태 창
SetTimer, UpdateActionText, 30
Gui, 2:+HwndMyGuiHwnd
OnMessage(0x21, "WM_MOUSEACTIVATE")

;────────────────────────────────────────────
; 지도 이동 매핑 배열
mappingForward := []
mappingForward.Push({from:  3, to:  4, file: "HMAP3.bmp"})
mappingForward.Push({from:  8, to:  9, file: "HMAP4.bmp"})
mappingForward.Push({from: 11, to: 12, file: "HMAP5.bmp"})
mappingForward.Push({from: 15, to: 16, file: "HMAP6.bmp"})
mappingForward.Push({from: 19, to: 20, file: "HMAP7.bmp"})
mappingForward.Push({from: 24, to: 25, file: "HMAP8.bmp"})
mappingForward.Push({from: 27, to: 28, file: "HMAP9.bmp"})
mappingForward.Push({from: 30, to: 31, file: "HMAP10.bmp"})
mappingForward.Push({from: 36, to: 37, file: "HMAP11.bmp"})
mappingForward.Push({from: 40, to: 41, file: "HMAP12.bmp"})
mappingForward.Push({from: 45, to: 46, file: "HMAP13.bmp"})
mappingForward.Push({from: 50, to: 51, file: "HMAP14.bmp"})
mappingForward.Push({from: 55, to: 56, file: "HMAP15.bmp"})
mappingForward.Push({from: 63, to: 64, file: "HMAP16.bmp"})
mappingForward.Push({from: 69, to: 70, file: "HMAP17.bmp"})
mappingForward.Push({from: 74, to: 75, file: "HMAP18.bmp"})
mappingForward.Push({from: 80, to: 81, file: "HMAP19.bmp"})
mappingForward.Push({from: 87, to: 88, file: "HMAP18.bmp"})
mappingForward.Push({from: 95, to: 96, file: "HMAP17.bmp"})
mappingForward.Push({from:100, to:101, file: "HMAP16.bmp"})
mappingForward.Push({from:106, to:107, file: "HMAP15.bmp"})
mappingForward.Push({from:114, to:115, file: "HMAP14.bmp"})
mappingForward.Push({from:119, to:120, file: "HMAP13.bmp"})
mappingForward.Push({from:124, to:125, file: "HMAP12.bmp"})
mappingForward.Push({from:129, to:130, file: "HMAP11.bmp"})
mappingForward.Push({from:133, to:134, file: "HMAP10.bmp"})
mappingForward.Push({from:139, to:140, file: "HMAP9.bmp"})
mappingForward.Push({from:142, to:143, file: "HMAP8.bmp"})
mappingForward.Push({from:145, to:146, file: "HMAP7.bmp"})
mappingForward.Push({from:150, to:151, file: "HMAP6.bmp"})
mappingForward.Push({from:154, to:155, file: "HMAP5.bmp"})
mappingForward.Push({from:158, to:159, file: "HMAP4.bmp"})
mappingForward.Push({from:161, to:162, file: "HMAP3.bmp"})
mappingForward.Push({from:166, to:167, file: "HMAP2.bmp"})

mappingBackward := []
mappingBackward.Push({from:  4, to:  3, file: "HMAP2.bmp"})
mappingBackward.Push({from:  9, to:  8, file: "HMAP3.bmp"})
mappingBackward.Push({from: 12, to: 11, file: "HMAP4.bmp"})
mappingBackward.Push({from: 16, to: 15, file: "HMAP5.bmp"})
mappingBackward.Push({from: 20, to: 19, file: "HMAP6.bmp"})
mappingBackward.Push({from: 25, to: 24, file: "HMAP7.bmp"})
mappingBackward.Push({from: 28, to: 27, file: "HMAP8.bmp"})
mappingBackward.Push({from: 31, to: 30, file: "HMAP9.bmp"})
mappingBackward.Push({from: 37, to: 36, file: "HMAP10.bmp"})
mappingBackward.Push({from: 41, to: 40, file: "HMAP11.bmp"})
mappingBackward.Push({from: 46, to: 45, file: "HMAP12.bmp"})
mappingBackward.Push({from: 51, to: 50, file: "HMAP13.bmp"})
mappingBackward.Push({from: 56, to: 55, file: "HMAP14.bmp"})
mappingBackward.Push({from: 64, to: 63, file: "HMAP15.bmp"})
mappingBackward.Push({from: 70, to: 69, file: "HMAP16.bmp"})
mappingBackward.Push({from: 75, to: 74, file: "HMAP17.bmp"})
mappingBackward.Push({from: 81, to: 80, file: "HMAP18.bmp"})
mappingBackward.Push({from: 88, to: 87, file: "HMAP19.bmp"})
mappingBackward.Push({from: 96, to: 95, file: "HMAP18.bmp"})
mappingBackward.Push({from:101, to:100, file: "HMAP17.bmp"})
mappingBackward.Push({from:107, to:106, file: "HMAP16.bmp"})
mappingBackward.Push({from:115, to:114, file: "HMAP15.bmp"})
mappingBackward.Push({from:120, to:119, file: "HMAP14.bmp"})
mappingBackward.Push({from:125, to:124, file: "HMAP13.bmp"})
mappingBackward.Push({from:130, to:129, file: "HMAP12.bmp"})
mappingBackward.Push({from:134, to:133, file: "HMAP11.bmp"})
mappingBackward.Push({from:140, to:139, file: "HMAP10.bmp"})
mappingBackward.Push({from:143, to:142, file: "HMAP9.bmp"})
mappingBackward.Push({from:146, to:145, file: "HMAP8.bmp"})
mappingBackward.Push({from:151, to:150, file: "HMAP7.bmp"})
mappingBackward.Push({from:155, to:154, file: "HMAP6.bmp"})
mappingBackward.Push({from:159, to:158, file: "HMAP5.bmp"})
mappingBackward.Push({from:162, to:161, file: "HMAP4.bmp"})
mappingBackward.Push({from:167, to:166, file: "HMAP3.bmp"})

return

UpdateActionText:
GuiControl, 2:, MoveonText, moveon 상태: %moveon%
GuiControl, 2:, MovecountText, movecount: %movecount%
GuiControl, 2:, pxText, px: %currPx%
GuiControl, 2:, pyText, py: %currPy%
GuiControl, 2:, MMXText, MMX: %MMX%
GuiControl, 2:, MMYText, MMY: %MMY%
GuiControl, 2:, actionText, action: %action%
GuiControl, 2:, tabonText, tabon: %tabon%
GuiControl, 2:, lowhpText, lowhp: %lowhp%
GuiControl, 2:, debugNText, debugN: %debugN%
GuiControl, 2:, hondonText, hondon: %hondon%
GuiControl, 2:, sameonText, sameon: %sameon%
GuiControl, 2:, MMcountoutText, MMcountout: %MMcountout%
GuiControl, 2:, sameCountText, sameCount: %sameCount%
GuiControl, 2:, totalCountText, totalCount: %totalCount%
return

WM_MOUSEACTIVATE(wParam, lParam)
{
    global MyGuiHwnd
    if (wParam = MyGuiHwnd)
    {
        MouseMsg := NumGet(lParam + 0, 0, "UInt")
        Return 3
    }
    Return 0
}

2GuiClose:
Gui, 2:Destroy
return

GuiClose:
Gui, Destroy
return

F8::
PixelGetColor, set, 400, 990
MsgBox, %set%
return

F12::
	action := 0
return
