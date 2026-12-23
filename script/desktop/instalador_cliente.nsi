; Instalador para el cliente: el programa y sus datos en un solo .exe, sin preguntas.
; Lo compila el workflow build-windows.yml con -DSETUP, -DBASE y -DSALIDA.
Unicode true
!include LogicLib.nsh
!include FileFunc.nsh
LoadLanguageFile "${NSISDIR}/Contrib/Language files/Spanish.nlf"

!define DATOS "$LOCALAPPDATA\MulticarnesDatos\data"

Name "Multicarnes"
Caption "Instalación de Multicarnes"
OutFile "${SALIDA}"
Icon "../../src-tauri/icons/icon.ico"
RequestExecutionLevel user
ShowInstDetails nevershow
AutoCloseWindow true
Page instfiles

Var CarpetaPrograma

Section
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"

  ; Los datos van antes que el programa: si la app se abriera sin ellos, crearía una base vacía.
  ; Se copian con otro nombre y se renombran, para que un corte no deje una base a medias.
  ${If} ${FileExists} "${DATOS}\production.sqlite3"
    MessageBox MB_OK|MB_ICONINFORMATION "Esta PC ya tenía datos de Multicarnes. Se conservan esos datos y solo se actualiza el programa." /SD IDOK
  ${Else}
    DetailPrint "Copiando los datos..."
    CreateDirectory "${DATOS}"
    ClearErrors
    File "/oname=${DATOS}\production.sqlite3.nuevo" "${BASE}"
    Delete "${DATOS}\production.sqlite3-wal"
    Delete "${DATOS}\production.sqlite3-shm"
    ClearErrors
    Rename "${DATOS}\production.sqlite3.nuevo" "${DATOS}\production.sqlite3"
    ${If} ${Errors}
      MessageBox MB_OK|MB_ICONSTOP "No se pudieron copiar los datos. Avisá a soporte antes de usar Multicarnes." /SD IDOK
      SetErrorLevel 2
      Quit
    ${EndIf}
  ${EndIf}

  DetailPrint "Instalando Multicarnes. Tarda alrededor de un minuto..."
  File "/oname=$PLUGINSDIR\setup.exe" "${SETUP}"
  ExecWait '"$PLUGINSDIR\setup.exe" /S' $0
  ReadRegStr $CarpetaPrograma HKCU "Software\Multicarnes S.R.L.\Multicarnes" ""
  ${If} $0 != 0
  ${OrIfNot} ${FileExists} "$CarpetaPrograma\multicarnes.exe"
    MessageBox MB_OK|MB_ICONSTOP "No se pudo instalar Multicarnes (código $0). Revisá que la PC tenga internet y volvé a abrir este instalador." /SD IDOK
    SetErrorLevel 3
    Quit
  ${EndIf}

  ; La app hereda esta carpeta. Si fuera la temporal, Windows no podría borrarla.
  SetOutPath "$CarpetaPrograma"
  ${IfNot} ${Silent}
    Exec '"$CarpetaPrograma\multicarnes.exe"'
  ${EndIf}
SectionEnd
