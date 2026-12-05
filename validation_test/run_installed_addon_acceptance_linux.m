function run_installed_addon_acceptance_linux(repoRoot, toolbox, evidence)
% Install into a temporary scope and exercise the installed Linux MEX.
arguments
    repoRoot (1,1) string
    toolbox (1,1) string
    evidence (1,1) string
end
assert(strcmp(mexext, 'mexa64') && isempty(which('optuna_mex')));
folderSetting = settings().matlab.addons.InstallationFolder;
assert(~hasTemporaryValue(folderSetting));
root = string(tempname);
mkdir(root);
cleanup = onCleanup(@()restoreFolder(folderSetting, root));
folderSetting.TemporaryValue = char(root);

before = matlab.addons.installedAddons;
info = matlab.addons.install(toolbox);
id = string(info.Identifier);
assert(isscalar(id) && ~any(string(before.Identifier) == id));
uninstall = onCleanup(@()matlab.addons.uninstall(id));

mex = string(which('optuna_mex'));
assert(startsWith(mex, root + filesep) && endsWith(mex, filesep + "optuna_mex.mexa64"), ...
    'The Linux MEX did not resolve inside the installed add-on.');
build = jsondecode(fileread(fullfile(fileparts(mex), 'optuna_native_build_linux.json')));
assert(string(build.source_sha) == string(getenv('GITHUB_SHA')));
study = optuna.Study(Sampler=optuna.RandomSampler(1),AutoSave=false);
trials = study.optimize(@(trial) trial.suggestFloat("x", -1, 1)^2, 4);
assert(height(trials) == 4 && isfinite(study.bestValue()));
results = runtests(fullfile(repoRoot, 'tests', 'matlab', 'test_optuna_native_cpu.m'), ...
    'Name', '*testDensityMatchesUpstream');
assert(isscalar(results));
assertSuccess(results);
assert(~any([results.Incomplete]));
clear study trials
clear optuna_mex
clear uninstall
assert(isempty(which('optuna_mex')), 'The Linux MEX remained on the MATLAB path.');
after = matlab.addons.installedAddons;
assert(~any(string(after.Identifier) == id), 'The add-on is still installed.');
receipt = struct(source_sha=string(build.source_sha), matlab=string(version), ...
    mltbx_sha256=string(getenv('EXPECTED_MLTBX_SHA256')), mex_sha256=string(build.mex_sha256), ...
    trials=4, oracle_tests=numel(results), uninstalled=true);
writelines(string(jsonencode(receipt, PrettyPrint=true)), evidence);
end

function restoreFolder(setting, root)
clearTemporaryValue(setting);
if isfolder(root), rmdir(root, 's'); end
end
