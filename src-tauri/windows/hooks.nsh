; Borra el programa instalado (la app Rails y su Ruby). Solo si reconoce los archivos,
; porque la carpeta de instalación la puede elegir el usuario. Los datos del cliente
; están en %LOCALAPPDATA%\MulticarnesDatos y no se tocan.
!macro BorrarPrograma
  ${If} ${FileExists} "$INSTDIR\app\config\application.rb"
    RMDir /r "$INSTDIR\app"
  ${EndIf}
  ${If} ${FileExists} "$INSTDIR\ruby\bin\ruby.exe"
    RMDir /r "$INSTDIR\ruby"
  ${EndIf}
!macroend

; Al actualizar no puede quedar nada de la versión anterior: una migración o un
; initializer que ya no existe se seguiría cargando. Tauri corre este hook antes de
; cerrar la app abierta, por eso se cierra acá.
!macro NSIS_HOOK_PREINSTALL
  !insertmacro CheckIfAppIsRunning "$INSTDIR\${MAINBINARYNAME}.exe" "${PRODUCTNAME}"
  Sleep 1000
  !insertmacro BorrarPrograma
!macroend

; Se borra antes de que Tauri quite sus archivos, para incluir lo que bootsnap crea en app\tmp.
!macro NSIS_HOOK_PREUNINSTALL
  !insertmacro CheckIfAppIsRunning "$INSTDIR\${MAINBINARYNAME}.exe" "${PRODUCTNAME}"
  Sleep 1000
  !insertmacro BorrarPrograma
!macroend
