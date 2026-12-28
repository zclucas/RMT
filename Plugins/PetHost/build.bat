@echo off
call "%ProgramFiles(x86)%\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
cd /d "%~dp0"
if errorlevel 1 exit /b 1
cl /nologo /utf-8 /O2 /W3 /DUNICODE /D_UNICODE /D_CRT_SECURE_NO_WARNINGS  /std:c++20 /EHsc /MT PetHost.c Pet.cpp /Fe:PetHost.exe /link /SUBSYSTEM:WINDOWS user32.lib gdi32.lib kernel32.lib gdiplus.lib
