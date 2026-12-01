# Run from the repository root, after building the solution.
$ErrorActionPreference = 'Stop'
$dbName = 'footleague_test_' + [guid]::NewGuid().ToString('N')
$pgUser = docker exec footleague-postgres printenv POSTGRES_USER
$pgPass = docker exec footleague-postgres printenv POSTGRES_PASSWORD
$mapping = docker port footleague-postgres 5432/tcp | Select-Object -First 1
$port = ($mapping -split ':')[-1]
docker exec footleague-postgres createdb -U $pgUser $dbName
if ($LASTEXITCODE) { throw 'Cannot create isolated database' }
$server = $null
try {
    $env:ConnectionStrings__Postgres = "Host=127.0.0.1;Port=$port;Database=$dbName;Username=$pgUser;Password=$pgPass"
    $env:ASPNETCORE_ENVIRONMENT = 'Development'
    $env:FOOTLEAGUE_DEMO_PASSWORD = [guid]::NewGuid().ToString('N')
    $api = 'backend/src/FootLeague.Api'
    foreach ($attempt in 1..2) {
        dotnet tool run dotnet-ef database update --no-build --project backend/src/FootLeague.Infrastructure --startup-project $api
        if ($LASTEXITCODE) { throw 'Migration failed' }
    }
    dotnet run --project $api --no-build --no-launch-profile -- --seed-demo
    if ($LASTEXITCODE) { throw 'Demo seed failed' }
    $url = 'http://127.0.0.1:15081'
    if(Get-NetTCPConnection -LocalPort 15081 -State Listen -ErrorAction SilentlyContinue){ throw 'Test port 15081 busy' }
    $exe = Resolve-Path "$api/bin/Debug/net10.0/FootLeague.Api.exe"
    $server = Start-Process $exe -ArgumentList '--urls',$url -WindowStyle Hidden -PassThru
    foreach ($attempt in 1..30) {
        try { if ((Invoke-RestMethod "$url/health").status -eq 'Healthy') { break } } catch { Start-Sleep -Milliseconds 500 }
    }
    $login = @{email='btc@footleague.test';password=$env:FOOTLEAGUE_DEMO_PASSWORD} | ConvertTo-Json
    $token = (Invoke-RestMethod "$url/auth/login" -Method Post -Body $login -ContentType application/json).accessToken
    $auth = @{Authorization="Bearer $token"}
    $inputData = @{name='Giải bóng đá sinh viên TDMU';startsOn='2027-01-10';endsOn='2027-03-14'}
    Add-Type -AssemblyName System.Net.Http
    $http = [Net.Http.HttpClient]::new()
    function PostLeague($data,$headers) {
        $body = [Text.Encoding]::UTF8.GetBytes(($data | ConvertTo-Json))
        $request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Post,"$url/competitions")
        foreach ($k in $headers.Keys) { $request.Headers.Add($k,$headers[$k]) }
        $request.Content = [Net.Http.ByteArrayContent]::new($body)
        $request.Content.Headers.ContentType = [Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/json; charset=utf-8')
        $response = $http.SendAsync($request).Result
        @{StatusCode=[int]$response.StatusCode; Content=$response.Content.ReadAsStringAsync().Result}
    }
    function ExpectFailure($code,$data,$headers) {
        $response = PostLeague $data $headers
        if ($response.StatusCode -ne $code) {throw "Expected $code, got $($response.StatusCode)"}
        if ($code -eq 400 -and -not (($response.Content | ConvertFrom-Json).errors.name)){throw "Missing name error: $($response.Content)"}
    }
    ExpectFailure 401 $inputData @{}
    $blank = $inputData.Clone()
    $blank.name = ' '
    ExpectFailure 400 $blank $auth
    $created = PostLeague $inputData $auth
    if($created.StatusCode -ne 201){throw 'Expected HTTP 201'}
    $id = ($created.Content | ConvertFrom-Json).id
    $detail = Invoke-RestMethod "$url/competitions/$id" -Headers $auth
    $list = Invoke-RestMethod "$url/competitions" -Headers $auth
    if ($detail.name -ne $inputData.name -or $list.Count -ne 1 -or $list[0].id -ne $id -or $detail.rules.pointsForWin -ne 3) {throw 'Readback failed'}
    docker exec footleague-postgres psql -U $pgUser -d $dbName -v ON_ERROR_STOP=1 -c 'UPDATE users SET can_create_competitions=false'
    if ($LASTEXITCODE) {throw 'Could not change test role'}
    ExpectFailure 403 $inputData $auth
    if ((docker exec footleague-postgres psql -U $pgUser -d $dbName -Atc 'select count(*) from competitions') -ne '1') {throw 'Unexpected row count'}
    Write-Host 'PASS: migration twice, login, HTTP 401/400/201/403, fresh list and detail, one persisted row.'
} finally {
    if ($server -and !$server.HasExited) { $server.Kill(); $server.WaitForExit() }
    docker exec footleague-postgres dropdb -U $pgUser $dbName
}
