@echo off
rem Builds darner.exe from the Darner source on this PC and puts it beside this script.
rem Needs: Git, Rust (https://rustup.rs) and Visual Studio 2022 Build Tools with "Desktop development with C++".
rem   Build-Darner.cmd           release build (about 10-15 minutes the first time)
rem   Build-Darner.cmd native    release build tuned for THIS PC's CPU (-C target-cpu=native); the exe then
rem                              may not start on an older CPU, so keep it on this PC
rem ASCII only.
setlocal
set "HERE=%~dp0"
set "SRC=%HERE%darner-src"
set "REPO=https://github.com/tyr0nsur/Darner"

where git >nul 2>nul || (echo Git not found: install it from https://git-scm.com & pause & exit /b 1)
where cargo >nul 2>nul || (echo Rust not found: install it from https://rustup.rs, then open a new window & pause & exit /b 1)

if exist "%SRC%\Cargo.toml" (
  echo Updating the source in %SRC%
  git -C "%SRC%" pull --ff-only || (echo Could not update; building what is there.)
) else (
  echo Getting the source from %REPO%
  git clone --depth 1 "%REPO%" "%SRC%" || (echo Could not get the source. & pause & exit /b 1)
)

if /i "%~1"=="native" (
  echo CPU-tuned build: RUSTFLAGS=-C target-cpu=native
  set "RUSTFLAGS=-C target-cpu=native"
)

pushd "%SRC%"
rem rust-toolchain.toml in the source names the Rust version; rustup fetches it on its own.
cargo build --release --locked -p darner
if errorlevel 1 (
  popd
  echo.
  echo The build failed. The messages above say why; a missing linker means the C++ Build Tools are missing.
  pause
  exit /b 1
)
popd
copy /y "%SRC%\target\release\darner.exe" "%HERE%darner.exe" >nul
echo.
echo Built: %HERE%darner.exe
certutil -hashfile "%HERE%darner.exe" SHA256 | findstr /v "hash CertUtil"
pause
