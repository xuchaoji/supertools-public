@echo off
setlocal EnableExtensions DisableDelayedExpansion
pushd "%~dp0" || exit /b 1

rem Prefer a valid override, then try the SDK, PATH and common installations.
set "studio="
if defined DEVECO_HOME call :tryStudio "%DEVECO_HOME%"
if not defined studio if defined DEVECO_SDK_HOME call :tryStudio "%DEVECO_SDK_HOME%\.."
if not defined studio for %%I in (hvigorw.bat) do if not "%%~$PATH:I"=="" call :tryStudio "%%~dp$PATH:I..\..\.."
if not defined studio for %%I in (devecostudio64.exe) do if not "%%~$PATH:I"=="" call :tryStudio "%%~dp$PATH:I.."
if not defined studio call :tryStudio "%ProgramFiles%\Huawei\DevEco Studio"
for /d %%I in ("%ProgramFiles%\Huawei\DS-*") do if not defined studio call :tryStudio "%%~fI"
if not defined studio goto :noDevEco

set "DEVECO_HOME=%studio%"
set "DEVECO_SDK_HOME=%studio%\sdk"
set "PATH=%studio%\tools\node;%studio%\tools\hvigor\bin;%DEVECO_SDK_HOME%\default\openharmony\toolchains;%PATH%"
echo [INFO] DevEco Studio: "%studio%"
call "%studio%\tools\hvigor\bin\hvigorw.bat" --mode project -p product=release -p buildMode=release -p requiredDeviceType=phone assembleApp --analyze=normal --parallel --incremental --daemon
set "result=%errorlevel%"
goto :finish

:tryStudio
if not exist "%~f1\tools\node\node.exe" exit /b 1
if not exist "%~f1\tools\hvigor\bin\hvigorw.bat" exit /b 1
if not exist "%~f1\sdk\" exit /b 1
set "studio=%~f1"
exit /b 0

:noDevEco
echo [ERROR] DevEco Studio with Node, Hvigor and SDK not found.
echo Set DEVECO_HOME to your DevEco Studio installation directory and retry.
set "result=1"

:finish
popd
pause
exit /b %result%
