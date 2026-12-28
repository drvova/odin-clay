# Odin finds MSVC through the Visual Studio Installer. Where that registration is missing, the developer environment supplies the same paths.
if (-not $env:VCToolsInstallDir) {
    $vcvars = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
    if (Test-Path $vcvars) { cmd /c "`"$vcvars`" >nul 2>nul && set" | ForEach-Object { if ($_ -match '^([^=]+)=(.*)$') { Set-Item "env:$($Matches[1])" $Matches[2] } } }
}
