$ErrorActionPreference='Stop'
$runner="$env:TEMP\FootLeague65-api.ps1"
$out='docs/evidence/platform';New-Item -ItemType Directory $out -Force|Out-Null
function Api($role,$path,$data=$null,$expected=200){$arg=@{Role=$role;Path=$path};if($null -ne $data){$json=$data|ConvertTo-Json -Depth 20 -Compress;$ascii= -join ($json.ToCharArray()|ForEach-Object{if([int]$_ -gt 127){'\u{0:x4}' -f [int]$_}else{[string]$_}});$arg.Body=$ascii};$r=(& $runner @arg|Out-String|ConvertFrom-Json);if($r.status -ne $expected){throw "Expected$expected got$($r.status): $path $($r.body)"};$r.body}
function Public($path,$expected=200){try{$r=Invoke-WebRequest "http://localhost:5080/public$path" -UseBasicParsing;if($expected -ne [int]$r.StatusCode){throw 'status'};$r.Content|ConvertFrom-Json}catch{if([int]$_.Exception.Response.StatusCode -ne $expected){throw}}}
$l=(Api btc /competitions @{name='FootLeague - Cúp Kết Nối 2026';startsOn='2026-12-01';endsOn='2026-12-31'} 201).id
$p="/competitions/$l"
docker exec footleague-postgres psql -U footleague -d footleague -v ON_ERROR_STOP=1 -c "INSERT INTO role_assignments(id,user_id,competition_id,role_code) SELECT gen_random_uuid(),id,'$l','TEAM_MANAGER' FROM users WHERE email='hlv.android63@footleague.test';"|Out-Null
foreach($name in @('Bắc Sơn FC','Đại Học Xanh','Thủ Dầu Một United','Thanh Niên FC')){$t=[guid]::NewGuid().ToString();$r="$p/teams/$t";Api hlv "$p/teams" @{id=$t;name=$name}|Out-Null;for($i=1;$i -le 11;$i++){Api hlv "$r/players/$([guid]::NewGuid())" @{playerCode="PUB-$($t.Substring(0,6))-$i";fullName="Private player $i"}|Out-Null};Api hlv "$r/submit" @{}|Out-Null;Api btc "$r/decision" @{approve=$true}|Out-Null}
Public $p 404|Out-Null
$s=Api btc "$p/schedule" @{}
Api btc "$p/publication" @{published=$true} 400|Out-Null
$i=0;foreach($m in $s.rounds.matches){$d=[DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(7)).Date.AddDays(1+[math]::Floor($i/2));$time=if($i%2 -eq 0){'17:30'}else{'19:30'};Api btc "$p/schedule/$($m.id)/assignment" @{venueName='Sân FootLeague - Bình Dương';localDate=$d.ToString('yyyy-MM-dd');localTime=$time}|Out-Null;$i++}
$m=@($s.rounds.matches)[0];$second=@($s.rounds.matches)[1]
Api btc "$p/schedule/$($m.id)/result" @{homeScore=2;awayScore=1}|Out-Null
Api btc "$p/schedule/$($second.id)/result" @{homeScore=0;awayScore=0}|Out-Null
Api hlv "$p/publication" @{published=$true} 403|Out-Null
Api other "$p/publication" @{published=$true} 403|Out-Null
Api btc "$p/publication" @{published=$true}|Out-Null
$v=Public $p
if($v.teamCount -ne 4 -or @($v.matches).Count -ne 12 -or $v.status -ne 'ONGOING'){throw 'Public projection wrong'}
$json=$v|ConvertTo-Json -Depth 30 -Compress
foreach($word in @('password','playerCode','fullName','rejectionReason','decisionReason','decidedBy','submittedAt','Private player')){if($json.Contains($word)){throw "Private leak $word"}}
Api btc "$p/schedule/$($m.id)/result" @{homeScore=3;awayScore=1}|Out-Null
$v=Public $p;$r=$v.matches|Where-Object id -eq $m.id;if($r.score.home -ne 3){throw 'Public result stale'}
$single=Public "/matches/$($m.id)";if($single.score.home -ne 3){throw 'Public direct match stale'}
$old='ed78e78c-a0b4-4091-ab72-0796c8ca326c';$private=Api btc "/competitions/$old/schedule";Public "/competitions/$old" 404|Out-Null;Public "/matches/$($private.rounds[0].matches[0].id)" 404|Out-Null
$cup='57630af7-9050-4597-aabc-3c95c43286d1';$groups='0e94b1aa-2cde-4124-b278-f6f311ba66ab'
foreach($id in @($cup,$groups)){Api btc "/competitions/$id/publication" @{published=$true}|Out-Null;$pub=Public "/competitions/$id";$str=$pub|ConvertTo-Json -Depth 30 -Compress;foreach($key in @('decisionReason','decisionHistory','decidedBy','email','players','playerCode')){if($str.Contains($key)){throw "Cup leak$key"}}}
Api btc "$p/publication" @{published=$false}|Out-Null;Public $p 404|Out-Null;Api btc "$p/publication" @{published=$true}|Out-Null
@{leagueId=$l;matchId=$m.id;cupId=$cup;groupId=$groups;passed=$true;score=@{home=3;away=1};checks=@('draft404','publish requires schedule assignments','HLV/otherBTC403','private DTO field exclusion','live result refresh','cup/groups no decision leakage','unpublish404')}|ConvertTo-Json -Depth 8|Set-Content "$out/api-verification.json" -Encoding UTF8
Public $p|ConvertTo-Json -Depth 30|Set-Content "$out/public-league.json" -Encoding UTF8
'Public API acceptance PASS'