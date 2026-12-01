param(
    [string]$Runner = "$env:TEMP\FootLeague65-api.ps1",
    [string]$LeagueId = 'ed78e78c-a0b4-4091-ab72-0796c8ca326c',
    [string]$FixtureId = '83a5fcfb-171f-4f42-9294-d6a501ff81e4',
    [string]$EvidenceOut = 'docs/evidence/6.5-android/api-smoke-evidence.json'
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path $Runner)) {
    throw "Runner not found: $Runner"
}

$resultPath = "/competitions/$LeagueId/schedule/$FixtureId/result"
$schedulePath = "/competitions/$LeagueId/schedule"
$steps = [System.Collections.Generic.List[object]]::new()

function Invoke-ApiStep {
    param(
        [string]$Role,
        [string]$Path,
        [string]$Body = $null
    )
    $raw = if ($null -ne $Body) {
        & $Runner -Role $Role -Path $Path -Body $Body
    } else {
        & $Runner -Role $Role -Path $Path
    }
    if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) {
        throw "Runner failed with exit code $LASTEXITCODE for $Role $Path"
    }
    $parsed = if ($raw -is [string]) { $raw | ConvertFrom-Json } else { $raw }
    return $parsed
}

function Assert-Score {
    param(
        [object]$Body,
        [AllowNull()][object]$ExpectedHome,
        [AllowNull()][object]$ExpectedAway,
        [string]$Context
    )
    if ($null -eq $ExpectedHome) {
        if ($null -ne $Body.result) {
            throw "${Context}: expected null result, got $($Body.result | ConvertTo-Json -Compress)"
        }
        return
    }
    if ($null -eq $Body.result) {
        throw "${Context}: expected result $ExpectedHome-$ExpectedAway, got null"
    }
    if ([int]$Body.result.homeScore -ne [int]$ExpectedHome -or [int]$Body.result.awayScore -ne [int]$ExpectedAway) {
        throw "${Context}: expected $ExpectedHome-$ExpectedAway, got $($Body.result.homeScore)-$($Body.result.awayScore)"
    }
}

function Record-Step {
    param(
        [string]$Name,
        [string]$Role,
        [string]$Method,
        [int]$Status,
        [object]$Body
    )
    $summary = [ordered]@{
        step = $Name
        role = $Role
        method = $Method
        status = $Status
    }
    if ($null -ne $Body) {
        if ($Body.PSObject.Properties['result']) {
            $summary['result'] = if ($null -eq $Body.result) {
                $null
            } else {
                [ordered]@{
                    homeScore = $Body.result.homeScore
                    awayScore = $Body.result.awayScore
                }
            }
        }
        if ($Body.PSObject.Properties['canEditResult']) {
            $summary['canEditResult'] = [bool]$Body.canEditResult
        }
        if ($Body.PSObject.Properties['errors'] -and $null -ne $Body.errors) {
            $summary['errorFields'] = @($Body.errors.PSObject.Properties.Name)
        }
    }
    $steps.Add([pscustomobject]$summary)
}

# 1. Initial GET (null)
$r1 = Invoke-ApiStep -Role 'btc' -Path $resultPath
if ([int]$r1.status -ne 200) { throw "Initial GET failed: $($r1.status)" }
if ($r1.body.canEditResult -ne $true) { throw 'Expected canEditResult=true for BTC' }
Assert-Score -Body $r1.body -ExpectedHome $null -ExpectedAway $null -Context 'Initial GET'
Record-Step -Name 'initial_get_null' -Role 'btc' -Method 'GET' -Status $r1.status -Body $r1.body

# 2. POST 0-0
$r2 = Invoke-ApiStep -Role 'btc' -Path $resultPath -Body '{"homeScore":0,"awayScore":0}'
if ([int]$r2.status -ne 200) { throw "POST 0-0 failed: $($r2.status)" }
Assert-Score -Body $r2.body -ExpectedHome 0 -ExpectedAway 0 -Context 'POST 0-0'
Record-Step -Name 'post_0_0' -Role 'btc' -Method 'POST' -Status $r2.status -Body $r2.body

# 3. GET 0-0
$r3 = Invoke-ApiStep -Role 'btc' -Path $resultPath
if ([int]$r3.status -ne 200) { throw "GET 0-0 failed: $($r3.status)" }
Assert-Score -Body $r3.body -ExpectedHome 0 -ExpectedAway 0 -Context 'GET 0-0'
Record-Step -Name 'get_0_0' -Role 'btc' -Method 'GET' -Status $r3.status -Body $r3.body

# 4. POST 2-1
$r4 = Invoke-ApiStep -Role 'btc' -Path $resultPath -Body '{"homeScore":2,"awayScore":1}'
if ([int]$r4.status -ne 200) { throw "POST 2-1 failed: $($r4.status)" }
Assert-Score -Body $r4.body -ExpectedHome 2 -ExpectedAway 1 -Context 'POST 2-1'
Record-Step -Name 'post_2_1' -Role 'btc' -Method 'POST' -Status $r4.status -Body $r4.body

# 5. GET 2-1
$r5 = Invoke-ApiStep -Role 'btc' -Path $resultPath
if ([int]$r5.status -ne 200) { throw "GET 2-1 failed: $($r5.status)" }
Assert-Score -Body $r5.body -ExpectedHome 2 -ExpectedAway 1 -Context 'GET 2-1'
Record-Step -Name 'get_2_1' -Role 'btc' -Method 'GET' -Status $r5.status -Body $r5.body

# 6. Negative, missing away, decimal, overflow, HLV POST, other BTC POST, other BTC GET
$denials = @(
    @{ name = 'negative_home'; role = 'btc'; method = 'POST'; body = '{"homeScore":-1,"awayScore":1}'; expectedStatus = 400 },
    @{ name = 'missing_away'; role = 'btc'; method = 'POST'; body = '{"homeScore":1}'; expectedStatus = 400 },
    @{ name = 'decimal_home'; role = 'btc'; method = 'POST'; body = '{"homeScore":1.5,"awayScore":1}'; expectedStatus = 400 },
    @{ name = 'overflow_int32'; role = 'btc'; method = 'POST'; body = '{"homeScore":2147483648,"awayScore":1}'; expectedStatus = 400 },
    @{ name = 'hlv_post_forbidden'; role = 'hlv'; method = 'POST'; body = '{"homeScore":3,"awayScore":0}'; expectedStatus = 403 },
    @{ name = 'other_btc_post_forbidden'; role = 'other'; method = 'POST'; body = '{"homeScore":3,"awayScore":0}'; expectedStatus = 403 },
    @{ name = 'other_btc_get_forbidden'; role = 'other'; method = 'GET'; body = $null; expectedStatus = 403 }
)

foreach ($d in $denials) {
    $res = Invoke-ApiStep -Role $d.role -Path $resultPath -Body $d.body
    if ([int]$res.status -ne [int]$d.expectedStatus) {
        throw "$($d.name): expected status $($d.expectedStatus), got $($res.status)"
    }
    Record-Step -Name $d.name -Role $d.role -Method $d.method -Status $res.status -Body $res.body

    $verify = Invoke-ApiStep -Role 'btc' -Path $resultPath
    if ([int]$verify.status -ne 200) {
        throw "Verify GET after $($d.name) failed: $($verify.status)"
    }
    Assert-Score -Body $verify.body -ExpectedHome 2 -ExpectedAway 1 -Context "Verify GET after $($d.name)"
    Record-Step -Name "verify_2_1_after_$($d.name)" -Role 'btc' -Method 'GET' -Status $verify.status -Body $verify.body
}

# 7. Verify schedule GET reflects result 2-1
$sched = Invoke-ApiStep -Role 'btc' -Path $schedulePath
if ([int]$sched.status -ne 200) { throw "Schedule GET failed: $($sched.status)" }
if ($sched.body.canEditResult -ne $true) { throw 'Schedule GET expected canEditResult=true for BTC' }
$matchedFixture = $null
foreach ($round in $sched.body.rounds) {
    foreach ($m in $round.matches) {
        if ($m.id -eq $FixtureId) {
            $matchedFixture = $m
            break
        }
    }
    if ($null -ne $matchedFixture) { break }
}
if ($null -eq $matchedFixture) { throw "Fixture $FixtureId not found in schedule GET" }
Assert-Score -Body $matchedFixture -ExpectedHome 2 -ExpectedAway 1 -Context 'Schedule GET'

$schedHlv = Invoke-ApiStep -Role 'hlv' -Path $schedulePath
if ([int]$schedHlv.status -ne 200) { throw "HLV Schedule GET failed: $($schedHlv.status)" }
if ($schedHlv.body.canEditResult -ne $false) { throw 'Schedule GET expected canEditResult=false for HLV' }

$evidence = [ordered]@{
    leagueId = $LeagueId
    fixtureId = $FixtureId
    homeTeamName = $r1.body.homeTeamName
    awayTeamName = $r1.body.awayTeamName
    scheduleFixtureResult = [ordered]@{
        homeScore = $matchedFixture.result.homeScore
        awayScore = $matchedFixture.result.awayScore
    }
    btcCanEditResult = [bool]$sched.body.canEditResult
    hlvCanEditResult = [bool]$schedHlv.body.canEditResult
    steps = $steps
    passed = $true
}

if ($EvidenceOut) {
    $dir = Split-Path -Parent $EvidenceOut
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $evidence | ConvertTo-Json -Depth 6 | Set-Content -Path $EvidenceOut -Encoding UTF8
}

Write-Host "PASS: API result smoke verified null -> 0-0 -> 2-1, 7 denials with 2-1 preserved, and schedule GET 2-1."
