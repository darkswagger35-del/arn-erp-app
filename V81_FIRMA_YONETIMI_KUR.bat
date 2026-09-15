@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0V81_FIRMA_YONETIMI_KUR.ps1"
if errorlevel 1 (
  echo.
  echo HATA: V81 birlestirme tamamlanamadi.
  pause
  exit /b 1
)
echo.
echo TAMAM. Simdi WEB_YAYINLA.bat calistirabilirsiniz.
pause
