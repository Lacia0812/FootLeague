$ErrorActionPreference='Stop'
$runner="$env:TEMP\FootLeague65-api.ps1"
$evidence='docs/evidence/7-android'
New-Item -ItemType Directory $evidence -Force|Out-Null
function Api($role,$path,$body=$null,$status=200){$a=@{Role=$role;Path=$path};if($null -ne $body){$a.Body=($body|ConvertTo-Json -Depth 25 -Compress)};$r=(& $runner @a|Out-String|ConvertFrom-Json);if($r.status -ne $status){throw "Expected $status got $($r.status) $path $($r.body)"};$r.body}
function Check($ok,$msg){if(!$ok){throw $msg}}
function Save($s,$l,$m,$score){Api btc "/competitions/$l/tournament/matches/$($m.id)/result" $score}
function Prepare($n,$format,$opts){
$l=(Api btc /competitions @{name="Stage7 $format $n";startsOn='2027-01-10';endsOn='2027-03-14';formatCode=$format;cup=$opts} 201).id
$sql="INSERT INTO role_assignments(id,user_id,competition_id,role_code) SELECT gen_random_uuid(),id,'$l','TEAM_MANAGER' FROM users WHERE email='hlv.android63@footleague.test';"
docker exec footleague-postgres psql -U footleague -d footleague -v ON_ERROR_STOP=1 -c $sql|Out-Null
for($i=1;$i -le $n;$i++){
$id=[guid]::NewGuid().ToString();$p="/competitions/$l/teams/$id"
Api hlv "/competitions/$l/teams" @{id=$id;name="Doi $i - Cup $n"}|Out-Null
for($j=1;$j -le 11;$j++){Api hlv "$p/players/$([guid]::NewGuid())" @{playerCode="S7-$($id.Substring(0,8))-$j";fullName="Cau thu $j"}|Out-Null}
Api hlv "$p/submit" @{}|Out-Null;Api btc "$p/decision" @{approve=$true}|Out-Null
}
$view=Api btc "/competitions/$l/tournament"
$seed=@($view.approvedTeams.id)
$view=Api btc "/competitions/$l/tournament/generate" @{seeds=$seed}
$again=Api btc "/competitions/$l/tournament/generate" @{seeds=$seed}
Check (($view.state|ConvertTo-Json -Depth 25 -Compress) -eq ($again.state|ConvertTo-Json -Depth 25 -Compress)) 'generation not idempotent'
@{league=$l;view=$view}
}
function Finish($l,$v){
while(!$v.state.champion){$m=@($v.state.nodes.matches|Where-Object {$null -eq $_.score -and $_.home -ne [guid]::Empty.ToString() -and $_.away -ne [guid]::Empty.ToString()})[0];if(!$m){throw 'No playable match'};$score=if($m.leg -eq 2){@{home=0;away=2}}else{@{home=2;away=0}};$v=Save $v $l $m $score};$v
}
$c5=Prepare 5 KNOCKOUT @{legs=1;finalSingle=$true};$v=Finish $c5.league $c5.view
Check (@($v.state.nodes.matches|Where-Object {$null -ne $_.score}).Count -eq 4) 'five-team real matches'
Check (@($v.state.nodes|Where-Object {$_.resolved -and @($_.matches).Count -eq 0}).Count -eq 3) 'byes created matches'
$v|ConvertTo-Json -Depth 30|Set-Content "$evidence/cup5.json" -Encoding UTF8
$c4=Prepare 4 KNOCKOUT @{legs=2;finalSingle=$true};$l=$c4.league;$v=$c4.view
$semi=$v.state.nodes[0];$m1=$semi.matches[0];$m2=$semi.matches[1]
Check ($m1.home -eq $m2.away -and $m1.away -eq $m2.home) 'legs not reversed'
$v=Save $v $l $m1 @{home=1;away=0};Check (!$v.state.nodes[0].winner) 'advanced before second leg'
$v=Save $v $l $m2 @{home=1;away=0;penaltyHome=4;penaltyAway=5}
Check ($v.state.nodes[0].winner -eq $m1.home) 'penalties associated wrong team'
foreach($m in @($v.state.nodes[1].matches)){$v=Save $v $l $m $(if($m.leg -eq 2){@{home=0;away=2}}else{@{home=2;away=0}})}
$final=$v.state.nodes[-1].matches[0];$originalHome=$final.home
$v=Save $v $l $m2 @{home=2;away=0}
Check ($v.state.nodes[-1].matches[0].id -eq $final.id -and $v.state.nodes[-1].matches[0].home -ne $originalHome) 'unplayed descendant not updated'
$v=Save $v $l $m2 @{home=1;away=0;penaltyHome=4;penaltyAway=5}
$v=Save $v $l $final @{home=2;away=1}
$before=($v.state|ConvertTo-Json -Depth 30 -Compress)
Api btc "/competitions/$l/tournament/matches/$($m2.id)/result" @{home=2;away=0} 400|Out-Null
$read=Api btc "/competitions/$l/tournament"
Check (($read.state|ConvertTo-Json -Depth 30 -Compress) -eq $before) 'conflict changed persisted document'
$v=Save $v $l $final @{home=2;away=1}
Check (($v.state|ConvertTo-Json -Depth 30 -Compress) -eq $before) 'duplicate result advanced twice'
Api hlv "/competitions/$l/tournament/matches/$($final.id)/result" @{home=9;away=0} 403|Out-Null
Api other "/competitions/$l/tournament" $null 403|Out-Null
Check (@($v.state.nodes.matches).Count -eq 5) 'two-leg cup match count'
$v|ConvertTo-Json -Depth 30|Set-Content "$evidence/cup4.json" -Encoding UTF8
$g10=Prepare 10 GROUP_KNOCKOUT @{legs=1;finalSingle=$true;groupCount=2;qualifyPerGroup=2};$l=$g10.league;$v=$g10.view
Check (@($v.state.groups.matches).Count -eq 20) 'group match count'
Api btc "/competitions/$l/tournament/qualify" @{} 400|Out-Null
foreach($m in @($v.state.groups.matches)){$v=Save $v $l $m @{home=0;away=0}}
$prior=$v.state|ConvertTo-Json -Depth 30 -Compress
Api btc "/competitions/$l/tournament/qualify" @{} 400|Out-Null
$read=Api btc "/competitions/$l/tournament";Check (($read.state|ConvertTo-Json -Depth 30 -Compress) -eq $prior) 'tie pending mutated bracket'
for($i=0;$i -lt 2;$i++){$v=Api btc "/competitions/$l/tournament/decision" @{group=$i;order=@($v.state.groups[$i].teams);reason='Stage7: boc tham theo dieu le khi bang moi tieu chi'}}
$v=Api btc "/competitions/$l/tournament/qualify" @{}
Check ($v.state.nodes[0].home -eq $v.state.groups[0].decision[0] -and $v.state.nodes[0].away -eq $v.state.groups[1].decision[1]) 'cross-group pairing1'
Check ($v.state.nodes[1].home -eq $v.state.groups[0].decision[1] -and $v.state.nodes[1].away -eq $v.state.groups[1].decision[0]) 'cross-group pairing2'
Check (@($v.state.groups|Where-Object {$_.decisionReason -and $_.decidedBy -and $_.decidedAt}).Count -eq 2) 'decisions not audited'
$v=Finish $l $v;Check (@($v.state.nodes.matches).Count -eq 3) 'group knockout3matches'
Check ($v.state.champion -eq $v.state.groups[0].decision[0]) 'wrong group champion'
$v|ConvertTo-Json -Depth 30|Set-Content "$evidence/groups10.json" -Encoding UTF8
$legacy=Api hlv /competitions/ed78e78c-a0b4-4091-ab72-0796c8ca326c/schedule
Check (@($legacy.rounds.matches).Count -eq 12) 'legacy schedule lost'
$legacyTable=Api hlv /competitions/ed78e78c-a0b4-4091-ab72-0796c8ca326c/standings
Check (@($legacyTable.rows).Count -eq 4) 'legacy standings lost'
@{cup5=$c5.league;cup4=$c4.league;groups10=$g10.league;passed=$true;cases=@('5teams4matches','4teams5matches penalties','10teams20+3 recorded ties','idempotency','correction rollback','HLV403 otherBTC403','legacy schedule/table')}|ConvertTo-Json -Depth 8|Set-Content "$evidence/verification.json" -Encoding UTF8
'API acceptance PASS (3 cups, permissions, conflict, idempotency, legacy); evidence saved'