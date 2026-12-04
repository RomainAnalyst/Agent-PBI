@echo off
chcp 65001 > nul
cd /d "%~dp0"

REM 1. Deblocage automatique des fichiers telecharges (securite Windows)
if exist "%SystemRoot%\SysNative\WindowsPowerShell\v1.0\powershell.exe" (
    set "PS=%SystemRoot%\SysNative\WindowsPowerShell\v1.0\powershell.exe"
) else (
    set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem -Path '%~dp0' -Recurse | Unblock-File -ErrorAction SilentlyContinue"

REM 2. Trouver l'interpreteur Python.
REM    Pas de %ERRORLEVEL% dans un bloc entre parentheses : il y est evalue a la
REM    lecture du bloc, pas apres la commande (le repli sur "python" ne
REM    fonctionnait jamais). On utilise && et des sauts goto a la place.
set "PY_EXE="
where py >nul 2>nul && set "PY_EXE=py"
if not defined PY_EXE where python >nul 2>nul && set "PY_EXE=python"
if not defined PY_EXE goto CONSOLE

REM 3. Environnement virtuel, cree au premier lancement. Un venv dont le
REM    Python d'origine a ete desinstalle ou deplace ne demarre plus : il est
REM    alors recree (dossier genere, jamais versionne).
if not exist "%~dp0venv\Scripts\python.exe" goto CREER_VENV
"%~dp0venv\Scripts\python.exe" -c "import sys" >nul 2>nul && goto VERIF_LIBS
echo [Agent PBI] Environnement virtuel inutilisable (Python deplace ou desinstalle) : recreation...
rmdir /s /q "%~dp0venv"

:CREER_VENV
echo [Agent PBI] Configuration initiale : creation de l'environnement virtuel...
"%PY_EXE%" -m venv venv
if not exist "%~dp0venv\Scripts\python.exe" (
    echo [Agent PBI] Creation de l'environnement virtuel impossible.
    goto CONSOLE
)

:VERIF_LIBS
REM 4. Librairies graphiques : installees si absentes, puis verifiees. Un
REM    echec d'installation (proxy d'entreprise...) ne doit plus aboutir a une
REM    interface qui ne s'ouvre pas, sans aucun message.
"%~dp0venv\Scripts\python.exe" -c "import customtkinter" >nul 2>nul && goto LANCER_UI
REM    Tkinter fait partie de Python mais peut etre absent (case decochee a
REM    l'installation, distribution d'entreprise) : aucune librairie n'y remedie.
"%~dp0venv\Scripts\python.exe" -c "import tkinter" >nul 2>nul || goto SANS_TK
echo [Agent PBI] Installation des librairies graphiques...
REM    D'abord depuis le dossier wheels\ livre avec l'outil (sans Internet, donc
REM    sans souci de proxy), puis depuis Internet en dernier recours.
"%~dp0venv\Scripts\python.exe" -m pip install -r requirements.txt --no-index --find-links "%~dp0wheels" --quiet --disable-pip-version-check >nul 2>nul
"%~dp0venv\Scripts\python.exe" -c "import customtkinter" >nul 2>nul && goto LANCER_UI
"%~dp0venv\Scripts\python.exe" -m pip install -r requirements.txt --quiet --disable-pip-version-check
"%~dp0venv\Scripts\python.exe" -c "import customtkinter" >nul 2>nul && goto LANCER_UI
echo.
echo [Agent PBI] Interface graphique indisponible : la librairie customtkinter n'a pas pu etre installee.
echo             Verifiez que le dossier wheels\ a bien ete copie avec l'outil. L'export fonctionne en mode console.
echo.
goto CONSOLE

:SANS_TK
echo.
echo [Agent PBI] Interface graphique indisponible : le module tkinter est absent de cette installation Python.
echo             Reinstallez Python depuis python.org en laissant cochee l'option "tcl/tk and IDLE".
echo             L'export fonctionne en mode console.
echo.
goto CONSOLE

:LANCER_UI
REM 5. Lancement de l'interface avec le pythonw du venv (sans fenetre noire)
if not exist "%~dp0venv\Scripts\pythonw.exe" goto CONSOLE
start "" "%~dp0venv\Scripts\pythonw.exe" "%~dp0src\ui_app.py"
exit /b 0

:CONSOLE
REM 6. Mode console de secours (Python absent ou interface indisponible)
echo [Agent PBI] Ouverture en mode console PowerShell...
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Export-PowerBIMetadata-Full.ps1" %*
echo.
pause
