# backtest_runner.ps1
# Batch backtest runner for MT5 on Windows VPS (RoboForex MT5 Terminal)
# Loops through all .ex5 files in the Experts folder and runs each as a 1-year backtest.
# Results saved as individual HTML reports named after each EA.
#
# Usage: Run in PowerShell as Administrator on the Windows VPS.

$expertsSource = "$env:APPDATA\MetaQuotes\Terminal\5FFA568149E88FCD5B44D926DCFEAA79\MQL5\Experts"
$expertsTarget = "C:\Program Files\RoboForex MT5 Terminal\MQL5\Experts"
$iniPath       = "C:\Users\Administrator\backtest_temp.ini"
$terminalPath  = "C:\Program Files\RoboForex MT5 Terminal\terminal64.exe"
$toDate        = (Get-Date).ToString("yyyy.MM.dd")
$fromDate      = (Get-Date).AddDays(-365).ToString("yyyy.MM.dd")

# Copy compiled EAs from AppData to terminal Experts folder
Copy-Item -Path "$expertsSource\*.ex5" -Destination $expertsTarget -Force

$eaFiles = Get-ChildItem -Path $expertsTarget -Filter "*.ex5" -File
Write-Host "Found $($eaFiles.Count) EAs"

foreach ($eaFile in $eaFiles) {
    $eaName = $eaFile.BaseName
    Write-Host "Testing: $eaName"

    # Write ini for this EA (ASCII, no BOM — required by MT5)
    $lines = @(
        "[Common]",
        "Login=YOUR_LOGIN",
        "Server=YOUR_BROKER_SERVER",
        "",
        "[Tester]",
        "Expert=$eaName.ex5",
        "Symbol=XAUUSD",
        "Period=5",
        "Model=1",
        "ExecutionMode=0",
        "Optimization=0",
        "FromDate=$fromDate",
        "ToDate=$toDate",
        "Deposit=10000",
        "Currency=USD",
        "Leverage=1:100",
        "Visual=0",
        "Report=$eaName",
        "ReplaceReport=1",
        "ShutdownTerminal=1"
    )

    $lines | Out-File -FilePath $iniPath -Encoding ASCII

    # Kill any running MT5 instance, then launch backtest
    Stop-Process -Name terminal64 -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    Start-Process -FilePath $terminalPath -ArgumentList "/portable /config:""$iniPath""" -Wait
    Start-Sleep -Seconds 10

    Write-Host "Done: $eaName"
}

Write-Host "ALL TESTS COMPLETE"
