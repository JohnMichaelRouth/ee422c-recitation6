BeforeAll {
    $script:SrcRoot = Join-Path $PSScriptRoot '..\src'
    . (Join-Path $script:SrcRoot 'CallLog.ps1')
}

Describe 'Add-CallRow' {
    It 'creates the daily CSV with header on first write' {
        $root  = Join-Path $TestDrive 'app1'
        $start = [DateTime]::Parse('2026-05-06T09:00:00')
        $end   = [DateTime]::Parse('2026-05-06T09:30:00')

        $r = Add-CallRow -Root $root -StartTime $start -EndTime $end -WindowTitle 'Meet | Microsoft Teams'

        $r.Path                            | Should -Exist
        $r.DurationSeconds                 | Should -Be 1800
        (Get-Content -LiteralPath $r.Path)[0] | Should -Be 'StartTime,EndTime,DurationSeconds,WindowTitle'
        (Get-Content -LiteralPath $r.Path).Count | Should -Be 2
    }

    It 'appends without duplicating header on subsequent writes' {
        $root   = Join-Path $TestDrive 'app2'
        $s1     = [DateTime]::Parse('2026-05-06T09:00:00')
        $s2     = [DateTime]::Parse('2026-05-06T10:00:00')

        Add-CallRow -Root $root -StartTime $s1 -EndTime $s1.AddSeconds(60)  -WindowTitle 'a' | Out-Null
        $r = Add-CallRow -Root $root -StartTime $s2 -EndTime $s2.AddSeconds(120) -WindowTitle 'b'

        $rows = Import-Csv -LiteralPath $r.Path
        $rows.Count                | Should -Be 2
        [int]$rows[0].DurationSeconds | Should -Be 60
        [int]$rows[1].DurationSeconds | Should -Be 120
    }

    It 'writes ISO-8601 timestamps and integer DurationSeconds' {
        $root  = Join-Path $TestDrive 'app3'
        $start = [DateTime]::Parse('2026-05-06T14:23:45')
        $end   = $start.AddSeconds(327)

        $r = Add-CallRow -Root $root -StartTime $start -EndTime $end -WindowTitle 'x'

        $row = (Import-Csv -LiteralPath $r.Path)[0]
        $row.StartTime       | Should -Be '2026-05-06T14:23:45'
        $row.EndTime         | Should -Be '2026-05-06T14:29:12'
        $row.DurationSeconds | Should -Be '327'
    }

    It 'CSV-quotes a WindowTitle that contains a comma so it round-trips through Import-Csv' {
        $root  = Join-Path $TestDrive 'app4'
        $start = [DateTime]::Parse('2026-05-06T09:00:00')
        $title = 'Meet, with comma'

        $r = Add-CallRow -Root $root -StartTime $start -EndTime $start.AddSeconds(60) -WindowTitle $title

        $row = (Import-Csv -LiteralPath $r.Path)[0]
        $row.WindowTitle | Should -Be $title
    }
}

Describe 'Get-AccumulatedToday' {
    It 'returns 0 when the daily CSV does not exist' {
        $root = Join-Path $TestDrive 'acc1'

        Get-AccumulatedToday -Root $root | Should -Be 0
    }

    It 'sums DurationSeconds from todays CSV' {
        $root  = Join-Path $TestDrive 'acc2'
        $today = (Get-Date).Date.AddHours(9)

        Add-CallRow -Root $root -StartTime $today -EndTime $today.AddSeconds(120) -WindowTitle 'a' | Out-Null
        Add-CallRow -Root $root -StartTime $today.AddHours(1) -EndTime $today.AddHours(1).AddSeconds(180) -WindowTitle 'b' | Out-Null

        Get-AccumulatedToday -Root $root | Should -Be 300
    }
}

Describe 'Get-DailyCsvPath (day rollover)' {
    It 'returns different paths for dates either side of midnight' {
        $root = Join-Path $TestDrive 'dr1'
        $d1   = [DateTime]::Parse('2026-05-06T23:30:00')
        $d2   = [DateTime]::Parse('2026-05-07T00:30:00')

        $p1 = Get-DailyCsvPath -Root $root -Date $d1
        $p2 = Get-DailyCsvPath -Root $root -Date $d2

        $p1 | Should -Not -Be $p2
        $p1 | Should -Match 'calls-2026-05-06\.csv$'
        $p2 | Should -Match 'calls-2026-05-07\.csv$'
    }

    It 'creates a fresh CSV on the new date after midnight' {
        $root = Join-Path $TestDrive 'dr2'
        $d1   = [DateTime]::Parse('2026-05-06T23:30:00')
        $d2   = [DateTime]::Parse('2026-05-07T00:30:00')

        Add-CallRow -Root $root -StartTime $d1 -EndTime $d1.AddSeconds(60)  -WindowTitle 'late'  | Out-Null
        Add-CallRow -Root $root -StartTime $d2 -EndTime $d2.AddSeconds(120) -WindowTitle 'early' | Out-Null

        $p1 = Get-DailyCsvPath -Root $root -Date $d1
        $p2 = Get-DailyCsvPath -Root $root -Date $d2

        $p1 | Should -Exist
        $p2 | Should -Exist
        @(Import-Csv -LiteralPath $p1).Count | Should -Be 1
        @(Import-Csv -LiteralPath $p2).Count | Should -Be 1
    }
}

Describe 'Save-Config / Load-Config round-trip' {
    It 'round-trips a hashtable of window position+size' {
        $root = Join-Path $TestDrive 'cfg1'
        $cfg  = @{ X = 100; Y = 200; W = 300; H = 80 }

        Save-Config -Root $root -Config $cfg
        $loaded = Load-Config -Root $root

        [int]$loaded.X | Should -Be 100
        [int]$loaded.Y | Should -Be 200
        [int]$loaded.W | Should -Be 300
        [int]$loaded.H | Should -Be 80
    }

    It 'returns an empty hashtable when config file does not exist' {
        $root   = Join-Path $TestDrive 'cfg2'
        $loaded = Load-Config -Root $root

        $loaded         | Should -BeOfType [hashtable]
        $loaded.Count   | Should -Be 0
    }
}
