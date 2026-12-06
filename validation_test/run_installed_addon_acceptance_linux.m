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
pythonBefore = pyenv;
assert(string(pythonBefore.Status)=="NotLoaded");
gpSingle = optuna.Study(Sampler=optuna.GPSampler(Seed=17,NStartupTrials=3, ...
    CandidateCount=32,LocalSearchCount=2,Backend="matlab-native"),AutoSave=false);
singleTrials = gpSingle.optimize(@(trial)trial.suggest_float("x",-1,1)^2,6);
gpMulti = optuna.Study(Sampler=optuna.GPSampler(Seed=17,NStartupTrials=3, ...
    CandidateCount=32,LocalSearchCount=2,MonteCarloSamples=16, ...
    Backend="matlab-native"),Directions=["minimize","minimize"],AutoSave=false);
multiTrials = gpMulti.optimize(@gpPair,6);
assert(height(singleTrials)==6 && height(multiTrials)==6);
qmcTrials = struct(sobol=0,halton=0);
for type = ["sobol","halton"]
    qmc = optuna.Study(Sampler=optuna.QMCSampler( ...
        QMCType=type,Scramble=true,Seed=47),AutoSave=false);
    trials = qmc.optimize(@(trial) sum(gpPair(trial)),6);
    assert(height(trials)==6 && all(trials.State=="COMPLETE") && isfinite(qmc.bestValue()));
    qmcTrials.(type) = height(trials);
    delete(qmc);
end
clear qmc trials
importanceStudy = optuna.Study(Sampler=optuna.RandomSampler(19),AutoSave=false);
importanceStudy.optimize(@(trial) sum(gpPair(trial)),12);
for method = ["ped_anova","mdi","fanova"]
    scores = optuna.get_param_importances(importanceStudy,evaluator=method,n_trees=8);
    assert(height(scores)==1 && scores.Importance==1);
end
delete(importanceStudy);
terminatorStudy = optuna.Study(Sampler=optuna.RandomSampler(23),AutoSave=false);
terminator = optuna.Terminator(ImprovementEvaluator=optuna.RegretBoundEvaluator( ...
    min_n_trials=3,seed=23),ErrorEvaluator=optuna.StaticErrorEvaluator(10),MinNTrials=3);
callback = optuna.TerminatorCallback(terminator);
terminatorTrials = terminatorStudy.optimize(@(trial)trial.suggest_float("x",-1,1)^2, ...
    6,Callbacks=callback.callback());
assert(height(terminatorTrials)==3);
emmr = optuna.EMMREvaluator(seed=23);
assert(isfinite(emmr.evaluate(terminatorStudy.get_trials(),"minimize")));
delete(terminatorStudy);
previousVisibility=get(groot,"DefaultFigureVisible");
visibility=onCleanup(@() set(groot,"DefaultFigureVisible",previousVisibility));
set(groot,"DefaultFigureVisible","off");
plotRows=struct("state",{},"x",{},"group",{},"value",{},"benefit",{}, ...
    "constraint",{},"steps",{},"start",{},"end_time",{});
xValues=[.1,1,10];
groups=["z","a"];
for i=1:12
    x=xValues(mod(i-1,3)+1);
    group=groups(mod(floor((i-1)/3),2)+1);
    score=(log10(x)-1)^2+double(group=="a")+1;
    start=datetime(2025,1,2,3,4,5)+seconds(5*i);
    finish=start+seconds(2);
    plotRows(end+1)=struct(state="COMPLETE",x=x,group=group,value=score, ...
        benefit=mod(i,4)+1,constraint=-1,steps=[score+.5,score], ...
        start=string(start,"yyyy-MM-dd'T'HH:mm:ss"),end_time=string(finish,"yyyy-MM-dd'T'HH:mm:ss"));
end
plotFigures=struct2cell(visualization_fixture(plotRows));
assert(numel(plotFigures)==12 && all(cellfun(@(f)isa(f,"matlab.ui.Figure"),plotFigures)));
close([plotFigures{:}]);
clear visibility
pythonAfter = pyenv;
assert(string(pythonAfter.Status)=="NotLoaded" && ...
    isequal(pythonBefore.Executable,pythonAfter.Executable));
delete(gpSingle);
delete(gpMulti);
clear gpSingle singleTrials gpMulti multiTrials
clear study trials
clear optuna_mex
clear uninstall
assert(isempty(which('optuna_mex')), 'The Linux MEX remained on the MATLAB path.');
after = matlab.addons.installedAddons;
assert(~any(string(after.Identifier) == id), 'The add-on is still installed.');
receipt = struct(source_sha=string(build.source_sha), matlab=string(version), ...
    mltbx_sha256=string(getenv('EXPECTED_MLTBX_SHA256')), mex_sha256=string(build.mex_sha256), ...
    trials=4, gp_single_trials=6, gp_multi_trials=6, qmc_trials=qmcTrials, importance_evaluators=3, python_loaded=false, ...
    terminator_trials=height(terminatorTrials), visualization_plots=numel(plotFigures), oracle_tests=numel(results), uninstalled=true);
writelines(string(jsonencode(receipt, PrettyPrint=true)), evidence);
end

function restoreFolder(setting, root)
clearTemporaryValue(setting);
if isfolder(root), rmdir(root, 's'); end
end

function values=gpPair(trial)
x=trial.suggest_float("x",-1,1);
values=[x^2,(x-0.5)^2];
end
