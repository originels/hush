; What Hush adds to Tauri's installer.

; An update starts while the Hush that asked for it is still closing. Tauri would then try to close it, and give up
; without a word when Windows says it cannot: wait for its file to be free first, ten seconds at most.
!macro NSIS_HOOK_PREINSTALL
  ${If} $UpdateMode = 1
  ${AndIf} ${FileExists} "$INSTDIR\${MAINBINARYNAME}.exe"
    StrCpy $R8 0
    ${Do}
      ClearErrors
      FileOpen $R9 "$INSTDIR\${MAINBINARYNAME}.exe" a
      ${IfNot} ${Errors}
        FileClose $R9
        ${ExitDo}
      ${EndIf}
      Sleep 100
      IntOp $R8 $R8 + 1
    ${LoopUntil} $R8 >= 100
  ${EndIf}
!macroend
