function tests=test_optuna_simulink_block
tests=functiontests(localfunctions);
end
function setupOnce(testCase)
root=fileparts(fileparts(fileparts(mfilename("fullpath"))));
paths=[string(fullfile(root,'matlab')),string(fullfile(root,"tests","matlab","fixtures"))];
entries=string(strsplit(path,pathsep));
removePaths=false(size(paths));
for index=1:numel(paths)
    removePaths(index)=~any(strcmpi(entries,paths(index)));
    if removePaths(index),addpath(paths(index));end
end
testCase.TestData.Paths=paths; testCase.TestData.RemovePaths=removePaths;
end
function teardownOnce(testCase)
for index=1:numel(testCase.TestData.Paths)
    if testCase.TestData.RemovePaths(index),rmpath(testCase.TestData.Paths(index));end
end
end
function testTriggeredBlockRunsStudy(testCase)
m="optuna_block_test"; cleanup=onCleanup(@()closeModel(m)); new_system(m);
optuna.simulink.buildOptunaBlock(m,ObjectiveFcn="optuna_quadratic",NumTrials=30,SampleTime_s=0.1,Save=false);
add_block('simulink/Sources/Constant',m+"/Trigger",'Value','1','Position',[40 105 100 135]);
add_block('simulink/Sinks/To Workspace',m+"/Best",'VariableName','best_value','SaveFormat','Array','Position',[430 85 520 115]);
add_block('simulink/Sinks/To Workspace',m+"/Status",'VariableName','status_value','SaveFormat','Array','Position',[430 155 520 185]);
add_block('simulink/Sinks/To Workspace',m+"/BestUpdate",'VariableName','best_updated','SaveFormat','Array','Position',[430 215 520 245]);
add_line(m,'Trigger/1','Optuna Optimization/1'); add_line(m,'Optuna Optimization/1','Best/1'); add_line(m,'Optuna Optimization/3','Status/1'); add_line(m,'Optuna Optimization/7','BestUpdate/1');
out=sim(m,'StopTime','3.0','ReturnWorkspaceOutputs','on'); best=out.get('best_value'); status=out.get('status_value'); updates=out.get('best_updated');
verifyEqual(testCase,status(end),1); verifyLessThan(testCase,best(end),0.1);
verifyGreaterThan(testCase,sum(updates),0);
clear cleanup; closeModel(m);
end
function testLegacyBlockResumeHonorsAutoSave(testCase)
folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
path = fullfile(string(folder.Folder),"study.h5");
study = optuna.Study(StoragePath=path,AutoSave=false,Sampler=optuna.RandomSampler(3));
study.save();
m = "optuna_legacy_resume_test";
cleanup = onCleanup(@() closeModel(m));
new_system(m);
block = optuna.simulink.buildOptunaBlock(m,ObjectiveFcn="optuna_quadratic", ...
    NumTrials=2,SampleTime_s=0.1,StoragePath=path,AutoSave=false, ...
    SaveEvery=1,Sampler="random",Seed=3,Save=false);
modelWorkspace = get_param(m,"ModelWorkspace");
calls = 0;
assignin(modelWorkspace,"resumeObjective",@objective);
set_param(block,"objective_fcn","resumeObjective");
add_block('simulink/Sources/Constant',m+"/Trigger",'Value','1');
add_line(m,'Trigger/1','Optuna Optimization/1');
add_block('simulink/Sinks/To Workspace',m+"/Status", ...
    'VariableName','legacy_resume_status','SaveFormat','Array');
add_line(m,'Optuna Optimization/3','Status/1');
out = sim(m,'StopTime','1.0','ReturnWorkspaceOutputs','on');
assert(isempty(out.ErrorMessage),'%s',out.ErrorMessage);
verifyEqual(testCase,calls,2);
verifyEmpty(testCase,optuna.load_study(storage=path).TrialTable);
clear cleanup;

    function value = objective(trial)
        calls = calls+1;
        value = optuna_quadratic(trial);
    end
end

function testSimulinkOutputsLiveParetoEvolution(testCase)
m="optuna_pareto_block_test"; cleanup=onCleanup(@()closeModel(m)); new_system(m);
optuna.simulink.buildOptunaBlock(m,ObjectiveFcn="optuna_biobjective",NumTrials=12, ...
    Directions=["minimize","minimize"],SampleTime_s=0.1,Save=false);
add_block('simulink/Sources/Constant',m+"/Trigger",'Value','1');
add_block('simulink/Sinks/To Workspace',m+"/ParetoCount",'VariableName','pareto_count','SaveFormat','Array');
add_block('simulink/Sinks/To Workspace',m+"/ParetoRevision",'VariableName','pareto_revision','SaveFormat','Array');
add_block('simulink/Sinks/To Workspace',m+"/BestUpdate",'VariableName','best_updated','SaveFormat','Array');
add_line(m,'Trigger/1','Optuna Optimization/1');
add_line(m,'Optuna Optimization/8','ParetoCount/1');
add_line(m,'Optuna Optimization/11','ParetoRevision/1');
add_line(m,'Optuna Optimization/7','BestUpdate/1');
out=sim(m,'StopTime','1.2','ReturnWorkspaceOutputs','on');
count=out.get('pareto_count'); revision=out.get('pareto_revision'); updates=out.get('best_updated');
verifyGreaterThanOrEqual(testCase,count(end),2);
verifyGreaterThan(testCase,max(revision),1);
verifyGreaterThan(testCase,sum(updates),0);
clear cleanup; closeModel(m);
end
function testMonitorUsesSimulinkScopesAndNoBrowser(testCase)
m="optuna_monitor_test"; cleanup=onCleanup(@()closeModel(m)); new_system(m);
path=optuna.simulink.addOptunaMonitor(m);
verifyEqual(testCase,string(get_param(path+"/Optimization History","BlockType")),"Scope");
verifyEqual(testCase,string(get_param(path+"/Pareto Front","BlockType")),"Record");
contract=get_param(path,"UserData");
verifyFalse(testCase,contract.browser_required);
verifyEqual(testCase,string(contract.visualization),"simulink-scope-xy");
clear cleanup; closeModel(m);
end
function testObjectiveFunctionHandleParameter(testCase)
m="optuna_handle_block_test"; cleanup=onCleanup(@()closeModel(m)); new_system(m);
path=optuna.simulink.buildOptunaBlock(m,ObjectiveFcn="optuna_quadratic", ...
 NumTrials=2,SampleTime_s=0.1,Save=false);
set_param(path,"objective_fcn","@(trial)optuna_quadratic(trial)");
add_block('simulink/Sources/Constant',m+"/Trigger",'Value','1');
add_block('simulink/Sinks/To Workspace',m+"/Status", ...
 'VariableName','status_value','SaveFormat','Array');
add_line(m,'Trigger/1','Optuna Optimization/1');
add_line(m,'Optuna Optimization/3','Status/1');
out=sim(m,'StopTime','0.2','ReturnWorkspaceOutputs','on');
status=out.get('status_value');
verifyEqual(testCase,status(end),1);
clear cleanup; closeModel(m);
end
function testCAEFailuresAreRecordedAndStudyContinues(testCase)
m="optuna_failure_block_test"; cleanup=onCleanup(@()closeModel(m)); new_system(m);
path=optuna.simulink.buildOptunaBlock(m,ObjectiveFcn="optuna_mesh_failure", ...
 NumTrials=3,SampleTime_s=0.1,Save=false);
ports=get_param(path,"PortHandles");
verifyEqual(testCase,numel(ports.Inport),6);
verifyEqual(testCase,numel(ports.Outport),18);
contract=get_param(path,"UserData");
verifyEqual(testCase,string(contract.pareto_kernel), ...
    "required-optuna-mex");
verifyEqual(testCase,string(contract.cae_failure_policy),"record-and-continue");
verifyFalse(testCase,contract.python_per_trial);
add_block('simulink/Sources/Constant',m+"/Start",'Value','1');
add_block('simulink/Sources/Constant',m+"/Cancel",'Value','0');
add_block('simulink/Sinks/To Workspace',m+"/Status", ...
 'VariableName','status_value','SaveFormat','Array');
add_block('simulink/Sinks/To Workspace',m+"/Failed", ...
 'VariableName','failed_value','SaveFormat','Array');
add_block('simulink/Sinks/To Workspace',m+"/Attempted", ...
 'VariableName','attempted_value','SaveFormat','Array');
add_block('simulink/Sinks/To Workspace',m+"/FailureCode", ...
 'VariableName','failure_code','SaveFormat','Array');
add_line(m,'Start/1','Optuna Optimization/1');
add_line(m,'Cancel/1','Optuna Optimization/2');
add_line(m,'Optuna Optimization/3','Status/1');
add_line(m,'Optuna Optimization/12','Failed/1');
add_line(m,'Optuna Optimization/13','Attempted/1');
add_line(m,'Optuna Optimization/14','FailureCode/1');
out=sim(m,'StopTime','0.3','ReturnWorkspaceOutputs','on');
status=out.get('status_value'); failed=out.get('failed_value');
attempted=out.get('attempted_value'); code=out.get('failure_code');
verifyEqual(testCase,status(end),1);
verifyEqual(testCase,failed(end),3);
verifyEqual(testCase,attempted(end),3);
verifyEqual(testCase,code(end),3);
clear cleanup; closeModel(m);
end
function testCancelStopsActiveStudy(testCase)
m="optuna_cancel_block_test"; cleanup=onCleanup(@()closeModel(m)); new_system(m);
optuna.simulink.buildOptunaBlock(m,ObjectiveFcn="optuna_quadratic", ...
 NumTrials=20,SampleTime_s=0.1,Save=false);
add_block('simulink/Sources/Constant',m+"/Start",'Value','1');
add_block('simulink/Sources/Step',m+"/Cancel", ...
 'Time','0.15','Before','0','After','1');
add_block('simulink/Sinks/To Workspace',m+"/Status", ...
 'VariableName','status_value','SaveFormat','Array');
add_block('simulink/Sinks/To Workspace',m+"/Attempted", ...
 'VariableName','attempted_value','SaveFormat','Array');
add_line(m,'Start/1','Optuna Optimization/1');
add_line(m,'Cancel/1','Optuna Optimization/2');
add_line(m,'Optuna Optimization/3','Status/1');
add_line(m,'Optuna Optimization/13','Attempted/1');
out=sim(m,'StopTime','0.5','ReturnWorkspaceOutputs','on');
status=out.get('status_value'); attempted=out.get('attempted_value');
verifyEqual(testCase,status(end),3);
verifyLessThan(testCase,attempted(end),20);
verifyGreaterThan(testCase,attempted(end),0);
clear cleanup; closeModel(m);
end
function testLiveMonitorReceivesTrialProgress(testCase)
monitor=optuna.LiveMonitor(Visible=false); cleanup=onCleanup(@()delete(monitor));
study=optuna.createStudy(AutoSave=false,ProgressFcn=@monitor.update);
study.optimize(@optuna_quadratic,3);
verifyEqual(testCase,monitor.UpdateCount,6);
verifyTrue(testCase,isgraphics(monitor.Figure));
clear cleanup; delete(monitor);
end
function testLiveMonitorDisplaysParetoProgress(testCase)
monitor=optuna.LiveMonitor(Visible=false); cleanup=onCleanup(@()delete(monitor));
study=optuna.createStudy(directions=["minimize","minimize"], ...
    AutoSave=false,ProgressFcn=@monitor.update);
for values=[0 2;1 1;2 0]'
    trial=study.ask(); study.tell(trial,values');
end
verifyEqual(testCase,monitor.UpdateCount,6);
verifyEqual(testCase,height(study.paretoFront()),3);
clear cleanup; delete(monitor);
end
function testBuilderExposesLargeNativeSamplerChoices(testCase)
m="optuna_large_sampler_choices";
cleanup=onCleanup(@()closeModel(m));
new_system(m);
for choice=["nsgaiii","bruteforce","gp","qmc"]
    path=optuna.simulink.buildOptunaBlock(m, ...
        ObjectiveFcn="optuna_quadratic",NumTrials=2, ...
        Sampler=choice,Save=false);
    verifyEqual(testCase,string(get_param(path,"sampler_name")),choice);
    parameter=Simulink.Mask.get(path).getParameter("sampler_name");
    options=string(parameter.TypeOptions);
    verifyTrue(testCase,all(ismember( ...
        ["nsgaiii","bruteforce","gp","qmc"],options)));
    delete_block(path);
end
clear cleanup; closeModel(m);
end

function testQMCBlockMatchesBatchStudy(testCase)
m="optuna_qmc_block_test";
cleanup=onCleanup(@()closeModel(m));
directory=string(tempname());
mkdir(directory);
directoryCleanup=onCleanup(@()rmdir(directory,"s"));
new_system(m);
storage=fullfile(directory,"study.h5");
seed=53;
numTrials=9;
block=optuna.simulink.buildOptunaStudyBlock(m, ...
    ObjectiveFcn="optuna_quadratic",NumTrials=numTrials, ...
    SampleTime_s=0.1,Sampler="qmc",Seed=seed,StoragePath=storage,Save=false);
verifyEqual(testCase,string(get_param(block,"sampler_name")),"qmc");
add_block("simulink/Sources/Constant",m+"/Start",Value="1");
add_line(m,"Start/1","Optuna Study/1");
sim(m,StopTime="1",ReturnWorkspaceOutputs="on");

blockStudy=optuna.loadStudy(storage=storage);
batchStudy=optuna.createStudy(AutoSave=false, ...
    Sampler=optuna.QMCSampler(QMCType="sobol",Scramble=true,Seed=seed));
batchStudy.optimize(@optuna_quadratic,numTrials);
verifyEqual(testCase,blockStudy.TrialTable.State,repmat("COMPLETE",numTrials,1));
verifyEqual(testCase,blockStudy.TrialTable.Params,batchStudy.TrialTable.Params);
end

function testSessionModeSupportsPauseResumeSelectAndApply(testCase)
m="optuna_session_block_test";
cleanup=onCleanup(@()closeModel(m));
baseCleanup=onCleanup(@()evalin("base", ...
    "clear('optuna_parameters','simulink_session_x')"));
directory=string(tempname("C:\temp"));
mkdir(directory);
directoryCleanup=onCleanup(@()rmdir(directory,"s"));
new_system(m);
parameter=optuna.OptimizationParameter("simulink_session_x", ...
    Minimum=-1,Maximum=1);
assignin("base","optuna_parameters",parameter);
path=optuna.simulink.buildOptunaBlock(m, ...
    ObjectiveFcn="optuna_session_quadratic",NumTrials=5, ...
    SampleTime_s=0.1,Sampler="random",Seed=53,Pruner="none", ...
    ParameterSpec="optuna_parameters", ...
    StoragePath=directory+"\study.h5",Save=false);
verifyEqual(testCase,string(get_param(path,"seed")),"53");
verifyEqual(testCase,string(get_param(path,"pruner_name")),"none");
verifyTrue(testCase,contains(string(get_param(path,"Parameters")), ...
    "'Parameters',parameter_spec"));

add_block("simulink/Sources/Constant",m+"/Start",Value="1");
add_block("simulink/Sources/Constant",m+"/Cancel",Value="0");
add_block("simulink/Sources/Step",m+"/Pause", ...
    Time="0.15",Before="0",After="1");
add_block("simulink/Sources/Step",m+"/Resume", ...
    Time="0.35",Before="0",After="1");
add_block("simulink/Sources/Constant",m+"/SelectedTrial",Value="0");
add_block("simulink/Sources/Step",m+"/Apply", ...
    Time="0.9",Before="0",After="1");
for index=1:6
    names=["Start","Cancel","Pause","Resume","SelectedTrial","Apply"];
    add_line(m,names(index)+"/1","Optuna Optimization/"+index);
end
add_block("simulink/Sinks/To Workspace",m+"/Status", ...
    VariableName="session_status",SaveFormat="Array");
add_block("simulink/Sinks/To Workspace",m+"/Attempted", ...
    VariableName="session_attempted",SaveFormat="Array");
add_block("simulink/Sinks/To Workspace",m+"/Selected", ...
    VariableName="session_selected",SaveFormat="Array");
add_block("simulink/Sinks/To Workspace",m+"/Checkpoint", ...
    VariableName="session_checkpoint",SaveFormat="Array");
add_line(m,"Optuna Optimization/3","Status/1");
add_line(m,"Optuna Optimization/13","Attempted/1");
add_line(m,"Optuna Optimization/15","Selected/1");
add_line(m,"Optuna Optimization/18","Checkpoint/1");
out=sim(m,StopTime="1.1",ReturnWorkspaceOutputs="on");
status=out.get("session_status");
attempted=out.get("session_attempted");
selected=out.get("session_selected");
checkpoint=out.get("session_checkpoint");
verifyTrue(testCase,any(status==4),"Pause must be externally visible.");
verifyEqual(testCase,status(end),1);
verifyEqual(testCase,attempted(end),5);
verifyEqual(testCase,selected(end),0);
verifyGreaterThan(testCase,checkpoint(end),0);
verifyTrue(testCase,isfinite(evalin("base","simulink_session_x")));
clear directoryCleanup baseCleanup cleanup
end
function testAutoSamplerStaysNativeAndRejectsLegacyGP(testCase)
for objectives=[1,2]
    m="optuna_native_auto_test";
    directory=string(tempname("C:\temp")); mkdir(directory);
    directoryCleanup=onCleanup(@()rmdir(directory,"s"));
    cleanup=onCleanup(@()closeModel(m)); new_system(m);
    if objectives==1
        objective="optuna_quadratic";
    else
        objective="optuna_biobjective";
    end
    storage=directory+"\study.h5";
    block=optuna.simulink.buildOptunaBlock(m,ObjectiveFcn=objective, ...
        Directions=repmat("minimize",1,objectives),NumTrials=2, ...
        StoragePath=storage,Seed=53,Save=false);
    % Fixed numeric small budgets select Python GP in the batch policy.
    parameters=get_param(block,"Parameters");
    set_param(block,"Parameters",strrep(parameters, ...
        "'Parameters',parameter_spec", ...
        "'FixedNumeric',true,'Dimensions',2,'Parameters',parameter_spec"));
    add_block("simulink/Sources/Constant",m+"/Start",Value="1");
    add_line(m,"Start/1","Optuna Optimization/1");
    sim(m,StopTime="2",ReturnWorkspaceOutputs="on");
    study=optuna.loadStudy(storage=storage);
    decision=study.UserAttrs.auto_sampler_decision;
    verifyEqual(testCase,string(decision.selected),"tpe");
    verifyEqual(testCase,string(decision.reason),"native_step_time_small_budget");
    verifyEqual(testCase,sum(study.TrialTable.State=="COMPLETE"),2);
    % The runtime accepts native GP and rejects an explicit Python backend.
    set_param(block,"Parameters",strrep(parameters, ...
        "'Name',sampler_name", "'Name','gp'"));
    set_param(block,"storage_path","''");
    sim(m,StopTime="0",ReturnWorkspaceOutputs="on");
    set_param(block,"Parameters",strrep(parameters, ...
        "'Name',sampler_name", "'Name','gp','Backend','upstream-python'"));
    failed=false;
    try
        sim(m,StopTime="0",ReturnWorkspaceOutputs="on");
    catch exception
        failed=true;
        verifyTrue(testCase,contains(getReport(exception),"upstream-python GP backend uses Python per trial"));
    end
    verifyTrue(testCase,failed,"Python GP must fail before a trial is run.");
    clear cleanup directoryCleanup
end
end
function closeModel(m), if bdIsLoaded(m), close_system(m,0); end, end
