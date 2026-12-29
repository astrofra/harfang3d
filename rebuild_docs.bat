@echo off
setlocal EnableExtensions DisableDelayedExpansion
set /a HG_BATCH_PAUSE_DEPTH+=1

rem Usage: rebuild_docs.bat [Release] [--open]
call :main %*
set "EXITCODE=%ERRORLEVEL%"
if %HG_BATCH_PAUSE_DEPTH% LEQ 1 if not defined HG_BATCH_NO_PAUSE pause
exit /b %EXITCODE%

:main
set "CONFIG=%~1"
if not defined CONFIG set "CONFIG=Release"
set "OPEN_DOCS=0"
if /I "%~2"=="--open" set "OPEN_DOCS=1"
if /I "%~1"=="--open" (
    set "CONFIG=Release"
    set "OPEN_DOCS=1"
)

call "%~dp0rebuild_static_docs.bat" "%CONFIG%"
if errorlevel 1 exit /b %ERRORLEVEL%

for %%I in ("%~dp0..\install\documentation\docs\harfang") do set "SOURCE=%%~fI"
set "DEST=%~dp0docs"
for %%F in (index.html doc.css search.js) do (
    if not exist "%SOURCE%\%%F" (
        echo Fichier genere introuvable : "%SOURCE%\%%F" 1>&2
        exit /b 1
    )
)
for %%R in ("%SOURCE%\reports\broken_local_links.txt" "%SOURCE%\reports\missing_images.txt" "%SOURCE%\reports\unresolved_links.txt") do (
    if not "%%~zR"=="0" echo Attention, consulter "%%~fR" 1>&2
)

rem Keep handwritten files and images from earlier releases in docs/.
echo Mise a jour de "%DEST%"...
cmake -E copy_directory "%SOURCE%" "%DEST%"
if errorlevel 1 exit /b %ERRORLEVEL%

echo Documentation mise a jour : "%DEST%\index.html"
if "%OPEN_DOCS%"=="1" start "" "%DEST%\index.html"
exit /b 0
