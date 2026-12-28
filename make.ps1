# Builds odin-clay.exe from tool\ if it is older than that.
param([string]$Odin = $(if (Test-Path 'C:\tools\odin\dist\odin.exe') { 'C:\tools\odin\dist\odin.exe' } else { 'odin' }))
$ErrorActionPreference = 'Stop'
$program = Join-Path $PSScriptRoot 'odin-clay.exe'
$newest = (Get-ChildItem (Join-Path $PSScriptRoot 'tool') -Recurse -File | Measure-Object LastWriteTime -Maximum).Maximum
if ((Test-Path $program) -and (Get-Item $program).LastWriteTime -ge $newest) { return }
. (Join-Path $PSScriptRoot 'msvc.ps1')
& $Odin build (Join-Path $PSScriptRoot 'tool') "-out:$program" -o:speed -vet -strict-style
if ($LASTEXITCODE) { throw 'odin-clay.exe does not compile' }
