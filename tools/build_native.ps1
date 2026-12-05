param(
    [Parameter(Mandatory)][string]$Python,
    [Parameter(Mandatory)][string]$MatlabRoot,
    [Parameter(Mandatory)][string]$BuildDirectory
)
$ErrorActionPreference='Stop'
$vswhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs=(& $vswhere -products * -version '[17.0,18.0)' -latest -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
if(!$vs -or $vs -match '["&|<>\r\n]'){throw 'Invalid Visual Studio 2022 location'}
$vcvars=Join-Path $vs 'VC/Auxiliary/Build/vcvarsall.bat'
# Only this isolated build process and its children receive the compiler env.
$lines=& $env:ComSpec /d /s /c "`"$vcvars`" x64 -vcvars_ver=14.44 >nul && set"
if($LASTEXITCODE -ne 0){throw 'Cannot initialize the approved host toolchain'}
foreach($line in $lines){if($line -match '^([^=]+)=(.*)$'){[Environment]::SetEnvironmentVariable($matches[1],$matches[2],'Process')}}
$cl=Join-Path $env:VCToolsInstallDir 'bin/HostX64/x64/cl.exe'
if (!(Test-Path -LiteralPath $cl) -or (Get-Item -LiteralPath $cl).VersionInfo.FileVersion -notmatch '^19\.44\.') {
    throw "MSVC 19.44 x64 missing: $cl"
}
Write-Output "Compiler: $cl ($((Get-Item -LiteralPath $cl).VersionInfo.FileVersion))"
$builder=Join-Path $PSScriptRoot 'build_native.py'
& $Python $builder --matlab-root $MatlabRoot --host-compiler $cl --build-dir $BuildDirectory
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
