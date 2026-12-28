# Compares Odin with TypeScript, in Clay and outside: the same work, one after the other as they would disturb each other. See bench\.
param([string]$Odin = $(if (Test-Path 'C:\tools\odin\dist\odin.exe') { 'C:\tools\odin\dist\odin.exe' } else { 'odin' }), [int]$Rounds = 3)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
.\make.ps1 -Odin $Odin
. .\msvc.ps1
New-Item -ItemType Directory -Force build | Out-Null
foreach ($one in @('windows_amd64', 'exe'), @('js_wasm32', 'wasm')) { # with the options of "odin-clay build"
    & $Odin build bench\plain "-target:$($one[0])" "-out:build\bench.$($one[1])" -o:speed -no-bounds-check -disable-assert -no-type-assert
    if ($LASTEXITCODE) { throw 'The kernels do not compile' }
}
.\odin-clay.exe build bench "-odin:$Odin"
if ($LASTEXITCODE) { throw 'The benchmark cannot be built for Clay' }

$times = @{}; $results = @{}; $kernels = [Collections.Generic.List[string]]::new()
function Add-Times([string]$Where, [object[]]$Printed) {
    $found = 0
    foreach ($line in $Printed) {
        if ($line -notmatch '^RESULT (?:(odin|ts) )?(\w+) ([\d.]+) ([\d.-]+)$') { continue }
        $found++
        $who, $kernel = "$Where$($Matches[1])", $Matches[2]
        $time, $result = [double]$Matches[3], [double]$Matches[4]
        if (-not $kernels.Contains($kernel)) { $kernels.Add($kernel) }
        if (-not $results.ContainsKey($kernel)) { $results[$kernel] = $result }
        if ([math]::Abs($results[$kernel] - $result) -gt 1e-5) { throw "$who comes to another result in ${kernel}: $result, not $($results[$kernel])" }
        $times["$who $kernel"] += @($time)
    }
    if ($found -lt 7) { $Printed; throw "$Where did not finish" }
}
for ($round = 0; $round -lt $Rounds; $round++) {
    Add-Times 'native' (& .\build\bench.exe)
    Add-Times 'wasm' (& node test\run.mjs build\bench.wasm)
    Add-Times 'js' (& node bench\plain.mjs)
    Add-Times 'clay-' (& cmd /c 'cd bench && clay run --headless --frames 430 2>&1')
}

function Get-Time([string]$Who, [string]$Kernel) {
    $all = @($times["$Who $Kernel"] | Where-Object { $null -ne $_ } | Sort-Object)
    if ($all) { $all[[math]::Floor($all.Count / 2)] }
}
function Format-Time($Time) { if ($null -eq $Time) { '-' } else { $Time.ToString('0.00', [cultureinfo]::InvariantCulture) } }
'Milliseconds, the median. The last column: how many times as long Odin takes in Clay as TypeScript does.'
''
'| Work | Odin, native | Odin, WebAssembly in node | JavaScript in node | Odin in Clay | TypeScript in Clay | Odin / TypeScript in Clay |'
'|---|---:|---:|---:|---:|---:|---:|'
foreach ($kernel in $kernels) {
    $row = 'native', 'wasm', 'js', 'clay-odin', 'clay-ts' | ForEach-Object { Format-Time (Get-Time $_ $kernel) }
    "| $kernel | $($row -join ' | ') | $(Format-Time ((Get-Time 'clay-odin' $kernel) / (Get-Time 'clay-ts' $kernel))) |"
}
