# Build native/gn_core.dll (x64 Release) via MSVC from Visual Studio BuildTools.
# Run: powershell -ExecutionPolicy Bypass -File native/build.ps1
$ErrorActionPreference = 'Stop'

$vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) { throw 'vswhere.exe not found - install Visual Studio Build Tools' }

$vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vsPath) { throw 'VC Tools component (VC.Tools.x86.x64) is not installed' }

$vcvars = Join-Path $vsPath 'VC\Auxiliary\Build\vcvars64.bat'
if (-not (Test-Path $vcvars)) { throw "vcvars64.bat not found: $vcvars" }

$src = Join-Path $PSScriptRoot 'gn_core.cpp'
$out = Join-Path $PSScriptRoot 'gn_core.dll'
$obj = Join-Path $env:TEMP 'gn_core.obj'

# cl lives inside the vcvars environment: invoke cmd /c with the && chain.
$cmd = "`"$vcvars`" >nul && cl /nologo /O2 /MT /LD `"$src`" /Fe:`"$out`" /Fo:`"$obj`" /link /NOLOGO"
cmd /c $cmd
if ($LASTEXITCODE -ne 0) { throw "cl exited with code $LASTEXITCODE" }

Remove-Item $obj, (Join-Path $PSScriptRoot 'gn_core.lib') -ErrorAction SilentlyContinue
Write-Host "OK: $out ($((Get-Item $out).Length) bytes)"
