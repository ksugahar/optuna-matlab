function tests = test_optuna_review_numerics
tests = functiontests(localfunctions);
end

function testGPPendingUsesRelativeAndSkipsIncomplete(testCase)
sampler = optuna.GPSampler(Seed=7,NStartupTrials=1,CandidateCount=16,LocalSearchCount=0);
study = optuna.Study(Sampler=sampler,AutoSave=false);
incomplete = study.ask();
incomplete.suggest_float("x",0,1);
startup = study.ask();
startup.suggest_float("x",0,1);
startup.suggest_float("y",0,1);
study.tell(startup,1);
first = study.ask();
first.suggest_float("x",0,1);
verifyTrue(testCase,isfield(first.relative_params,"y"));
second = study.ask();
verifyTrue(testCase,isfield(second.relative_params,"y"));
verifyEqual(testCase,study.TrialTable.State,["RUNNING";"COMPLETE";"RUNNING";"RUNNING"]);
end

function testFailedAskDoesNotLeaveRunningTrial(testCase)
study = optuna.Study(AutoSave=false,ProgressFcn=@rejectProgress);
study.enqueue_trial(struct("x",0.5));
verifyError(testCase,@()study.ask(),"fixture:Progress");
verifyEqual(testCase,study.TrialTable.State,"FAIL");
verifyEqual(testCase,study.TrialTable.TrialNumber,0);
end

function rejectProgress(varargin)
error("fixture:Progress","Fixture fails while reporting trial start.");
end

function testWideDiscreteBrentKeepsBracketedPeak(testCase)
grid = @(i)(i-1)/16;
values = [0 1 2 3 4 5 4 3 2 1 0 2 4 6 8 6 4];
evaluate = @(coordinate)values(round(coordinate*16)+1);
[choice,score] = optuna.internal.gpDiscreteLineSearch(evaluate,grid,17,4/16,4);
verifyEqual(testCase,[choice,score],[5/16,5]);
end

function testMultiObjectivePEDANOVAUsesParetoRanks(testCase)
study = optuna.Study(Directions=["minimize","minimize"],AutoSave=false);
outcomes = [0 2; 0 1; 1 0; 2 2];
for row = 1:size(outcomes,1)
    study.enqueue_trial(struct("x",double(row==1 || row==4)));
    trial = study.ask();
    trial.suggest_int("x",0,1);
    study.tell(trial,outcomes(row,:));
end
joint = optuna.get_param_importances(study,target_quantile=0.5,normalize=false);
selected = optuna.get_param_importances(study,target_quantile=0.5,normalize=false, ...
    target=@(trial)double(ismember(trial.Number,[0,3])));
scalar = optuna.get_param_importances(study,target_quantile=0.5,normalize=false,objective_index=1);
verifyEqual(testCase,joint,selected);
verifyGreaterThan(testCase,joint.Importance,scalar.Importance);
verifyEqual(testCase,optuna.getParamImportances(study,TargetQuantile=0.5,Normalize=false),joint);
end

function testUnscrambledSobolRejectsCrossingUint32Limit(testCase)
sampler = optuna.QMCSampler(QMCType="sobol",Seed=0);
verifySize(testCase,sampler.unitPoints(1,1,StartIndex=2^32-1),[1 1]);
verifyError(testCase,@()sampler.unitPoints(1,2,StartIndex=2^32-1),"optuna:QMCIndex");
end

function testUnscrambledResumePreservesIndependentState(testCase)
folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
path = fullfile(string(folder.Folder),"sobol.h5");
study = optuna.Study(StoragePath=path,AutoSave=false,Sampler= ...
    optuna.QMCSampler(Seed=41,WarnIndependentSampling=false));
trial = study.ask();
trial.suggest_float("x",0,1);
study.tell(trial,0);
study.save();
control = resumePoint(path,41);
verifyEqual(testCase,resumePoint(path,42),control);
verifyEqual(testCase,resumePoint(path,[]),control);
end

function point = resumePoint(path,seed)
study = optuna.load_study(storage=path,AutoSave=false,Sampler= ...
    optuna.QMCSampler(Seed=seed,WarnIndependentSampling=false));
trial = study.ask();
point = [trial.suggest_float("x",0,1),trial.suggest_float("late",0,1)];
end

function testFailedGPFitUsesUnitObservationNoise(testCase)
x = [0;1];
y = [1;-1];
fit = @()optuna.internal.GaussianProcess.fit(x,y,false,true,[],@failedOptimizer);
terminator = @()optuna.internal.TerminatorGP.fit(x,y,false,true,[],@failedOptimizer);
verifyWarning(testCase,fit,"optuna:GPFitFailed");
verifyWarning(testCase,terminator,"optuna:GPFitFailed");
for model = {fit(),terminator()}
    factor = model{1}.factor;
    verifyEqual(testCase,diag(factor*factor'),[2;2],"AbsTol",4*eps(2));
end
end

function [theta,success] = failedOptimizer(~,theta,varargin)
success = false;
end

function testHaltonMEXValidatesBaseBeforeAllocating(testCase)
ids = zeros(0,1,"uint32");
seed = uint32(0);
verifySize(testCase,optuna_mex('optuna.sobol.points',uint32([2;3]),ids,seed),[0 2]);
% The old code attempts a 4 MiB temporary here. Never try uint32 max.
verifyError(testCase,@()haltonPoints(uint32(2^20+1),ids,seed), ...
    "optuna:mex:Exception");
end

function output = haltonPoints(base,ids,seed)
output = optuna_mex('optuna.sobol.points',base,ids,seed);
end

function testDuplicateHypervolumeFront(testCase)
study=optuna.Study(Directions=["minimize","minimize"],AutoSave=false);
points=[2 1;2 1;1 2;1 2];
for i=1:4
    study.enqueue_trial(struct("x",double(i==4)));
    trial=study.ask();
    trial.suggest_float("x",0,1);
    study.tell(trial,points(i,:));
end
result=optuna.get_param_importances(study,target_quantile=0.75,normalize=false);
expected=optuna.get_param_importances(study,target_quantile=0.75,normalize=false, ...
    target=@(trial)double(trial.Number==3));
verifyEqual(testCase,result,expected);
end

function testGPPendingProposalCheckpoint(testCase)
folder=testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
path=fullfile(folder.Folder,"gp.h5");
sampler=@() optuna.GPSampler(Seed=7,NStartupTrials=1,CandidateCount=16,LocalSearchCount=0);
study=optuna.Study(StoragePath=path,Sampler=sampler(),AutoSave=false);
trial=study.ask();
trial.suggest_float("x",0,1);
trial.suggest_float("y",0,1);
study.tell(trial,1);
pending=study.ask();
pending.suggest_float("x",0,1);
study.save();
restored=optuna.load_study(storage=path,sampler=sampler(),AutoSave=false);
verifyEqual(testCase,restored.pendingRelativeProposal(pending.Number), ...
    study.pendingRelativeProposal(pending.Number));
live=study.ask();
resumed=restored.ask();
verifyEqual(testCase,resumed.relative_params,live.relative_params);
end
