@echo off
setlocal
cd /d "%~dp0"
if exist "%MOON_HOME%\bin\moon.exe" (
  set "PATH=%MOON_HOME%\bin;%PATH%"
) else if exist "%~dp0.tools\sdk\bin\moon.exe" (
  set "MOON_HOME=%~dp0.tools\sdk"
  set "PATH=%~dp0.tools\sdk\bin;%PATH%"
)
moon version --all || exit /b 1
moon fmt --check || exit /b 1
moon check --deny-warn || exit /b 1
moon test --target wasm-gc || exit /b 1
moon test --target js || exit /b 1
moon build --target js --release || exit /b 1
node --test check.test.mjs export.test.mjs probe_js/bridge.test.mjs || exit /b 1
exit /b 0
