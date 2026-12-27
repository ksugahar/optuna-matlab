function tests=test_optuna_storage_bridge
tests=functiontests(localfunctions);
end

function testMatlabHandoffPreservesNamesAttributesAndConstraints(testCase)
root=fileparts(fileparts(fileparts(mfilename("fullpath"))));
ensureSource(root);
study=optuna.Study(Name="bridge-demo", ...
    Sampler=optuna.RandomSampler(31),AutoSave=false);
study.set_metric_names("loss");
study.set_user_attr("owner","optuna");
study.setInternalAttribute("source_id",7);
trial=study.ask();
value=trial.suggest_float("x-1",-1,1);
trial.set_user_attr("trial-tag","t1");
trial.setInternalAttribute("worker-id",3);
trial.report(1.5,0);
study.recordConstraints(trial,[-0.5 0]);
study.tell(trial,value^2);

path=string(tempname)+".json";
cleanup=onCleanup(@()deleteIfPresent(path));
payload=optuna.export_study(study,Path=path);
verifyEqual(testCase,string(payload.schema), ...
    "optuna.study-export.v2");
verifyTrue(testCase,isfile(path));
restored=optuna.import_study(payload, ...
    Sampler=optuna.RandomSampler(31),AutoSave=false);

verifyEqual(testCase,restored.ParamTable.Name,"x-1");
verifyEqual(testCase,restored.UserAttrTable.Name,"trial-tag");
verifyEqual(testCase,restored.SystemAttrTable.Name,"worker-id");
verifyEqual(testCase,restored.constraintsForTrial(0),[-0.5 0]);
verifyEqual(testCase,restored.MetricNames,"loss");
verifyEqual(testCase,string(restored.UserAttrs.owner),"optuna");
verifyEqual(testCase,restored.SystemAttrs.source_id,7);
clear cleanup
end

function deleteIfPresent(path)
if isfile(path)
    delete(path);
end
end

function testWholeStudySQLiteMatchesUpstream(testCase)
[study,location] = databaseFixture(testCase);
storage = optuna.RDBStorage(location);
cleanup=onCleanup(@() storage.dispose());
study.save(Storage=storage);
compareUpstream(testCase,study,readUpstream("sqlite",location,study.Name,"read"));
study.tell(study.ask(),[4,5]);
study.save(Storage=storage,Append=true);
study.save(Storage=storage,Append=true);
compareUpstream(testCase,study,readUpstream("sqlite",location,study.Name,"read"));
end

function testLoadUpstreamStudyIntoMemory(testCase)
[~,location] = databaseFixture(testCase);
name = "python-study";
expected = readUpstream("sqlite",location,name,"write");
study = optuna.load_study(study_name=name,storage=location);
verifyEqual(testCase,study.StoragePath,"");
verifyFalse(testCase,study.AutoSave);
compareUpstream(testCase,study,expected);
verifyEqual(testCase,study.ask().Number,1);
end

function testWholeStudyHdf5DatabaseRoundTrip(testCase)
[study,location,folder] = databaseFixture(testCase);
source=fullfile(folder,"source.h5");
target=fullfile(folder,"target.h5");
study.saveHdf5(source,study.Name);
optuna.copy_study(from_study_name=study.Name,from_storage=source,to_storage=location);
expected = readUpstream("sqlite",location,study.Name,"read");
compareUpstream(testCase,study,expected);
optuna.copy_study(from_study_name=study.Name,from_storage=location,to_storage=target);
restored=optuna.load_study(storage=target);
compareUpstream(testCase,restored,expected);
verifyEqual(testCase,restored.ParamTable,study.ParamTable);
verifyEqual(testCase,restored.ObjectiveTable,study.ObjectiveTable);
verifyEqual(testCase,restored.IntermediateTable,study.IntermediateTable);
verifyEqual(testCase,restored.SystemAttrTable,study.SystemAttrTable);
verifyEqual(testCase,restored.TrialTable.ErrorMessage,study.TrialTable.ErrorMessage);
end

function testWholeStudyJournalMatchesUpstream(testCase)
[study,~,folder] = databaseFixture(testCase);
path=fullfile(folder,"study.log");
storage=optuna.JournalStorage(optuna.JournalFileStorage(path));
study.save(Storage=storage);
expected=readUpstream("journal",path,study.Name,"read");
compareUpstream(testCase,study,expected);
loaded=optuna.load_study(study_name=study.Name,storage=storage);
compareUpstream(testCase,loaded,expected);
end

function testWholeStudyUpdatesUnfinishedTrialInPlace(testCase)
[~,location] = databaseFixture(testCase);
study=optuna.Study(Name="out-of-order",Sampler=optuna.RandomSampler(2));
first=study.ask();
second=study.ask();
study.tell(second,7);
storage=optuna.RDBStorage(location);
cleanup=onCleanup(@() storage.dispose());
study.save(Storage=storage);
partial=readUpstream("sqlite",location,study.Name,"read");
verifyEqual(testCase,string({partial.trials.state}),["RUNNING","COMPLETE"]);
first.suggest_float("x",-2,2);
first.report(2,0);
first.set_user_attr("updated",true);
study.tell(first,3);
study.save(Storage=storage,Append=true);
study.save(Storage=storage,Append=true);
compareUpstream(testCase,study,readUpstream("sqlite",location,study.Name,"read"));
end

function testConflictingDestinationHistory(testCase)
[~,location,folder] = databaseFixture(testCase);
sql = optuna.RDBStorage(location);
sqlWriter = optuna.RDBStorage(location);
cleanup = onCleanup(@() disposeSql(sql,sqlWriter));
journalPath = fullfile(folder,"conflict.log");
journal = optuna.JournalStorage(optuna.JournalFileBackend(journalPath));
journalWriter = optuna.JournalStorage(optuna.JournalFileBackend(journalPath));
storages = {sql,journal};
writers = {sqlWriter,journalWriter};
locations = {location,journalPath};
backends = ["sqlite","journal"];
for index=1:numel(storages)
    storage = storages{index};
    source = optuna.Study(Name="conflict",AutoSave=false);
    source.save(Storage=storage);
    writer = writers{index};
    id = writer.get_study_id_from_name(source.Name);
    other = writer.create_new_trial(id);
    writer.set_trial_param(other,"x",1,optuna.FloatDistribution(0,3));
    writer.set_trial_state_values(other,"COMPLETE",7);
    source.enqueue_trial(struct("x",2));
    trial = source.ask();
    trial.suggest_float("x",0,3);
    source.tell(trial,7);
    previous = readUpstream(backends(index),locations{index},source.Name,"read");
    verifyError(testCase,@() source.save(Storage=storage,Append=true), ...
        "optuna:StorageConflict");
    verifyEqual(testCase,readUpstream(backends(index),locations{index},source.Name,"read"), ...
        previous);
end
end

function disposeSql(first,second)
second.dispose();
first.dispose();
end

function testExplicitAppendAfterCheckpointReload(testCase)
[study,location,folder] = databaseFixture(testCase);
storage = optuna.RDBStorage(location);
cleanup = onCleanup(@() storage.dispose());
study.save(Storage=storage);
path = fullfile(folder,"checkpoint.h5");
study.saveHdf5(path,study.Name);
reopened = optuna.load_study(storage=path,AutoSave=false);
reopened.tell(reopened.ask(),[3,4]);
verifyError(testCase,@() reopened.save(Storage=storage), ...
    "optuna:DuplicatedStudyError");
reopened.save(Storage=storage,Append=true);
compareUpstream(testCase,reopened,readUpstream("sqlite",location,study.Name,"read"));
end

function testSQLiteTransferRollsBackAfterSecondInsertFails(testCase)
[study,location,folder] = databaseFixture(testCase);
storage = optuna.RDBStorage(location);
cleanup = onCleanup(@() storage.dispose());
study.save(Storage=storage);
previous = readUpstream("sqlite",location,study.Name,"read");
limit = numel(previous.trials)+1;
pyrun(["import sqlite3"; ...
    "from contextlib import closing"; ...
    "with closing(sqlite3.connect(path)) as connection:"; ...
    "    connection.execute(f'''CREATE TRIGGER limit_trials BEFORE INSERT ON trials"; ...
    "        WHEN (SELECT COUNT(*) FROM trials) >= {limit}"; ...
    "        BEGIN SELECT RAISE(ABORT, 'transfer abort fixture'); END''')"; ...
    "    connection.commit()"], ...
    path=char(fullfile(folder,"study.db")),limit=int64(limit));
study.tell(study.ask(),[3,4]);
study.tell(study.ask(),[5,6]);
failure = "";
try
    study.save(Storage=storage,Append=true);
catch cause
    failure = string(cause.message);
end
verifyTrue(testCase,contains(failure,"transfer abort fixture"),failure);
verifyEqual(testCase,readUpstream("sqlite",location,study.Name,"read"),previous);
end

function testLossyJSONIsRejectedBeforeTargetCreation(testCase)
[~,location,folder] = databaseFixture(testCase);
pyrun(["import optuna"; ...
    "study = optuna.create_study(study_name='typed', storage=location)"; ...
    "study.set_user_attr('data', {'null': None, 'singleton': [7], 'a-b': 1})"], ...
    location=char(location));
path = fullfile(folder,"typed.h5");
verifyError(testCase,@() optuna.copy_study(from_study_name="typed", ...
    from_storage=location,to_storage=path),"optuna:Storage");
verifyFalse(testCase,isfile(path));
dbPath = fullfile(folder,"typed.db");
destination = "sqlite:///"+replace(dbPath, "\", "/");
verifyError(testCase,@() optuna.copy_study(from_study_name="typed", ...
    from_storage=location,to_storage=destination),"optuna:Storage");
verifyFalse(testCase,isfile(dbPath));
end

function testEmptyJSONArrayAndObjectSurviveRoundTrips(testCase)
[~,location,folder]=databaseFixture(testCase);
commands=["import optuna"; ...
    "study = optuna.create_study(study_name='empty_shapes', storage=location)"; ...
    "study.set_user_attr('empty_array', [])"; ...
    "study.set_user_attr('empty_object', {})"];
pyrun(commands,location=char(location));
checkpoint=fullfile(folder,"empty_shapes.h5");
optuna.copy_study(from_study_name="empty_shapes",from_storage=location,to_storage=checkpoint);
for source=[location,checkpoint]
    dbPath=string(tempname(folder))+".db";
    destination="sqlite:///"+replace(dbPath,"\","/");
    optuna.copy_study(from_study_name="empty_shapes",from_storage=source,to_storage=destination);
    [arrayOk,objectOk]=pyrun(["import optuna"; ...
        "attrs = optuna.load_study(study_name='empty_shapes', storage=location).user_attrs"; ...
        "array_ok = attrs['empty_array'] == []"; ...
        "object_ok = attrs['empty_object'] == {}"], ...
        ["array_ok","object_ok"],location=char(destination));
    verifyTrue(testCase,logical(arrayOk));
    verifyTrue(testCase,logical(objectOk));
end
end

function [study,location,folder] = databaseFixture(testCase)
root=fileparts(fileparts(fileparts(mfilename("fullpath"))));
ensureSource(root);
if pyenv().Status == "NotLoaded"
    executable=string(getenv("OPTUNA_CI_PYTHON"));
    if strlength(executable)>0
        pyenv(Version=executable,ExecutionMode="InProcess");
    end
end
upstream=py.importlib.import_module("optuna");
verifyEqual(testCase,string(py.builtins.getattr(upstream,"__version__")),optuna.version());
folder=string(testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder);
location="sqlite:///"+replace(fullfile(folder,"study.db"),"\","/");
study=optuna.Study(Name="matlab-study",Directions=["minimize","maximize"], ...
    Sampler=optuna.RandomSampler(3),AutoSave=false);
study.set_metric_names(["loss","quality"]);
study.set_user_attr("origin","matlab");
study.setInternalAttribute("source_id",7);
trial=study.ask();
trial.suggest_float("float",-2,2);
trial.suggest_float("log",0.01,4,Log=true);
trial.suggest_float("step",0,4,Step=0.5);
trial.suggest_int("size",1,5,Step=2);
trial.suggest_categorical("kind",["air","steel"]);
trial.set_user_attr("worker",2);
trial.setInternalAttribute("worker_id",4);
study.recordConstraints(trial,[-0.5,0]);
study.tell(trial,[1,2]);
stamp=datetime("now",TimeZone="local");
intermediate=table(0,1.5,stamp,VariableNames=["Step","Value","Timestamp"]);
study.add_trial(optuna.FrozenTrial(State="PRUNED",Values=1.5, ...
    IntermediateValues=intermediate));
study.fail(study.ask(),"fixture failure");
end

function ensureSource(root)
if ~strcmpi(which("optuna.Study"),fullfile(root,"matlab","+optuna","Study.m"))
    addpath(fullfile(root,"matlab"));
end
end

function data=readUpstream(backend,location,name,action)
root=fileparts(fileparts(fileparts(mfilename("fullpath"))));
result=pyrunfile(fullfile(root,"validation_test","storage_transfer_upstream.py"), ...
    "result",backend=char(backend),location=char(location), ...
    name=char(name),action=char(action));
data=jsondecode(char(result));
end

function compareUpstream(testCase,study,expected)
verifyEqual(testCase,study.Name,string(expected.name));
verifyEqual(testCase,study.Directions,reshape(string(expected.directions),1,[]));
compareJson(testCase,study.UserAttrs,expected.user_attrs);
verifyEqual(testCase,study.MetricNames,reshape(string(expected.metric_names),1,[]));
compareJson(testCase,study.SystemAttrs,expected.system_attrs);
trials=study.get_trials();
verifyNumElements(testCase,trials,numel(expected.trials));
for index=1:numel(trials)
    actual=trials(index);
    target=expected.trials(index);
    verifyEqual(testCase,actual.Number,target.number);
    verifyEqual(testCase,actual.State,string(target.state));
    if isempty(target.values)
        verifyTrue(testCase,all(isnan(actual.Values)));
    else
        verifyEqual(testCase,actual.Values,reshape(target.values,1,[]));
    end
    compareJson(testCase,actual.Params,target.params);
    for key=reshape(string(fieldnames(target.distributions)),1,[])
        actualDist=jsondecode(char(optuna.distribution_to_json(actual.Distributions.(key))));
        compareJson(testCase,actualDist,target.distributions.(key));
    end
    verifyEqual(testCase,height(actual.IntermediateValues),size(target.intermediate,1));
    if ~isempty(target.intermediate)
        verifyEqual(testCase,[actual.IntermediateValues.Step,actual.IntermediateValues.Value], ...
            target.intermediate);
    end
    compareJson(testCase,actual.UserAttrs,target.user_attrs);
    system=actual.SystemAttrs;
    if actual.ConstraintPresent
        system.constraints=actual.Constraints;
    end
    compareJson(testCase,system,target.system_attrs);
    compareTimestamp(testCase,actual.DatetimeStart,target.start);
    compareTimestamp(testCase,actual.DatetimeComplete,target.complete);
end
end

function compareJson(testCase,actual,expected)
verifyEqual(testCase,jsondecode(jsonencode(actual)),expected);
end

function compareTimestamp(testCase,actual,expected)
if isempty(expected)
    verifyTrue(testCase,isnat(actual));
else
    parsed=datetime(string(expected),"InputFormat","yyyy-MM-dd'T'HH:mm:ss.SSSSSS");
    parsed.TimeZone=actual.TimeZone;
    % Study stores MATLAB serial dates, whose granularity is about 10 us.
    verifyEqual(testCase,seconds(actual-parsed),0,AbsTol=1e-5);
end
end
