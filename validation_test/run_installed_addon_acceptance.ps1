param([Parameter(Mandatory)][ValidateSet('Prepare', 'Compare')][string]$Phase)

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path
$out = Join-Path $root 'build-optuna-addon-evidence'
$account = Join-Path $root 'build-optuna-addon-account'
$accountPrefs = Join-Path $account 'preferences'
$prefs = Join-Path $root 'build-optuna-addon-prefs'

if ($Phase -eq 'Prepare') {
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

    foreach ($folder in @($out, $account, $prefs)) { New-Item -ItemType Directory -Path $folder | Out-Null }
    # The two snapshot sessions share an explicit profile on the ephemeral runner.
    New-Item -ItemType Directory -Path $accountPrefs | Out-Null
    @(
        "OPTUNA_MLTBX=$addon"
        "OPTUNA_SOURCE_SHA=$env:GITHUB_SHA"
        "OPTUNA_ADDON_IDENTIFIER=$identifier"
        "OPTUNA_ADDON_PREFS=$prefs"
        "OPTUNA_ACCOUNT_PREFS=$accountPrefs"
    ) | Out-File -FilePath $env:GITHUB_ENV -Encoding utf8 -Append
    return
}

$before = Get-Content -Raw -LiteralPath (Join-Path $account 'before.json')
$after = Get-Content -Raw -LiteralPath (Join-Path $account 'after.json')
$snapshot = $before | ConvertFrom-Json
$expected = [System.IO.Path]::GetFullPath($accountPrefs)
if ([System.IO.Path]::GetFullPath($snapshot.prefdir).TrimEnd([char]92) -ine $expected) {
    throw 'The baseline snapshot did not run in the job-owned account profile.'
}
if ($before -cne $after) {
    $final = $after | ConvertFrom-Json
    $changed = foreach ($key in $snapshot.PSObject.Properties.Name) {
        if ((ConvertTo-Json -InputObject $snapshot.$key -Depth 20 -Compress) -cne
            (ConvertTo-Json -InputObject $final.$key -Depth 20 -Compress)) { $key }
    }
    if ($changed -contains 'addons') {
        $delta = Compare-Object -ReferenceObject @('Registry'; $snapshot.addons) -DifferenceObject @('Registry'; $final.addons) -CaseSensitive
        $delta | Format-Table -AutoSize | Out-String | Write-Host
    }
    throw "The runner account snapshot changed. Differing fields: $($changed -join ', ')."
}
$summary = [ordered]@{
    schema = 'optuna.addon-account-unchanged.v1'
    account_unchanged = $true
    account_addon_rows = @($snapshot.addons).Count
    account_optuna_registered = [bool]$snapshot.optuna_registered
    account_optuna_trees = @($snapshot.trees).Count
}
$summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $out 'account-unchanged.json') -Encoding utf8NoBOM
