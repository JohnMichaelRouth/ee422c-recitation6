[CmdletBinding()]
param()

function Get-DataRoot {
    param([string]$Root)
    if ($Root) { return $Root }
    Join-Path $env:APPDATA 'TeamsTimer'
}

function Get-DailyCsvPath {
    param(
        [string]$Root,
        [DateTime]$Date = (Get-Date)
    )
    $r      = Get-DataRoot -Root $Root
    $logDir = Join-Path $r 'logs'
    $name   = 'calls-{0}.csv' -f $Date.ToString('yyyy-MM-dd')
    Join-Path $logDir $name
}

function Get-ConfigPath {
    param([string]$Root)
    $r = Get-DataRoot -Root $Root
    Join-Path $r 'config.json'
}

function ConvertTo-CsvField {
    param([string]$Value)
    if ($null -eq $Value) { $Value = '' }
    $escaped = $Value -replace '"', '""'
    '"' + $escaped + '"'
}

function Add-CallRow {
    [CmdletBinding()]
    param(
        [string]$Root,
        [Parameter(Mandatory)][DateTime]$StartTime,
        [Parameter(Mandatory)][DateTime]$EndTime,
        [string]$WindowTitle = ''
    )

    $duration = [int][Math]::Round(($EndTime - $StartTime).TotalSeconds)
    $path     = Get-DailyCsvPath -Root $Root -Date $StartTime
    $dir      = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    if (-not (Test-Path -LiteralPath $path)) {
        Set-Content -LiteralPath $path -Value 'StartTime,EndTime,DurationSeconds,WindowTitle' -Encoding UTF8
    }

    $startStr = $StartTime.ToString('yyyy-MM-ddTHH:mm:ss')
    $endStr   = $EndTime.ToString('yyyy-MM-ddTHH:mm:ss')
    $title    = ConvertTo-CsvField -Value $WindowTitle
    $row      = "$startStr,$endStr,$duration,$title"

    Add-Content -LiteralPath $path -Value $row -Encoding UTF8

    [pscustomobject]@{
        Path            = $path
        DurationSeconds = $duration
    }
}

function Get-AccumulatedToday {
    [CmdletBinding()]
    param(
        [string]$Root,
        [DateTime]$Date = (Get-Date)
    )
    $path = Get-DailyCsvPath -Root $Root -Date $Date
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    $rows = Import-Csv -LiteralPath $path
    if (-not $rows) { return 0 }
    $sum = 0
    foreach ($r in $rows) {
        $sum += [int]$r.DurationSeconds
    }
    return $sum
}

function Save-Config {
    [CmdletBinding()]
    param(
        [string]$Root,
        [Parameter(Mandatory)][hashtable]$Config
    )
    $path = Get-ConfigPath -Root $Root
    $dir  = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $json = $Config | ConvertTo-Json -Depth 5
    Set-Content -LiteralPath $path -Value $json -Encoding UTF8
}

function Load-Config {
    [CmdletBinding()]
    param([string]$Root)
    $path = Get-ConfigPath -Root $Root
    if (-not (Test-Path -LiteralPath $path)) { return @{} }
    $json = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    if (-not $json) { return @{} }
    $obj = $json | ConvertFrom-Json
    $h = @{}
    foreach ($p in $obj.PSObject.Properties) {
        $h[$p.Name] = $p.Value
    }
    return $h
}
