# Builds odin-clay.exe from tool\, bind\ and translate\ if it is older than them.
param([string]$Odin = $(if (Test-Path 'C:\tools\odin\dist\odin.exe') { 'C:\tools\odin\dist\odin.exe' } else { 'odin' }))
$ErrorActionPreference = 'Stop'
$program = Join-Path $PSScriptRoot 'odin-clay.exe'
$newest = ('tool', 'bind', 'translate' | ForEach-Object { Get-ChildItem (Join-Path $PSScriptRoot $_) } | Measure-Object LastWriteTime -Maximum).Maximum
if ((Test-Path $program) -and (Get-Item $program).LastWriteTime -ge $newest) { return }
# Odin finds MSVC through the Visual Studio Installer. Where that registration is missing, the developer environment supplies the same paths.
if (-not $env:VCToolsInstallDir) {
    $vcvars = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
    if (Test-Path $vcvars) { cmd /c "`"$vcvars`" >nul 2>nul && set" | ForEach-Object { if ($_ -match '^([^=]+)=(.*)$') { Set-Item "env:$($Matches[1])" $Matches[2] } } }
}
& $Odin build (Join-Path $PSScriptRoot 'tool') "-out:$program" -o:speed -vet -strict-style
if ($LASTEXITCODE) { throw 'odin-clay.exe does not compile' }
