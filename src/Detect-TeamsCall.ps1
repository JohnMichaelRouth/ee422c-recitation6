[CmdletBinding()]
param(
    [switch]$Loop,
    [int]$IntervalSeconds = 2
)

$script:CallStackProcessNames = @('ms-teams_modulehost', 'ms-teamsmediastack')
$script:InCallTitleRegex      = '^(Meet(ing)?|Calling|Call with)\b'

function Get-CallStackProcess {
    Get-Process -Name $script:CallStackProcessNames -ErrorAction SilentlyContinue
}

function Get-TeamsWindows {
    $procs = Get-Process -Name 'ms-teams' -ErrorAction SilentlyContinue
    if (-not $procs) { return @() }
    @($procs | ForEach-Object { [pscustomobject]@{ Title = $_.MainWindowTitle } })
}

function Test-InTeamsCall {
    [CmdletBinding()]
    param()

    $windows    = @(Get-TeamsWindows)
    $callWindow = $windows | Where-Object { $_.Title -match $script:InCallTitleRegex } | Select-Object -First 1
    $callTitle  = if ($callWindow) { $callWindow.Title } else { '' }

    $callProcs     = @(Get-CallStackProcess)
    $matchedProc   = if ($callProcs.Count -gt 0) { $callProcs[0].Name } else { $null }

    $titleSuggests = [bool]$callTitle
    $procSuggests  = [bool]$matchedProc
    $inCall        = $titleSuggests -or $procSuggests

    if ($callTitle) {
        $displayTitle = $callTitle
    } else {
        $any = $windows | Where-Object { $_.Title } | Select-Object -First 1
        $displayTitle = if ($any) { $any.Title } else { '' }
    }

    [pscustomobject]@{
        InCall            = $inCall
        MatchedProcess    = $matchedProc
        WindowTitle       = $displayTitle
        TitleSuggestsCall = $titleSuggests
    }
}

function New-CallStateMachine {
    [CmdletBinding()]
    param(
        [int]$ConfirmThreshold = 2
    )
    [pscustomobject]@{
        State               = 'idle'
        ConsecutiveOpposite = 0
        ConfirmThreshold    = $ConfirmThreshold
    }
}

function Update-CallState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $StateMachine,
        [Parameter(Mandatory)] [bool]$RawInCall
    )

    $rawState = if ($RawInCall) { 'in-call' } else { 'idle' }
    $event    = $null

    if ($rawState -eq $StateMachine.State) {
        $StateMachine.ConsecutiveOpposite = 0
    } else {
        $StateMachine.ConsecutiveOpposite++
        if ($StateMachine.ConsecutiveOpposite -ge $StateMachine.ConfirmThreshold) {
            $StateMachine.State               = $rawState
            $StateMachine.ConsecutiveOpposite = 0
            $event = if ($rawState -eq 'in-call') { 'start' } else { 'end' }
        }
    }

    [pscustomobject]@{
        State = $StateMachine.State
        Event = $event
    }
}

if ($Loop) {
    Write-Host "Polling every ${IntervalSeconds}s. Ctrl+C to exit."
    while ($true) {
        $r = Test-InTeamsCall
        Write-Host ("[{0}] InCall={1,-5} Process={2,-22} Title='{3}' TitleHint={4}" -f `
            (Get-Date -Format 'HH:mm:ss'), $r.InCall, $r.MatchedProcess, $r.WindowTitle, $r.TitleSuggestsCall)
        Start-Sleep -Seconds $IntervalSeconds
    }
}
