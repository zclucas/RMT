@echo off
setlocal
set "src=%~dp0"
set "out=%~dp0..\..\Cache\Build\PetWebP"
if not exist "%out%" mkdir "%out%"
pushd "%out%" || exit /b 1
set "TEMP=%CD%"
set "TMP=%CD%"
call "%ProgramFiles(x86)%\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
if errorlevel 1 exit /b 1
set "webp=libwebp-1.6.0"
if not exist libwebp.tar.gz (
    curl.exe -fsSL --retry 2 "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/%webp%.tar.gz" -o libwebp.part || exit /b 1
    move /y libwebp.part libwebp.tar.gz >nul
)
powershell.exe -NoProfile -Command "if ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes('libwebp.tar.gz'))).Replace('-','') -ne 'E4AB7009BF0629FD11982D4C2AA83964CF244CFFBA7347ECD39019A9E38C4564') {throw 'libwebp checksum mismatch'}" || exit /b 1
if not exist "%webp%\.ready" (
    tar.exe -xf libwebp.tar.gz || exit /b 1
    type nul > "%webp%\.ready"
)
cmake -S "%webp%" -B decoder -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded -DBUILD_SHARED_LIBS=OFF -DWEBP_BUILD_EXTRAS=OFF || exit /b 1
cmake --build decoder --target webpdecoder || exit /b 1
cl /nologo /utf-8 /O2 /W3 /DUNICODE /D_UNICODE /D_CRT_SECURE_NO_WARNINGS /std:c++20 /EHsc /MT /I"%webp%\src" "%src%PetHost.c" "%src%Pet.cpp" /Fe:PetHost.exe /link /SUBSYSTEM:WINDOWS decoder\libwebpdecoder.lib user32.lib gdi32.lib kernel32.lib gdiplus.lib
if errorlevel 1 exit /b 1
copy /y PetHost.exe "%src%PetHost.exe" >nul || exit /b 1
popd
