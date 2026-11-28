param(
    [string]$BaseUrl = 'http://127.0.0.1:18080',
    [string]$PublicUrl = '',
    [int]$TimeoutSeconds = 120
)
$ErrorActionPreference = 'Stop'
$BaseUrl = $BaseUrl.TrimEnd('/')
$root = Split-Path -Parent $PSScriptRoot
$evidence = Join-Path $root 'docs/evidence'
New-Item -ItemType Directory -Force -Path $evidence | Out-Null
$report = Join-Path $evidence ('swarm-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
$script:results = @()
function Invoke-Docker {
    $ErrorActionPreference = 'Continue'
    $output = & docker.exe @args 2>&1
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) { throw "Docker command failed: $args : $output" }
    foreach ($line in $output) {
        if ($line -is [System.Management.Automation.ErrorRecord]) { Write-Host $line }
        else { $line }
    }
}
function Api([string]$Path) {
    Invoke-RestMethod -Uri "$BaseUrl$Path" -TimeoutSec 5 -ErrorAction Stop
}
function Assert-True($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Wait-Until([scriptblock]$Condition, [string]$Description) {
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        try { if (& $Condition) { return } } catch { }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    throw "Timed out: $Description"
}
function Containers([string]$Service) {
    @(Invoke-Docker ps --filter "label=com.docker.swarm.service.name=$Service" --format '{{.ID}}')
}
function Healthy([string]$Service, [int]$Count) {
    $ids = @(Containers $Service)
    if ($ids.Count -ne $Count) { return $false }
    foreach ($id in $ids) {
        if ((Invoke-Docker inspect --format '{{.State.Health.Status}}' $id) -ne 'healthy') { return $false }
    }
    return $true
}
function Test-Step([string]$Name, [scriptblock]$Body) {
    Write-Host "`n=== $Name ==="
    try {
        & $Body
        $script:results += [pscustomobject]@{Test=$Name; Result='PASS'}
        Write-Host "PASS: $Name" -ForegroundColor Green
    } catch {
        $script:results += [pscustomobject]@{Test=$Name; Result='FAIL'}
        Write-Host "FAIL: $Name : $($_.Exception.Message)" -ForegroundColor Red
    }
}
function Require-Record($Record) {
    $found = @(Api '/api/prompts' | Where-Object { $_.id -eq $Record.id })
    Assert-True ($found.Count -eq 1) 'Record missing or duplicated'
    foreach ($field in @('name','category','version','content','created_at')) {
        Assert-True ($found[0].$field -eq $Record.$field) "Record changed: $field"
    }
}
Start-Transcript -Path $report | Out-Null
$restore = $false
try {
    Write-Host 'PromptVault Swarm infrastructure test suite (single node)'
    Invoke-Docker node ls | Out-Host
    Invoke-Docker stack services promptvault | Out-Host
    Assert-True ((Invoke-Docker info --format '{{.Swarm.ControlAvailable}}') -eq 'true') 'Run on a Swarm manager'
    Assert-True (@(Invoke-Docker node ls -q).Count -eq 1) 'This suite assumes a single node'
    Assert-True ((Invoke-Docker service inspect promptvault_backend --format '{{.Spec.Mode.Replicated.Replicas}}') -eq '2') 'Expected baseline of 2 backend replicas'
    $restore = $true
    Wait-Until { (Healthy 'promptvault_backend' 2) -and (Healthy 'promptvault_db' 1) -and (Healthy 'promptvault_frontend' 1) -and ((Api '/api/ready').status -eq 'ready') } 'healthy baseline'
    Test-Step 'SW-01 Functional and topology' {
        $services = @(Invoke-Docker stack services promptvault --format '{{.Name}}')
        Assert-True ($services.Count -eq 3) 'Expected exactly 3 services'
        foreach ($name in @('frontend','backend','db')) { Assert-True ($services -contains "promptvault_$name") "Missing service $name" }
        Assert-True ((Api '/api/health').status -eq 'ok') 'Health check failed'
        $body = @{name=('Swarm evidence ' + [guid]::NewGuid().ToString('N')); category='Coding'; version='1.0'; content='Synthetic infrastructure test prompt.'} | ConvertTo-Json
        $script:record = Invoke-RestMethod -Uri "$BaseUrl/api/prompts" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 10
        Require-Record $script:record
        Write-Host "Saved and retrieved prompt ID $($script:record.id)"
    }
    Test-Step 'SW-02 Network, volume and secret configuration' {
        foreach ($network in @('web','data')) {
            $actual = Invoke-Docker network inspect "promptvault_$network" --format '{{.Driver}} {{.Scope}} {{.Internal}}'
            Write-Host "$network : $actual"
            $expected = if ($network -eq 'data') {'overlay swarm true'} else {'overlay swarm false'}
            Assert-True ($actual -eq $expected) "Unexpected network configuration: $network"
        }
        foreach ($name in @('backend','db')) {
            $ports = Invoke-Docker service inspect "promptvault_$name" --format '{{json .Endpoint.Spec.Ports}}'
            Assert-True ($ports -in @('null','[]')) "Unexpected published port: $name"
        }
        $ports = Invoke-Docker service inspect promptvault_frontend --format '{{json .Endpoint.Spec.Ports}}' | ConvertFrom-Json
        Assert-True (@($ports).Count -eq 1 -and $ports.PublishedPort -eq 18080 -and $ports.TargetPort -eq 80) 'Unexpected frontend port'
        Invoke-Docker volume inspect promptvault_db_data --format '{{.Name}} {{.Driver}}' | Out-Host
        foreach ($name in @('backend','db')) {
            $refs = Invoke-Docker service inspect "promptvault_$name" --format '{{json .Spec.TaskTemplate.ContainerSpec.Secrets}}' | ConvertFrom-Json
            Assert-True (@($refs | Where-Object {$_.SecretName -eq 'promptvault_db_password'}).Count -eq 1) "Missing secret reference: $name"
        }
        Invoke-Docker service inspect promptvault_backend --format '{{json .Spec.TaskTemplate.RestartPolicy}}' | Out-Host
    }
    Test-Step 'SW-03 Scale backend 2 to 3' {
        Invoke-Docker service scale promptvault_backend=3 | Out-Host
        Wait-Until { Healthy 'promptvault_backend' 3 } 'three healthy backend containers'
        Invoke-Docker stack services promptvault | Out-Host
        Invoke-Docker stack ps promptvault --filter desired-state=running | Out-Host
        Assert-True ((Api '/api/ready').status -eq 'ready') 'API not ready after scale'
    }
    Test-Step 'SW-04 Load balancing' {
        Assert-True (Healthy 'promptvault_backend' 3) 'Expected three healthy backend replicas'
        $instances = @(1..30 | ForEach-Object {
            (Invoke-RestMethod -Uri "$BaseUrl/api/instance" -DisableKeepAlive -TimeoutSec 5).instance
        })
        $groups = @($instances | Where-Object { $_ } | Group-Object)
        $groups | Select-Object Name,Count | Format-Table | Out-Host
        Assert-True ($groups.Count -ge 2) 'Fewer than two distinct instances observed; check connection reuse and retry'
    }
    Test-Step 'SW-05 Automatic task replacement' {
        Assert-True (Healthy 'promptvault_backend' 3) 'Expected three healthy backend replicas'
        $before = @(Containers 'promptvault_backend')
        $victim = $before[0]
        Write-Host "Stopping backend container $victim"
        Invoke-Docker kill $victim | Out-Host
        Wait-Until { (Healthy 'promptvault_backend' 3) -and (@(Containers 'promptvault_backend') -notcontains $victim) } 'replacement backend container'
        $after = @(Containers 'promptvault_backend')
        Assert-True (@($after | Where-Object {$_ -notin $before}).Count -ge 1) 'No new container ID observed'
        Write-Host "Before: $before`nAfter: $after"
        Invoke-Docker service ps promptvault_backend | Out-Host
        Assert-True ((Api '/api/ready').status -eq 'ready') 'API not ready after recovery'
    }
    Test-Step 'SW-06 Database persistence' {
        Assert-True ($null -ne $script:record) 'Functional test record missing'
        Require-Record $script:record
        $old = @(Containers 'promptvault_db')[0]
        Invoke-Docker service update --force promptvault_db | Out-Host
        Wait-Until { (Healthy 'promptvault_db' 1) -and (@(Containers 'promptvault_db') -notcontains $old) -and ((Api '/api/ready').status -eq 'ready') } 'database replacement and readiness'
        $new = @(Containers 'promptvault_db')[0]
        Write-Host "Database container before: $old; after: $new"
        Require-Record $script:record
        Write-Host "Prompt ID $($script:record.id) survived database replacement"
        Invoke-Docker service ps promptvault_db | Out-Host
    }
    if ($PublicUrl) {
        Test-Step 'SW-07 Public HTTPS access' {
            $url = $PublicUrl.TrimEnd('/')
            Assert-True ($url.StartsWith('https://')) 'Expected HTTPS URL'
            Assert-True ((Invoke-WebRequest -Uri "$url/" -UseBasicParsing -TimeoutSec 15).StatusCode -eq 200) 'Public frontend failed'
            Assert-True ((Invoke-RestMethod -Uri "$url/api/ready" -TimeoutSec 15).status -eq 'ready') 'Public API not ready'
            Assert-True ($null -ne $script:record) 'Functional test record missing'
            $found = @(Invoke-RestMethod -Uri "$url/api/prompts" -TimeoutSec 15 | Where-Object {$_.id -eq $script:record.id -and $_.name -eq $script:record.name})
            Assert-True ($found.Count -eq 1) 'Public record not found'
            Write-Host 'Public frontend, readiness and persisted record verified'
        }
    } else { Write-Host 'SW-07 skipped: no PublicUrl supplied' }
} catch {
    $script:results += [pscustomobject]@{Test='Preflight or suite execution'; Result='FAIL'}
    Write-Host $_ -ForegroundColor Red
} finally {
    if ($restore) {
        Test-Step 'SW-08 Restore baseline' {
            Invoke-Docker service scale promptvault_backend=2 | Out-Host
            Wait-Until { (Healthy 'promptvault_backend' 2) -and (Healthy 'promptvault_db' 1) -and ((Api '/api/ready').status -eq 'ready') } 'baseline recovery'
            Invoke-Docker stack services promptvault | Out-Host
        }
    }
    Write-Host "`n=== Summary ==="
    $script:results | Format-Table -AutoSize | Out-Host
    $failed = @($script:results | Where-Object {$_.Result -eq 'FAIL'}).Count
    Write-Host "Failed: $failed | Evidence: $report"
    Stop-Transcript | Out-Null
}
if ($failed -gt 0) { exit 1 }
exit 0
