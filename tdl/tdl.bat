@echo off
setlocal enabledelayedexpansion
chcp 65001 >nul 2>&1
title tdl downloader

cd /d "%~dp0"

set "TDL_EXE=%~dp0tdl.exe"
set "PROXY=http://127.0.0.1:7890"
set "NTP=ntp.aliyun.com"
set "THREADS=8"
set "CONCURRENCY=2"
set "DL_DIR=..\..\downloads\tdl"

if not exist "%TDL_EXE%" (
    echo.
    echo  [ERROR] tdl.exe not found. Keep it next to this script:
    echo          %~dp0
    echo.
    if not "%TDL_NOPAUSE%"=="1" pause
    exit /b 1
)

if "%~1"=="" goto usage
if /i "%~1"=="-h" goto usage
if /i "%~1"=="--help" goto usage
if /i "%~1"=="/?" goto usage

set "URLARGS="
set "EXTRA="
set "COUNT=0"

:parse
if "%~1"=="" goto ready
set "A=%~1"
if "!A:~0,1!"=="-" goto opt

:urlproc
rem --- drop the query string, and glue back what cmd.exe split on '='
set "CHK=!A:?=!"
if "!A!"=="!CHK!" goto addurl
set "TAIL=%~2"
if not defined TAIL goto striponly
if "!TAIL:~0,1!"=="-" goto striponly
set "A=!A!=!TAIL!"
shift
:striponly
rem keep the query string: ?comment=<id> is meaningful for tdl, and ?t=0 is ignored by tdl itself

:addurl
set "URLARGS=!URLARGS! -u "!A!""
set /a COUNT+=1
shift
goto parse

rem ==========================================================
rem  options
rem ==========================================================
:opt
rem  -u <link>  behaves like a bare link
if /i "!A!"=="-u" goto opturl
rem  aliases: -s / -o = -d (save dir),  -p = --proxy
if /i "!A!"=="-s" set "A=-d"
if /i "!A!"=="-o" set "A=-d"
if /i "!A!"=="-p" set "A=--proxy"

set "NEEDVAL=0"
for %%k in (-t -l -d -i -e -n -f --template --port --pool --delay --proxy --ntp --ns --storage --reconnect-timeout) do (
    if /i "!A!"=="%%k" set "NEEDVAL=1"
)
if "!NEEDVAL!"=="1" goto optval
set "EXTRA=!EXTRA! !A!"
shift
goto parse

:opturl
shift
if "%~1"=="" goto ready
set "A=%~1"
if "!A:~0,1!"=="-" goto opt
goto urlproc

:optval
shift
if "%~1"=="" goto ready
set "VAL=%~1"
rem  -t max  ->  -t 16
if /i "!A!"=="-t" if /i "!VAL!"=="max" set "VAL=16"
rem  proxy without scheme -> prepend http://
if /i "!A!"=="--proxy" (
    set "PV=!VAL!"
    set "PC=!PV::/=!"
    if "!PV!"=="!PC!" set "PV=http://!PV!"
    set "VAL=!PV!"
)
if /i "!A!"=="-t" goto setthreads
if /i "!A!"=="-l" goto setconc
if /i "!A!"=="-d" goto setdir
if /i "!A!"=="--proxy" goto setproxy
set "EXTRA=!EXTRA! !A! "!VAL!""
shift
goto parse

:setthreads
set "THREADS=!VAL!"
shift
goto parse

:setconc
set "CONCURRENCY=!VAL!"
shift
goto parse

:setdir
set "DL_DIR=!VAL!"
shift
goto parse

:setproxy
set "PROXY=!VAL!"
shift
goto parse

:ready
if %COUNT%==0 (
    echo.
    echo  [ERROR] no Telegram link detected.
    goto usage
)

for %%p in ("%DL_DIR%") do set "DLABS=%%~fp"
if not exist "%DLABS%" mkdir "%DLABS%" >nul 2>&1

rem ------------------------------------------------------------------
rem  proxy port self-heal
rem  Clash / mihomo mixed-port changes over time, so any hardcoded value
rem  will break eventually. If the configured port is not listening, call
rem  proxy_detect.ps1 once: it reads mixed-port from the mihomo named pipe,
rem  then Verge config.yaml, then scans common ports - and validates every
rem  candidate with a real HTTP CONNECT to t.me. Use the result for this run.
rem  (keep this block ASCII-only: cmd parses .bat with the ANSI codepage)
rem ------------------------------------------------------------------
set "PPORT=%PROXY:http://=%"
set "PPORT=%PPORT:https://=%"
for /f "tokens=2 delims=:" %%P in ("%PPORT%") do set "PPORT=%%P"
if not "%PPORT%"=="" (
    netstat -ano | findstr ":%PPORT%" | findstr "LISTENING" >nul 2>&1
    if errorlevel 1 (
        set "AUTOPROXY="
        for /f "usebackq delims=" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0proxy_detect.ps1"`) do set "AUTOPROXY=%%A"
        if defined AUTOPROXY (
            set "PROXY=!AUTOPROXY!"
            echo  [INFO] port %PPORT% is dead - auto detected proxy !AUTOPROXY!
        ) else (
            echo  [WARN] port %PPORT% is dead and no working proxy was found.
            echo         start your Clash/V2Ray client, or pass your own: -p HOST:PORT
        )
        echo.
    )
)

echo.
echo  ==========================================================
echo   links      : %COUNT%
echo   save to    : %DLABS%
echo   proxy      : %PROXY%
echo   clock sync : %NTP%
echo   threads    : %THREADS%   concurrent: %CONCURRENCY%
echo  ==========================================================
echo.

netstat -ano | findstr ":7890" | findstr "LISTENING" >nul 2>&1
if errorlevel 1 (
    echo  [WARN] port 7890 is not listening - is your proxy running?
    echo.
)

if "%TDL_DRYRUN%"=="1" (
    echo  [DRYRUN] command:
    echo  "%TDL_EXE%" dl !URLARGS! -d "%DLABS%" -t %THREADS% -l %CONCURRENCY% --skip-same --ntp %NTP% --proxy "%PROXY%" !EXTRA!
    echo.
    if not "%TDL_NOPAUSE%"=="1" pause
    exit /b 0
)

"%TDL_EXE%" dl !URLARGS! -d "%DLABS%" -t %THREADS% -l %CONCURRENCY% --skip-same --ntp %NTP% --proxy "%PROXY%" !EXTRA!
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo  [DONE] saved to: %DLABS%
) else (
    echo  [FAILED] tdl exit code %RC%
    echo.
    echo  Troubleshooting:
    echo    1. clock skew    -^> run as admin:  w32tm /resync
    echo    2. proxy offline -^> check port 7890
    echo    3. bad link      -^> can you open it in a browser?
)
echo.

if not "%TDL_NOPAUSE%"=="1" pause
exit /b %RC%

:usage
echo.
echo  tdl.bat  -  Telegram downloader (multi-threaded)
echo.
echo  Usage:
echo    tdl.bat ^<link^> [more links...] [options]
echo.
echo  Examples:
echo    tdl.bat https://t.me/example_channel/8907
echo    tdl.bat "https://t.me/example_channel/8907?t=0"
echo    tdl.bat -u https://t.me/example_channel/8907 -s D:\tg -t 16
echo    tdl.bat https://t.me/example_channel/8907 https://t.me/example_channel/8921
echo    tdl.bat https://t.me/example_channel/8921 --group
echo.
echo  Options (tdl native):
echo    --group       download the whole album/media group
echo    --serve       serve files over http for IDM / aria2
echo    --takeout     lower FloodWait risk
echo    -t 16         threads per file        (default 8)
echo    -l 4          concurrent files        (default 2)
echo    -d D:\tg      custom download folder
echo.
echo  Aliases accepted by this wrapper:
echo    -u ^<link^>     same as a bare link
echo    -s DIR         same as -d      (-o works too)
echo    -p HOST:PORT   same as --proxy (http:// added if missing)
echo    -t max         threads set to 16
echo.
echo  Env vars:
echo    TDL_DRYRUN=1   print the command, do not run
echo    TDL_NOPAUSE=1  do not pause at the end
echo.
echo  Fixed: proxy %PROXY%   clock %NTP%
echo  Default folder: %DL_DIR%
echo.
echo  NOTE: links containing "?" or "&" should be wrapped in double quotes,
echo        otherwise cmd.exe splits them on "=" and "&".
echo.
if not "%TDL_NOPAUSE%"=="1" pause
exit /b 1
