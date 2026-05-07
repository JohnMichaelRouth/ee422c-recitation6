BeforeAll {
    $script:SrcRoot = Join-Path $PSScriptRoot '..\src'
    . (Join-Path $script:SrcRoot 'Detect-TeamsCall.ps1')
}

Describe 'Test-InTeamsCall' {
    Context 'no Teams call signals at all' {
        It 'returns InCall=$false when no call-stack process and no Teams windows' {
            Mock Get-CallStackProcess { @() }
            Mock Get-TeamsWindows { @() }

            $r = Test-InTeamsCall

            $r.InCall            | Should -BeFalse
            $r.MatchedProcess    | Should -BeNullOrEmpty
            $r.TitleSuggestsCall | Should -BeFalse
        }

        It 'returns InCall=$false when Teams is open but on a non-call tab (Chat)' {
            Mock Get-CallStackProcess { @() }
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Chat | Microsoft Teams' }) }

            $r = Test-InTeamsCall

            $r.InCall            | Should -BeFalse
            $r.TitleSuggestsCall | Should -BeFalse
            $r.WindowTitle       | Should -Be 'Chat | Microsoft Teams'
        }
    }

    Context 'process detection (newer Teams builds with separate calling stack)' {
        It 'returns InCall=$true with MatchedProcess=ms-teams_modulehost (Jan 2026+ build)' {
            Mock Get-CallStackProcess { @([pscustomobject]@{ Name = 'ms-teams_modulehost' }) }
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Meet | Microsoft Teams' }) }

            $r = Test-InTeamsCall

            $r.InCall         | Should -BeTrue
            $r.MatchedProcess | Should -Be 'ms-teams_modulehost'
        }

        It 'returns InCall=$true with MatchedProcess=ms-teamsmediastack (legacy build)' {
            Mock Get-CallStackProcess { @([pscustomobject]@{ Name = 'ms-teamsmediastack' }) }
            Mock Get-TeamsWindows { @() }

            $r = Test-InTeamsCall

            $r.InCall         | Should -BeTrue
            $r.MatchedProcess | Should -Be 'ms-teamsmediastack'
        }
    }

    Context 'window-title detection (current MSTeams builds with no separate calling process)' {
        BeforeEach {
            Mock Get-CallStackProcess { @() }
        }

        It 'detects "Meeting with X | Microsoft Teams" as in-call' {
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Meeting with Michael Routh | Microsoft Teams' }) }

            $r = Test-InTeamsCall

            $r.InCall            | Should -BeTrue
            $r.TitleSuggestsCall | Should -BeTrue
            $r.MatchedProcess    | Should -BeNullOrEmpty
        }

        It 'detects "Meet | Settings | Microsoft Teams" (in-meeting settings panel) as in-call' {
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Meet | Settings | Microsoft Teams' }) }

            (Test-InTeamsCall).InCall | Should -BeTrue
        }

        It 'detects "Meet | Microsoft Teams" as in-call' {
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Meet | Microsoft Teams' }) }

            (Test-InTeamsCall).InCall | Should -BeTrue
        }

        It 'detects "Calling Bob | Microsoft Teams" (outbound ring) as in-call' {
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Calling Bob | Microsoft Teams' }) }

            (Test-InTeamsCall).InCall | Should -BeTrue
        }

        It 'detects "Call with Bob | Microsoft Teams" as in-call' {
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Call with Bob | Microsoft Teams' }) }

            (Test-InTeamsCall).InCall | Should -BeTrue
        }

        It 'does NOT match "Calendar | Microsoft Teams" (false-positive guard)' {
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Calendar | Microsoft Teams' }) }

            (Test-InTeamsCall).InCall | Should -BeFalse
        }

        It 'does NOT match "Activity | Microsoft Teams"' {
            Mock Get-TeamsWindows { @([pscustomobject]@{ Title = 'Activity | Microsoft Teams' }) }

            (Test-InTeamsCall).InCall | Should -BeFalse
        }

        It 'finds the call window even when other Teams windows are also open' {
            Mock Get-TeamsWindows {
                @(
                    [pscustomobject]@{ Title = '' }
                    [pscustomobject]@{ Title = 'Chat | Microsoft Teams' }
                    [pscustomobject]@{ Title = 'Meeting with Michael Routh | Microsoft Teams' }
                )
            }

            $r = Test-InTeamsCall

            $r.InCall      | Should -BeTrue
            $r.WindowTitle | Should -Be 'Meeting with Michael Routh | Microsoft Teams'
        }
    }
}

Describe 'Update-CallState (debounce)' {
    It 'single true poll after idle does NOT flip to in-call' {
        $sm = New-CallStateMachine

        $r = Update-CallState -StateMachine $sm -RawInCall $true

        $sm.State | Should -Be 'idle'
        $r.Event  | Should -BeNullOrEmpty
    }

    It 'two consecutive true polls flip idle -> in-call with start event' {
        $sm = New-CallStateMachine

        Update-CallState -StateMachine $sm -RawInCall $true | Out-Null
        $r = Update-CallState -StateMachine $sm -RawInCall $true

        $sm.State | Should -Be 'in-call'
        $r.Event  | Should -Be 'start'
    }

    It 'sequence true,false,true,true during in-call does NOT emit spurious end event' {
        $sm = New-CallStateMachine
        Update-CallState -StateMachine $sm -RawInCall $true | Out-Null
        Update-CallState -StateMachine $sm -RawInCall $true | Out-Null
        $sm.State | Should -Be 'in-call'

        $r1 = Update-CallState -StateMachine $sm -RawInCall $true
        $r2 = Update-CallState -StateMachine $sm -RawInCall $false
        $r3 = Update-CallState -StateMachine $sm -RawInCall $true
        $r4 = Update-CallState -StateMachine $sm -RawInCall $true

        $sm.State | Should -Be 'in-call'
        $r1.Event | Should -BeNullOrEmpty
        $r2.Event | Should -BeNullOrEmpty
        $r3.Event | Should -BeNullOrEmpty
        $r4.Event | Should -BeNullOrEmpty
    }

    It 'two consecutive false polls during in-call flip to idle and emit end event' {
        $sm = New-CallStateMachine
        Update-CallState -StateMachine $sm -RawInCall $true | Out-Null
        Update-CallState -StateMachine $sm -RawInCall $true | Out-Null

        $r1 = Update-CallState -StateMachine $sm -RawInCall $false
        $r2 = Update-CallState -StateMachine $sm -RawInCall $false

        $sm.State | Should -Be 'idle'
        $r1.Event | Should -BeNullOrEmpty
        $r2.Event | Should -Be 'end'
    }
}
