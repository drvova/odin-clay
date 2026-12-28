# Compares Odin as WebAssembly in node with Odin as TypeScript in Clay, sends values through the bindings and messages between
# a server and two clients, and uses the example. All at once.
param([string]$Odin = $(if (Test-Path 'C:\tools\odin\dist\odin.exe') { 'C:\tools\odin\dist\odin.exe' } else { 'odin' }))
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
.\make.ps1 -Odin $Odin
.\odin-clay.exe update "-odin:$Odin" # now, as the builds below run at the same time
if ($LASTEXITCODE) { throw 'The bindings cannot be brought up to date' }

$translated = {
    param($Root, $Odin, $Name, $Mode, $Options, $Checks)
    $ErrorActionPreference = 'Stop'
    Set-Location $Root
    $lab = Join-Path $Root "build\$Name"
    New-Item -ItemType Directory -Force $lab | Out-Null
    & $Odin build test -target:js_wasm32 "-out:build\$Name.wasm" "-o:$Mode" @Checks
    if ($LASTEXITCODE) { throw 'The test does not compile' }
    $expected = & node test\run.mjs "build\$Name.wasm"
    & .\odin-clay.exe translate "build\$Name.wasm" "$lab\odin" 16 @Options
    Set-Content "$lab\main.ts" "import { _start } from `"./odin/odin`";`n_start();"
    Set-Content "$lab\clay.json" '{ "title": "Test", "entry": "main.ts" }'
    Copy-Item examples\cube\tsconfig.json $lab
    Set-Location $lab
    $printed = & clay run --headless --frames 1 | Where-Object { $_ -notmatch '^(Log:|native frames|Exit:)' }
    if (-not $printed) { throw 'Clay printed nothing' }
    $differences = Compare-Object $expected $printed -SyncWindow 0
    if ($differences) { $differences | Out-String; throw "Clay prints something else than node ($Mode $Options)" }
    "Same $($printed.Count) lines with -o:$Mode $Options $Checks"
}
$bindings = {
    param($Root, $Odin)
    $ErrorActionPreference = 'Stop'
    Set-Location $Root
    & .\odin-clay.exe build test\bindings "-odin:$Odin"
    if ($LASTEXITCODE) { throw 'The test of the bindings cannot be built' }
    Set-Location test\bindings
    $printed = & cmd /c 'clay run --headless --frames 20 2>&1' | Where-Object { $_ -match '(ok|WRONG)$' }
    $wrong = @($printed | Where-Object { $_ -match 'WRONG$' })
    if ($wrong -or $LASTEXITCODE) { $wrong; throw 'The bindings change values' }
    if (@($printed)[-1] -ne 'end ok') { throw "The bindings stopped after: $(@($printed)[-1])" }
    "$(@($printed).Count) values came back from Clay as they should"
}
$network = {
    param($Root, $Odin)
    $ErrorActionPreference = 'Stop'
    Set-Location $Root
    foreach ($one in @(), @('-source:game/client', '-output:odin/client', '-megabytes:2')) {
        & .\odin-clay.exe build test\network "-odin:$Odin" @one
        if ($LASTEXITCODE) { throw 'The test of the messages cannot be built' }
    }
    Set-Location test\network
    $printed = & cmd /c 'clay test src/server/main.server.ts --client-script src/client/play.ts --client-script src/client/play.ts --size 64x64 --timeout 30 2>&1'
    if ($LASTEXITCODE) { $printed; throw 'Server and clients do not understand each other' }
    @($printed) -match 'heard'
}
$example = {
    param($Root, $Odin)
    $ErrorActionPreference = 'Stop'
    Set-Location $Root
    & .\odin-clay.exe build examples\cube "-odin:$Odin"
    if ($LASTEXITCODE) { throw 'The example cannot be built' }
    Set-Location examples\cube
    & clay test play.test.ts --size 640x360 --timeout 25
    if ($LASTEXITCODE) { throw 'The example does not do what it should' }
}
# Odin itself refuses only circles.
$sideways = Get-ChildItem tool -Recurse -Filter *.odin | Select-String '^\s*(foreign\s+)?import\b.*"\.\./', '#load\w*\("\.\./'
if ($sideways) { $sideways | Out-String; throw 'A package of the program may use only what is below it' }
'Every package uses only those below it'
# The compiler uses other instructions when it does not optimise, and then core:hash reads numbers at odd addresses.
function Find-Words([string[]]$Ask, [string]$Expected) {
    $said = (& .\odin-clay.exe @Ask) -join "`n"
    if (-not $said.Contains($Expected)) { throw "odin-clay $Ask does not say: $Expected" }
}
Find-Words 'show', 'InstancedMesh.setMatrixAt' 'instanced_mesh_set_matrix_at :: proc (self: InstancedMesh, index: i32, value: Mat4)'
Find-Words 'show', 'mesh_standard_material_new' 'roughness: Maybe(f32)'
Find-Words 'show', 'Mesh' 'and all of Object3D'
Find-Words 'find', 'network', 'show' '[only on a server]'
Find-Words 'find', 'remote', 'event' 'each has a type of its own'
'The program finds what is asked for'
# What cannot be read costs only itself, and rules.txt changes the rest without a new program.
$lab = 'build\strange'
New-Item -ItemType Directory -Force $lab | Out-Null
Set-Content "$lab\refused.txt" ''
& .\odin-clay.exe bind test\strange\types $lab "$lab\refused.txt" test\strange\rules.txt | Out-Null
if ($LASTEXITCODE) { throw 'Strange declarations stop the program' }
$made = Get-Content "$lab\api.odin", "$lab\missing.txt" -Raw
foreach ($expected in 'lamp_new ::', 'lamp_brightness ::', 'lamp_turn ::', 'lamp_shine :: #force_inline proc "contextless" (self: Lamp, level: f32)', 'how_many: i32',
    'Shape :: union {', 'ShapeRound,', 'ShapeFlat,', 'offset_of(ShapeRound, radius) == 0', 'draw :: #force_inline proc "contextless" (shape: ^Shape)',
    'before ::', 'after ::', 'swapped ::', 'count_all ::', 'lamp_rotate :: lamp_turn', 'lamp_glow: cannot be read', 'lamp_fade: cannot be read', 'lamp_signal: ', 'odd: cannot be read', 'Broken: cannot be read',
    'no_more: rules.txt calls it not_there now') {
    if (-not ($made -join '').Contains($expected)) { throw "Of strange declarations this is missing: $expected" }
}
'Strange declarations cost only themselves'
$jobs = @(
    Start-Job $translated -ArgumentList $PSScriptRoot, $Odin, 'test_speed', 'speed', @(), @()
    Start-Job $translated -ArgumentList $PSScriptRoot, $Odin, 'test_unchecked', 'speed', @(), @('-no-bounds-check', '-no-type-assert') # as "odin-clay build" does
    Start-Job $translated -ArgumentList $PSScriptRoot, $Odin, 'test_unaligned', 'speed', @('-unaligned'), @()
    Start-Job $translated -ArgumentList $PSScriptRoot, $Odin, 'test_none', 'none', @('-unaligned'), @()
    Start-Job $bindings -ArgumentList $PSScriptRoot, $Odin
    Start-Job $network -ArgumentList $PSScriptRoot, $Odin
    Start-Job $example -ArgumentList $PSScriptRoot, $Odin
)
$failed = 0
foreach ($job in $jobs) {
    try { Receive-Job $job -Wait } catch { Write-Host $_; $failed++ }
    Remove-Job $job -Force
}
if ($failed) { throw "$failed of $($jobs.Count) tests failed" }
'All tests passed'
