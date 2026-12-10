@echo off
rem Lance le serveur du Durak + un tunnel cloudflared (jouer par Internet).
rem Fermer cette fenetre arrete le serveur et le tunnel.
chcp 65001 >nul
title Durak - serveur en ligne (fermer cette fenetre pour arreter)
cd /d "%~dp0server"
where node >nul 2>nul
if errorlevel 1 (
  echo Node.js est introuvable. Installe-le depuis https://nodejs.org puis relance ce fichier.
  pause
  exit /b 1
)
if not exist "node_modules\ws" (
  echo Installation des dependances...
  call npm install --no-fund --no-audit
)
node src\online.js --open
echo.
echo Le serveur est arrete.
pause
