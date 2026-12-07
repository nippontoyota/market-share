@echo off
REM Unattended Vahan dashboard refresh for Windows Task Scheduler.
REM Does the same download -> integrate -> validate -> commit -> push steps
REM as clicking "Start update" on the dashboard, but headlessly (no browser,
REM no local_updater.js server). Safe to run with nobody logged in to watch.
REM
REM Exit code 0 = finished (published or no changes to publish).
REM Exit code 1 = aborted; see logs\scheduled_update.log for the reason.

setlocal

cd /d "%~dp0"

set "LOG_DIR=%~dp0logs"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%"
set "LOG_FILE=%LOG_DIR%\scheduled_update.log"

echo. >> "%LOG_FILE%"
echo ===== Scheduled Vahan update started: %date% %time% ===== >> "%LOG_FILE%"

echo Checking for local tracked edits... >> "%LOG_FILE%"
git status --porcelain --untracked-files=no > "%TEMP%\vahan_gitstatus.tmp" 2>>"%LOG_FILE%"
for %%A in ("%TEMP%\vahan_gitstatus.tmp") do set GITSTATUS_SIZE=%%~zA
type "%TEMP%\vahan_gitstatus.tmp" >> "%LOG_FILE%"
del "%TEMP%\vahan_gitstatus.tmp"
if not "%GITSTATUS_SIZE%"=="0" (
  echo ABORT: repo has local tracked edits. Commit, stash, or reset before the scheduled run can proceed. >> "%LOG_FILE%"
  exit /b 1
)

echo Pulling latest automation code... >> "%LOG_FILE%"
git pull --ff-only origin master >> "%LOG_FILE%" 2>&1
if errorlevel 1 (
  echo ABORT: git pull --ff-only failed. >> "%LOG_FILE%"
  exit /b 1
)

git config --get user.name >nul 2>&1
if errorlevel 1 git config user.name "Nippon Toyota Automation"
git config --get user.email >nul 2>&1
if errorlevel 1 git config user.email "automation@nippon.local"

echo Checking GitHub push access... >> "%LOG_FILE%"
git push --dry-run origin HEAD:master >> "%LOG_FILE%" 2>&1
if errorlevel 1 (
  echo ABORT: git push --dry-run failed - no push access or no network. >> "%LOG_FILE%"
  exit /b 1
)

echo Ensuring Python dependencies are installed... >> "%LOG_FILE%"
python -m pip install -q -r automation\requirements.txt >> "%LOG_FILE%" 2>&1

echo Ensuring Playwright Chromium is installed... >> "%LOG_FILE%"
python -m playwright install chromium >> "%LOG_FILE%" 2>&1

echo Running Vahan download + integration pipeline (this can take a while)... >> "%LOG_FILE%"
python automation\run_full_pipeline.py >> "%LOG_FILE%" 2>&1
if errorlevel 1 (
  echo ABORT: run_full_pipeline.py failed. Production data left unchanged. >> "%LOG_FILE%"
  exit /b 1
)

echo Validating generated dashboard data... >> "%LOG_FILE%"
python automation\validate_dashboard_data.py --require-vahan-workbook >> "%LOG_FILE%" 2>&1
if errorlevel 1 (
  echo ABORT: validation failed. Not publishing. >> "%LOG_FILE%"
  exit /b 1
)

git diff --check >> "%LOG_FILE%" 2>&1
if errorlevel 1 (
  echo ABORT: git diff --check found issues. >> "%LOG_FILE%"
  exit /b 1
)

git add -- VAHAN_KERALA_MASTER1.xlsm MASTER_DATA_2026.xlsm RTO_2025_2026_Combined.csv rto_data.json index.html

git diff --cached --quiet
if errorlevel 1 (
  echo Changes detected. Committing and pushing... >> "%LOG_FILE%"
  git commit -m "chore: refresh Vahan dashboard data" >> "%LOG_FILE%" 2>&1
  git push origin HEAD:master >> "%LOG_FILE%" 2>&1
  if errorlevel 1 (
    echo FAILED: git push failed after commit. >> "%LOG_FILE%"
    exit /b 1
  )
  echo SUCCESS: published refreshed data. Render will deploy automatically. >> "%LOG_FILE%"
) else (
  echo No data changes detected after validation. Nothing to publish. >> "%LOG_FILE%"
)

echo ===== Scheduled Vahan update finished: %date% %time% ===== >> "%LOG_FILE%"
exit /b 0
