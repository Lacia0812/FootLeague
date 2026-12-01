$ErrorActionPreference='Stop'
$runner="$env:TEMP\FootLeague65-api.ps1"
$league='ed78e78c-a0b4-4091-ab72-0796c8ca326c'
$p="/competitions/$league"
function Api($path,$body=$null,$role='btc') { $args66=@{Role=$role;Path=$path}; if($body){$args66.Body=$body}; $r=(& $runner @args66 | Out-String|ConvertFrom-Json); if($r.status -ne 200){throw "HTTP $($r.status)"}; return $r.body }
function Check($ok,$label){if(!$ok){throw $label}; Write-Output "PASS $label"}
$schedule=Api "$p/schedule"
$m=@($schedule.rounds.matches|Where-Object {$null -eq $_.result})[0]
$homeId66=$m.homeTeamId;$away=$m.awayTeamId
$r="$p/schedule/$($m.id)/result"
$steps=@()
$b=Api "$p/standings"; $steps+=@{step='unplayed';data=$b}
Check (($b.rows|Where-Object teamId -eq $homeId66).played -eq 0) 'unplayed team included with 0 matches'
Api $r '{"homeScore":0,"awayScore":0}'|Out-Null
$b=Api "$p/standings"; $steps+=@{step='draw';data=$b}
foreach($id in @($homeId66,$away)){$row=$b.rows|Where-Object teamId -eq $id; Check ($row.played -eq 1 -and $row.drawn -eq 1 -and $row.points -eq 1) '0-0 counts once as draw'}
Api $r '{"homeScore":2,"awayScore":1}'|Out-Null
$b=Api "$p/standings"; $steps+=@{step='edited';data=$b}
$h=$b.rows|Where-Object teamId -eq $homeId66; $a=$b.rows|Where-Object teamId -eq $away
Check ($h.played -eq 1 -and $a.played -eq 1 -and $h.goalDifference -eq 1 -and $a.goalDifference -eq -1 -and $h.points -eq 3 -and $a.points -eq 0) 'edit replaces draw with single 2-1 result'
Check (@($b.rows|Where-Object rank -eq 1).Count -eq 2) 'identical points GD GF share rank'
Api $r '{"homeScore":3,"awayScore":2}'|Out-Null
$b=Api "$p/standings"; $steps+=@{step='goals_for_tiebreak';data=$b}
Check ($b.rows[0].teamId -eq $homeId66 -and $b.rows[0].goalDifference -eq 1) 'equal points and GD uses goals scored'
Api $r '{"homeScore":4,"awayScore":1}'|Out-Null
$b=Api "$p/standings"; $steps+=@{step='goal_difference';data=$b}
Check ($b.rows[0].teamId -eq $homeId66 -and $b.rows[0].goalDifference -eq 3) 'goal difference criterion'
Api $r '{"homeScore":2,"awayScore":1}'|Out-Null
$b=Api "$p/standings"; $hlv=Api "$p/standings" $null 'hlv'
Check (($b.rows|ConvertTo-Json -Compress) -eq ($hlv.rows|ConvertTo-Json -Compress)) 'HLV and BTC read same table'
$other=(& $runner -Role other -Path "$p/standings"|Out-String|ConvertFrom-Json);Check ($other.status -eq 403) 'other BTC denied'
try {Invoke-WebRequest "http://localhost:5080$p/standings" -UseBasicParsing|Out-Null;throw 'anonymous allowed'}catch{if([int]$_.Exception.Response.StatusCode -ne 401){throw}}
@{fixtureId=$m.id;steps=$steps;final=$b;passed=$true}|ConvertTo-Json -Depth 20|Set-Content docs/evidence/6.6-android/api.json -Encoding UTF8
'PASS anonymous401; saved evidence'