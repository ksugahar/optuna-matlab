# The build job owns compilation and packaging. This job accepts only its exact .mltbx.
$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path
$addons = @(Get-ChildItem -LiteralPath 'dist/optuna-matlab-mltbx' -Filter '*.mltbx' -File)
if ($addons.Count -ne 1 -or $env:EXPECTED_MLTBX_SHA256 -notmatch '^[0-9a-f]{64}$') {
    throw 'Expected one .mltbx and its build-job SHA-256.'
}
$addon = $addons[0].FullName
$sha256 = (Get-FileHash -LiteralPath $addon -Algorithm SHA256).Hash.ToLowerInvariant()
if ($sha256 -cne $env:EXPECTED_MLTBX_SHA256) { throw 'The .mltbx differs from the build-job SHA-256.' }

if ($env:MATLAB_PREFDIR) { throw 'Start without MATLAB_PREFDIR; this runner owns the MATLAB profile choice.' }
$identifierSource = Get-Content -Raw -LiteralPath 'matlab/+optuna/+internal/addonIdentifier.m'
if ($identifierSource -notmatch 'value = "([0-9a-f-]{36})";') { throw 'Cannot read the add-on identifier.' }
$identifier = $Matches[1]

$out = Join-Path $root 'build-optuna-addon-evidence'
$account = Join-Path $root 'build-optuna-addon-account'
$prefs = Join-Path $root 'build-optuna-addon-prefs'
# Fresh job-owned folders; New-Item refuses an existing one.
foreach ($folder in @($out, $account, $prefs)) { New-Item -ItemType Directory -Path $folder | Out-Null }
$rootMatlab = $root.Replace("'", "''")
$addonMatlab = $addon.Replace("'", "''")
$outMatlab = $out.Replace("'", "''")

# The runner account may hold a deployed optuna-matlab add-on. Its registry and
# files are recorded in the account's own profile before and after, and must be
# identical; the snapshots stay out of the uploaded evidence.
function Save-AccountSnapshot([string]$name) {
    $file = (Join-Path $account $name).Replace("'", "''")
    & matlab -batch "addpath('$rootMatlab/tests/matlab'); addon_account_snapshot('$file', '$identifier');"
    if ($LASTEXITCODE -ne 0) { throw "The account snapshot $name failed (exit $LASTEXITCODE)." }
}
Save-AccountSnapshot 'before.json'

# Every acceptance session runs in the job-owned MATLAB preferences folder, so the
# account's add-on registry is neither visible to nor written by the run. The
# same-identifier refusal applies unchanged inside that profile. The account is
# compared afterwards on success and on failure.
function Invoke-Matlab([string]$command, [string]$what) {
    & matlab -batch $command
    if ($LASTEXITCODE -ne 0) { throw "$what failed (exit $LASTEXITCODE)." }
}
$env:MATLAB_PREFDIR = $prefs
try {
    # Gate self-tests first, each in its own session: the HDF5 storage inventory gate
    # (pure logic), then refusal and cleanup (installs only in temporary add-on folders).
    Invoke-Matlab "r = runtests('$rootMatlab/tests/matlab/test_installed_hdf5_gate.m'); assert(numel(r) == 5 && all([r.Passed]), 'Installed HDF5 storage gate self-test failed.');" 'The HDF5 gate self-test'
    $env:RADIA_OPTUNA_MLTBX = $addon
    $env:RADIA_OPTUNA_SOURCE_SHA = $env:GITHUB_SHA
    Invoke-Matlab "r = runtests('$rootMatlab/tests/matlab/test_installed_addon_guard.m'); assert(numel(r) == 8 && all([r.Passed]), 'Add-on acceptance guard self-test failed.');" 'The guard self-test'
    Invoke-Matlab "addpath('$rootMatlab/tests/matlab'); run_installed_addon_acceptance('$rootMatlab','$addonMatlab','$env:GITHUB_SHA','$outMatlab', IsolatedProfile=true);" 'The add-on acceptance'
} finally {
    Remove-Item Env:MATLAB_PREFDIR
    Save-AccountSnapshot 'after.json'
    $before = Get-Content -Raw -LiteralPath (Join-Path $account 'before.json')
    $after = Get-Content -Raw -LiteralPath (Join-Path $account 'after.json')
    if ($before -cne $after) { throw 'The runner account add-on registry or a deployed optuna-matlab tree changed.' }
}
$snapshot = $before | ConvertFrom-Json
if ([System.IO.Path]::GetFullPath($snapshot.prefdir).TrimEnd([char]92) -ieq [System.IO.Path]::GetFullPath($prefs).TrimEnd([char]92)) {
    throw 'The account snapshot ran in the job-owned profile.'
}
$summary = [ordered]@{
    schema = 'radia.optuna.addon-account-unchanged.v1'
    account_unchanged = $true
    account_addon_rows = @($snapshot.addons).Count
    account_radia_optuna_registered = [bool]$snapshot.radia_optuna_registered
    account_radia_optuna_trees = @($snapshot.trees).Count
}
$summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $out 'account-unchanged.json') -Encoding utf8NoBOM
Remove-Item -LiteralPath $prefs -Recurse -Force
