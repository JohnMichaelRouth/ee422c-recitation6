[CmdletBinding()]
param(
    [switch]$Install,
    [string]$DataRoot
)

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $exe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $relaunchArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$PSCommandPath`"")
    if ($Install)  { $relaunchArgs += '-Install' }
    if ($DataRoot) { $relaunchArgs += @('-DataRoot', "`"$DataRoot`"") }
    Start-Process -FilePath $exe -ArgumentList $relaunchArgs
    return
}

$script:Here = Split-Path -Parent $PSCommandPath
. (Join-Path $script:Here 'Detect-TeamsCall.ps1')
. (Join-Path $script:Here 'CallLog.ps1')

if ($Install) {
    $lnkDir  = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
    $lnkPath = Join-Path $lnkDir 'TeamsTimer.lnk'
    if (-not (Test-Path -LiteralPath $lnkDir)) {
        New-Item -ItemType Directory -Path $lnkDir -Force | Out-Null
    }
    $wsh = New-Object -ComObject WScript.Shell
    $lnk = $wsh.CreateShortcut($lnkPath)
    $lnk.TargetPath       = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $lnk.Arguments        = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$PSCommandPath`""
    $lnk.WorkingDirectory = $script:Here
    $lnk.Save()
    Write-Host "Installed startup shortcut: $lnkPath"
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

$xamlPath = Join-Path $script:Here 'TimerWindow.xaml'
[xml]$xamlDoc = Get-Content -LiteralPath $xamlPath -Raw
$reader = New-Object System.Xml.XmlNodeReader $xamlDoc
$script:Window = [Windows.Markup.XamlReader]::Load($reader)

$script:RootGrid  = $script:Window.FindName('RootGrid')
$script:TimerText = $script:Window.FindName('TimerText')
$script:StatusDot = $script:Window.FindName('StatusDot')

$script:DataRoot         = $DataRoot
$script:StateMachine     = New-CallStateMachine
$script:IsPaused         = $false
$script:CallStartUtc     = $null
$script:AccumulatedToday = 0
$script:CurrentDay       = [DateTime]::Today
$script:LastWindowTitle  = ''

$cfg = Load-Config -Root $script:DataRoot
if ($cfg.ContainsKey('X') -and $cfg.X -ne $null) { $script:Window.Left   = [double]$cfg.X }
if ($cfg.ContainsKey('Y') -and $cfg.Y -ne $null) { $script:Window.Top    = [double]$cfg.Y }
if ($cfg.ContainsKey('W') -and $cfg.W -ne $null) { $script:Window.Width  = [double]$cfg.W }
if ($cfg.ContainsKey('H') -and $cfg.H -ne $null) { $script:Window.Height = [double]$cfg.H }

$script:AccumulatedToday = Get-AccumulatedToday -Root $script:DataRoot

$bc = New-Object System.Windows.Media.BrushConverter
$script:GreenBrush = $bc.ConvertFrom('#22C55E')
$script:GrayBrush  = $bc.ConvertFrom('#6B7280')

function Format-Hms {
    param([int]$Seconds)
    if ($Seconds -lt 0) { $Seconds = 0 }
    $h = [int][Math]::Floor($Seconds / 3600)
    $m = [int][Math]::Floor(($Seconds % 3600) / 60)
    $s = $Seconds % 60
    '{0:D2}:{1:D2}:{2:D2}' -f $h, $m, $s
}

function Update-Display {
    $total = $script:AccumulatedToday
    if ($null -ne $script:CallStartUtc) {
        $elapsed = ([DateTime]::UtcNow - $script:CallStartUtc).TotalSeconds
        $total += [int]$elapsed
    }
    $script:TimerText.Text = Format-Hms -Seconds $total
}

function Persist-Snapshot {
    $cfg = @{
        X                = [int]$script:Window.Left
        Y                = [int]$script:Window.Top
        W                = [int]$script:Window.Width
        H                = [int]$script:Window.Height
        AccumulatedToday = [int]$script:AccumulatedToday
        CurrentDay       = $script:CurrentDay.ToString('yyyy-MM-dd')
    }
    try { Save-Config -Root $script:DataRoot -Config $cfg } catch { }
}

$script:RootGrid.Add_MouseLeftButtonDown({
    param($s, $e)
    if ($e.ChangedButton -eq [System.Windows.Input.MouseButton]::Left) {
        try { $script:Window.DragMove() } catch { }
    }
})

$ctxMenu = New-Object System.Windows.Controls.ContextMenu

$miPause = New-Object System.Windows.Controls.MenuItem
$miPause.Header = 'Pause tracking'
$miPause.Add_Click({
    param($s, $e)
    $script:IsPaused = -not $script:IsPaused
    if ($script:IsPaused) {
        $s.Header = 'Resume tracking'
        $script:StatusDot.Fill = $script:GrayBrush
        if ($null -ne $script:CallStartUtc) {
            $script:CallStartUtc = $null
        }
    } else {
        $s.Header = 'Pause tracking'
    }
})

$miReset = New-Object System.Windows.Controls.MenuItem
$miReset.Header = 'Reset today'
$miReset.Add_Click({
    $confirm = [System.Windows.MessageBox]::Show(
        "Reset today's timer to 0? Current CSV will be archived.",
        'Confirm reset', 'YesNo', 'Question')
    if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }
    $csvPath = Get-DailyCsvPath -Root $script:DataRoot
    if (Test-Path -LiteralPath $csvPath) {
        $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
        Move-Item -LiteralPath $csvPath -Destination "$csvPath.reset-$stamp"
    }
    $script:AccumulatedToday = 0
    $script:CallStartUtc     = $null
    $script:StatusDot.Fill   = $script:GrayBrush
    Update-Display
    Persist-Snapshot
})

$miOpenCsv = New-Object System.Windows.Controls.MenuItem
$miOpenCsv.Header = "Open today's CSV"
$miOpenCsv.Add_Click({
    $csv = Get-DailyCsvPath -Root $script:DataRoot
    if (-not (Test-Path -LiteralPath $csv)) {
        [void][System.Windows.MessageBox]::Show(
            "No calls logged yet today.`nCSV will be created at:`n$csv",
            'No calls yet', 'OK', 'Information')
        return
    }
    Start-Process $csv
})

$miOpenFolder = New-Object System.Windows.Controls.MenuItem
$miOpenFolder.Header = 'Open log folder'
$miOpenFolder.Add_Click({
    $logDir = Split-Path -Parent (Get-DailyCsvPath -Root $script:DataRoot)
    if (-not (Test-Path -LiteralPath $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }
    Start-Process explorer.exe $logDir
})

$miExit = New-Object System.Windows.Controls.MenuItem
$miExit.Header = 'Exit'
$miExit.Add_Click({ $script:Window.Close() })

[void]$ctxMenu.Items.Add($miPause)
[void]$ctxMenu.Items.Add($miReset)
[void]$ctxMenu.Items.Add((New-Object System.Windows.Controls.Separator))
[void]$ctxMenu.Items.Add($miOpenCsv)
[void]$ctxMenu.Items.Add($miOpenFolder)
[void]$ctxMenu.Items.Add((New-Object System.Windows.Controls.Separator))
[void]$ctxMenu.Items.Add($miExit)

$script:RootGrid.ContextMenu = $ctxMenu

$pollTimer = New-Object System.Windows.Threading.DispatcherTimer
$pollTimer.Interval = [TimeSpan]::FromSeconds(2)
$pollTimer.Add_Tick({
    if ($script:IsPaused) { return }

    if ([DateTime]::Today -ne $script:CurrentDay) {
        $script:CurrentDay       = [DateTime]::Today
        $script:AccumulatedToday = Get-AccumulatedToday -Root $script:DataRoot -Date $script:CurrentDay
        if ($null -ne $script:CallStartUtc) {
            $script:CallStartUtc = [DateTime]::UtcNow
        }
    }

    $detect = Test-InTeamsCall
    $script:LastWindowTitle = $detect.WindowTitle
    $update = Update-CallState -StateMachine $script:StateMachine -RawInCall $detect.InCall

    if ($update.Event -eq 'start') {
        $script:CallStartUtc   = [DateTime]::UtcNow
        $script:StatusDot.Fill = $script:GreenBrush
    } elseif ($update.Event -eq 'end') {
        if ($null -ne $script:CallStartUtc) {
            $startLocal = $script:CallStartUtc.ToLocalTime()
            $endLocal   = [DateTime]::Now
            try {
                $row = Add-CallRow -Root $script:DataRoot `
                    -StartTime $startLocal -EndTime $endLocal `
                    -WindowTitle $script:LastWindowTitle
                $script:AccumulatedToday += $row.DurationSeconds
            } catch {
                Write-Warning "Failed to write CSV row: $_"
            }
            $script:CallStartUtc = $null
            Persist-Snapshot
        }
        $script:StatusDot.Fill = $script:GrayBrush
    }
})
$pollTimer.Start()

$uiTimer = New-Object System.Windows.Threading.DispatcherTimer
$uiTimer.Interval = [TimeSpan]::FromSeconds(1)
$uiTimer.Add_Tick({ Update-Display })
$uiTimer.Start()

$script:Window.Add_Closing({
    Persist-Snapshot
})

Update-Display

[void]$script:Window.ShowDialog()
