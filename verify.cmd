@echo off
setlocal
cd /d "%~dp0"
if exist "%~dp0.tools\sdk\bin\moon.exe" (
  set "MOON_HOME=%~dp0.tools\sdk"
  set "PATH=%~dp0.tools\sdk\bin;%PATH%"
)
moon check || exit /b 1
moon test --target wasm-gc || exit /b 1
moon test --target js || exit /b 1
moon build --target js --release || exit /b 1
node --test check.test.mjs export.test.mjs probe_js/bridge.test.mjs || exit /b 1
exit /b 0
