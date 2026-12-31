@echo off
setlocal
chcp 65001 > nul
cd /d "%~dp0"
set "cc=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
set "opts=/nologo /unsafe /platform:x64 /optimize /codepage:65001 /resource:reference.pcm,reference.pcm"
set "ico="
if exist Monitor.ico set "ico=/win32icon:Monitor.ico"
"%cc%" %opts% /target:winexe %ico% /out:AudioModelSwitch.exe Audio.cs Route.cs Mix.cs Native.cs Audition.cs Balance.cs BalanceDialog.cs Panel.cs || exit /b 1
"%cc%" %opts% /target:exe /out:ChannelTest.exe Audio.cs Route.cs Mix.cs Native.cs Audition.cs Balance.cs Test.cs || exit /b 1
if /i "%~1"=="--offline" (
    ChannelTest.exe --offline
) else (
    ChannelTest.exe
)
exit /b %errorlevel%
