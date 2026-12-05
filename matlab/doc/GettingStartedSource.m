%% Getting started with optuna-matlab
% This unofficial MATLAB and Simulink port builds on Optuna by Preferred
% Networks, Inc. and the Optuna community. Cite Akiba et al., KDD 2019
% (doi:10.1145/3292500.3330701).
%
% Install the add-on in MATLAB R2026a or later on Windows x64, Linux x64,
% or MATLAB Online. Run all sections to check the installation and explore
% several study workflows.
status = optuna.nativeStatus();
assert(status.gateway == "optuna_mex");
disp("CPU MEX ready")

%% Tune a conditional search space
% Suggest parameters inside the objective. The second variable exists only
% when the categorical choice is "quadratic".
study = optuna.create_study(direction="minimize", sampler=optuna.TPESampler(Seed=42));
study.optimize(@conditionalLoss,16);
best = study.bestSolution();
fprintf("Best TPE objective: %.6f\n",best.value);
history = study.trials_dataframe();
figure(Theme="light",Color="white",Position=[100 100 900 360]);
ax = axes;
ax.FontName = "Arial";
plot(history.number,cummin(history.value),"-o",LineWidth=1.6,Color="#136D82");
xlabel("Trial"); ylabel("Best objective"); title("TPE optimization history"); grid on

%% Swap samplers for a fixed continuous space
% CMA-ES operates on a fixed set of continuous variables.
cma = optuna.create_study(sampler=optuna.CmaEsSampler(Seed=42));
cma.optimize(@continuousLoss,16);
cmaBest = cma.bestSolution();
fprintf("Best CMA-ES objective: %.6f\n",cmaBest.value);

%% Fit a native Gaussian process
% GP uses a Matérn-5/2 kernel with automatic relevance determination (ARD).
% The default backend fits the model and suggests parameters without Python.
gp = optuna.create_study(sampler=optuna.GPSampler(Seed=42,NStartupTrials=4));
gp.optimize(@continuousLoss,8);
gpBest = gp.bestSolution();
assert(isfinite(gpBest.value));
fprintf("Best native GP objective: %.6f\n",gpBest.value);

%% Explore two competing objectives
pareto = optuna.create_study(directions=["minimize","minimize"], ...
    sampler=optuna.NSGAIISampler(Seed=7,PopulationSize=8));
pareto.optimize(@twoObjectives,24);
front = pareto.best_trials();
values = reshape([front.Values],2,[]).';
figure(Theme="light",Color="white",Position=[100 100 700 360]);
ax = axes;
ax.FontName = "Arial";
scatter(values(:,1),values(:,2),40,"filled",MarkerFaceColor="#136D82");
xlabel("First objective"); ylabel("Second objective"); title("NSGA-II Pareto front"); grid on

%% Prune and resume a study
% Report an intermediate value to the pruner. A pruned trial remains in the
% history. Reload the HDF5 file to continue the same study.
studyFolder = string(tempname);
mkdir(studyFolder);
studyCleanup = onCleanup(@()rmdir(studyFolder,"s"));
studyPath = fullfile(studyFolder,"intro.h5");
stored = optuna.create_study(storage=studyPath, ...
    sampler=optuna.RandomSampler(7),pruner=optuna.ThresholdPruner(Upper=1));
stored.optimize(@prunableLoss,4);
resumed = optuna.load_study(storage=studyPath, ...
    sampler=optuna.RandomSampler(7),pruner=optuna.ThresholdPruner(Upper=1));
resumed.optimize(@prunableLoss,2);
resumedHistory = resumed.trials_dataframe();
assert(height(resumedHistory)==6);
disp(groupcounts(resumedHistory,"state"))
clear studyCleanup

%% Run the Simulink study block
% With Simulink installed, generate the quadratic teaching model, run the
% masked Optuna Study block and inspect its saved history. See the
% <https://github.com/ksugahar/optuna-matlab/blob/main/OPTUNA_SIMULINK_LAB.md teaching lab>.
if ~isempty(ver("simulink"))
    addonRoot = fileparts(fileparts(which("optuna.nativeStatus")));
    exampleFolder = fullfile(addonRoot,"examples");
    originalPath = path;
    addpath(exampleFolder);
    pathCleanup = onCleanup(@()path(originalPath));
    fprintf("Simulink completed %d trials.\n",optuna_tune_simulink());
    clear pathCleanup
else
    disp("Install Simulink to run the block example.")
end

%% See the Simulink study results
% Seeded TPE example run with seed 20260829 and 12 trials.
%
% <<simulink-block-results.png>>

%% Python-backed features
% Native Random, TPE, CMA-ES, NSGA-II/III, GP, Sobol and Halton QMC, pruners,
% parameter importance, and terminator evaluators run without Python. Storage bridges, upstream
% visualization and the optional upstream-python GP backend use Python 3.12
% with pinned Optuna.

function value = conditionalLoss(trial)
method = trial.suggest_categorical("method",["linear","quadratic"]);
x = trial.suggest_float("x",-3,3);
value = (x-1)^2;
if string(method) == "quadratic"
    y = trial.suggest_float("y",-2,2);
    value = value + (y+0.5)^2;
end
end

function value = continuousLoss(trial)
x = trial.suggest_float("x",-3,3);
y = trial.suggest_float("y",-3,3);
value = (x-1)^2 + (y+0.5)^2;
end

function values = twoObjectives(trial)
x = trial.suggest_float("x",-1,3);
values = [x^2,(x-2)^2];
end

function value = prunableLoss(trial)
x = trial.suggest_float("x",0,2);
trial.report(x,0);
if trial.should_prune()
    throw(optuna.TrialPruned());
end
value = x^2;
end
