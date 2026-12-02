param([string]$Device='emulator-5554')
# Dot-source after match-center-browser.cjs provisions the isolated demo fixtures.
$MCCRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$MCCFixture=Get-Content (Join-Path $PSScriptRoot '.artifacts/match-center-fixture.json') -Raw | ConvertFrom-Json
$MCCAdb=Join-Path $env:LOCALAPPDATA 'Android/Sdk/platform-tools/adb.exe'
$MCCEvidence=Join-Path $MCCRoot 'docs/evidence/match-center'
New-Item -ItemType Directory -Force $MCCEvidence | Out-Null
function MCCUi {
 $r=& $MCCAdb -s $Device shell uiautomator dump --compressed /sdcard/mc-ui.xml 2>&1
 if(($r -join ' ') -notlike '*dumped to*'){throw 'Cannot read Android UI'}
 $dest=Join-Path $PSScriptRoot '.artifacts/android-ui.xml'
 & $MCCAdb -s $Device pull /sdcard/mc-ui.xml $dest 2>$null | Out-Null
 [xml](Get-Content $dest -Raw -Encoding UTF8)
}
function MCCNode([string]$label){$d=MCCUi;$nodes=$d.SelectNodes('//node');$exact=$nodes|Where-Object {$_.'content-desc' -eq $label -or $_.text -eq $label -or $_.hint -eq $label}|Select-Object -First 1;if($exact){return $exact};$nodes|Where-Object {$_.'content-desc' -like "$label*" -and $_.clickable -eq 'true'}|Select-Object -First 1}
function MCCTapNode($n){if(!$n){throw 'Android node missing'};$b=[regex]::Matches($n.bounds,'\d+')|ForEach-Object {[int]$_.Value};& $MCCAdb -s $Device shell input tap ([int](($b[0]+$b[2])/2)) ([int](($b[1]+$b[3])/2)) | Out-Null}
function MCCTap([string]$label){MCCTapNode (MCCNode $label)}
function MCCScrollTap([string]$label){for($i=0;$i -lt 15;$i++){$n=MCCNode $label;if($n){MCCTapNode $n;return};& $MCCAdb -s $Device shell input swipe 540 1790 540 650 300 | Out-Null};throw "Android label not observed: $label"}
function MCCSet([string]$label,[string]$value){MCCTap $label;& $MCCAdb -s $Device shell input keycombination 113 29 | Out-Null;& $MCCAdb -s $Device shell input keyevent 67 | Out-Null;& $MCCAdb -s $Device shell input text ($value.Replace(' ','%s')) | Out-Null}
function MCCLogin([string]$role){MCCSet 'Email' $MCCFixture.credentials.$role;MCCSet 'Mật khẩu' $MCCFixture.credentials.password;& $MCCAdb -s $Device shell input keyevent 4 | Out-Null;MCCTap 'Đăng nhập'}
function MCCApi([string]$role,[string]$route){
 $body=@{email=$MCCFixture.credentials.$role;password=$MCCFixture.credentials.password}|ConvertTo-Json
 $auth=Invoke-RestMethod -Method Post -Uri "$($MCCFixture.url)/auth/login" -ContentType 'application/json' -Body $body
 Invoke-RestMethod -Uri ($MCCFixture.url+$route) -Headers @{Authorization="Bearer $($auth.accessToken)"}
}
function MCCShot([string]$name){& $MCCAdb -s $Device shell screencap -p /sdcard/mc-shot.png | Out-Null;& $MCCAdb -s $Device pull /sdcard/mc-shot.png (Join-Path $MCCEvidence "$name.png") 2>$null | Out-Null}
function MCCOpenAssigned {
 for($i=0;$i -lt 12;$i++){$d=MCCUi;$n=$d.SelectNodes('//node')|Where-Object {$_.'content-desc' -like "*$($MCCFixture.androidUI.name)*"}|Select-Object -First 1;if($n){MCCTapNode $n;return};& $MCCAdb -s $Device shell input swipe 540 1700 540 650 300 | Out-Null};throw 'Assigned Android fixture not observed'
}
function MCCRefSubmit {
 $d=MCCUi;$n=$d.SelectNodes('//node')|Where-Object {$_.class -eq 'android.widget.EditText' -and $_.hint -like 'Phút*'}|Select-Object -First 1
 if(!$n){& $MCCAdb -s $Device shell input swipe 540 1700 540 850 300 | Out-Null;$d=MCCUi;$n=$d.SelectNodes('//node')|Where-Object {$_.class -eq 'android.widget.EditText' -and $_.hint -like 'Phút*'}|Select-Object -First 1}
 MCCTapNode $n;& $MCCAdb -s $Device shell input keycombination 113 29 | Out-Null;& $MCCAdb -s $Device shell input keyevent 67 | Out-Null;& $MCCAdb -s $Device shell input text 12 | Out-Null;& $MCCAdb -s $Device shell input keyevent 4 | Out-Null
 MCCScrollTap 'Lưu nháp';$p="/competitions/$($MCCFixture.androidUI.leagueId)/schedule/$($MCCFixture.androidUI.fixtureId)/center"
 $r=MCCApi ref $p;if($r.report.document.events[0].minute -ne 12){throw 'Android minute save did not persist'}
 MCCScrollTap 'Gửi biên bản';$r=MCCApi ref $p;if($r.report.status -ne 'PENDING' -or $r.officialResult){throw 'Android submit state mismatch'}
 for($i=0;$i -lt 5;$i++){& $MCCAdb -s $Device shell input swipe 540 550 540 1750 200 | Out-Null};MCCShot 'android-ref-submitted'
 'Android referee saved minute 12 and submitted; official result is still absent'
}
function MCCOpenOrganizer {
 MCCTap 'Trang chủ';MCCSet 'Tìm giải' $MCCFixture.androidUI.name;& $MCCAdb -s $Device shell input keyevent 4 | Out-Null;MCCTap 'Xem giải đấu';MCCTap 'Lịch & kết quả'
 $s=MCCApi btc "/competitions/$($MCCFixture.androidUI.leagueId)/schedule";$round=($s.rounds|Where-Object {@($_.matches.id) -contains $MCCFixture.androidUI.fixtureId}).number
 for($i=0;$i -lt 10;$i++){$d=MCCUi;$n=$d.SelectNodes('//node')|Where-Object {$_.'content-desc' -like "$($MCCFixture.androidUI.name)*Vòng $round*"}|Select-Object -First 1;if($n){MCCTapNode $n;break};& $MCCAdb -s $Device shell input swipe 540 1700 540 650 300 | Out-Null}
 MCCTap 'Match Center · Biên bản'
}
function MCCConfirm {
 MCCScrollTap 'Xác nhận';$p="/competitions/$($MCCFixture.androidUI.leagueId)";$r=MCCApi btc "$p/schedule/$($MCCFixture.androidUI.fixtureId)/center"
 if($r.report.status -ne 'CONFIRMED' -or $r.officialResult.home -ne 2 -or $r.officialResult.away -ne 1){throw 'Android confirmation did not persist'}
 $rows=(MCCApi btc "$p/standings").rows;if(@($rows|Where-Object {$_.played -eq 1}).Count -ne 2 -or $rows[0].points -ne 3 -or $rows[1].points -ne 0){throw 'Android standings mismatch'}
 for($i=0;$i -lt 6;$i++){& $MCCAdb -s $Device shell input swipe 540 550 540 1750 200 | Out-Null};MCCShot 'android-btc-confirmed'
 'Android organizer confirmed 2-1; new API GET verifies played 1 each and points 3/0'
}
