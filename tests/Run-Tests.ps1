[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$pesterMin = [version]'5.0.0'
$installed = Get-Module -ListAvailable -Name Pester |
    Where-Object { $_.Version -ge $pesterMin } |
    Sort-Object Version -Descending |
    Select-Object -First 1

if (-not $installed) {
    Write-Host "Pester $pesterMin+ not found. Installing to CurrentUser scope..."
    try {
        Install-Module -Name Pester -MinimumVersion $pesterMin -Scope CurrentUser -Force -SkipPublisherCheck -ErrorAction Stop
    } catch {
        Write-Error "Failed to install Pester. Error: $_"
        exit 2
    }
}

Import-Module Pester -MinimumVersion $pesterMin -Force

$config = New-PesterConfiguration
$config.Run.Path         = $PSScriptRoot
$config.Run.Exit         = $false
$config.Run.PassThru     = $true
$config.Output.Verbosity = 'Detailed'

$result = Invoke-Pester -Configuration $config

if ($result.FailedCount -gt 0) {
    Write-Host ""
    Write-Host "FAILED: $($result.FailedCount) test(s) failed." -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "All $($result.PassedCount) tests passed." -ForegroundColor Green
exit 0
