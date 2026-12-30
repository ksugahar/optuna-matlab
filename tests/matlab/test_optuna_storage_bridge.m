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

function testPythonStudyAttributesSurviveTransfers(testCase)
[~,~,folder]=databaseFixture(testCase);
kinds=["plain","con1","con2","nsga2","nsga3","grid","cma","enqueue", ...
    "single_list","none_attr","matlab_attr","metric","pruned","cat_int"];
for k=kinds
    u="sqlite:///"+replace(fullfile(folder,k+".db"),"\","/");
 pyrun(["import optuna, warnings"
 "optuna.logging.set_verbosity(40); warnings.simplefilter('ignore')"
 "S=optuna.samplers; o2=k in('nsga2','nsga3')"
 "sm={'con1':S.TPESampler(seed=1,constraints_func=lambda t:(t.params['x']-1.5,)),'con2':S.TPESampler(seed=1,constraints_func=lambda t:(t.params['x']-1.5,-1.0)),'nsga2':S.NSGAIISampler(seed=1,population_size=4),'nsga3':S.NSGAIIISampler(seed=1,population_size=4),'grid':S.GridSampler({'x':[0.0,1.0,2.0],'y':[1.0]})}.get(k)"
 "if k=='cma': sm=S.CmaEsSampler(seed=1,n_startup_trials=1)"
 "sm=sm or S.RandomSampler(seed=1)"
 "st=optuna.create_study(study_name=k,storage=u,sampler=sm,directions=['minimize']*(2 if o2 else 1))"
 "if k=='enqueue': st.enqueue_trial({'x':1.0})"
 "if k=='single_list': st.set_user_attr('v',[7])"
 "if k=='none_attr': st.set_user_attr('v',None)"
 "if k=='matlab_attr': st.set_user_attr('v',{'a':[1,2],'b':'s'})"
 "if k=='metric': st.set_metric_names(['loss'])"
 "def f(t):"
 "    x=t.suggest_float('x',0,3); y=t.suggest_float('y',0,1)"
 "    if k=='cat_int': t.suggest_categorical('c',[1,'a',None]); t.suggest_int('n',1,9); t.suggest_float('l-r',1e-5,1,log=True)"
 "    if k=='pruned':"
 "        t.report(x,1)"
 "        if t.number%2: raise optuna.TrialPruned()"
 "    return (x,y) if o2 else x+y"
 "st.optimize(f,n_trials=3 if k=='grid' else 10)"
 "st.set_user_attr('a-b', [7])"
 "st.set_user_attr('a_b', None)"],k=char(k),u=char(u));
    checkpoint=fullfile(folder,k+".h5");
    optuna.copy_study(from_study_name=k,from_storage=u,to_storage=checkpoint);
    for source=[u,checkpoint]
        destination="sqlite:///"+replace(string(tempname(folder))+".db","\","/");
        optuna.copy_study(from_study_name=k,from_storage=source,to_storage=destination);
        verifyTrue(testCase,logical(comparePythonStudies(k,u,destination)),k);
    end
    sampler=[];
    if k=="plain"
        sampler=optuna.RandomSampler(1);
    end
    study=optuna.load_study(study_name=k,storage=u,sampler=sampler);
    trial=study.ask();
    trial.suggest_float("x",0,3);
    trial.suggest_float("y",0,1);
    study.tell(trial,ones(1,numel(study.Directions)));
    database=optuna.RDBStorage(u);
    cleanup=onCleanup(@() database.dispose());
    study.save(Storage=database,Append=true);
    count=pyrun("n=len(optuna.load_study(study_name=k,storage=u).trials)", ...
        "n",k=char(k),u=char(u));
    verifyEqual(testCase,double(count),height(study.TrialTable));
    clear cleanup
end
study=optuna.load_study(study_name="single_list", ...
    storage="sqlite:///"+replace(fullfile(folder,"single_list.db"),"\","/"));
study.set_user_attr("v",9);
edited=fullfile(folder,"edited.h5");
study.save(Storage=edited);
destination="sqlite:///"+replace(fullfile(folder,"edited.db"),"\","/");
optuna.copy_study(from_study_name=study.Name,from_storage=edited,to_storage=destination);
value=pyrun("v=optuna.load_study(study_name='single_list',storage=u).user_attrs['v']", ...
    "v",u=char(destination));
verifyEqual(testCase,double(value),9);
end

function testPythonEnqueueSurvivesClaimAndAppend(testCase)
[~,location,folder]=databaseFixture(testCase);
name="python-queue";
pyrun(["import optuna"; ...
    "s=optuna.create_study(study_name=name,storage=url)"; ...
    "s.enqueue_trial({'x':1.0},user_attrs={'tag':[7]})"], ...
    name=char(name),url=char(location));
study=optuna.load_study(study_name=name,storage=location);
checkEnqueueTransfer(testCase,study,folder,location, ...
    "{'x':1.0}","{'tag':[7]}");
end

function testMatlabEnqueuePreservesOriginalNames(testCase)
[~,location,folder]=databaseFixture(testCase);
study=optuna.Study(Name="matlab-queue",AutoSave=false);
params=dictionary(["x","x-y"],[1,2]);
study.enqueue_trial(params,UserAttrs=struct("tag",7));
study.enqueue_trial(params,SkipIfExists=true);
verifyEqual(testCase,height(study.TrialTable),1);
store=optuna.RDBStorage(location);
cleanup=onCleanup(@()store.dispose());
study.save(Storage=store);
clear cleanup
study=optuna.load_study(study_name=study.Name,storage=location);
checkEnqueueTransfer(testCase,study,folder,location, ...
    "{'x':1,'x-y':2}","{'tag':7}");
study.enqueue_trial(params,SkipIfExists=true);
verifyEqual(testCase,height(study.TrialTable),1);
end

function checkEnqueueTransfer(testCase,study,folder,location,fixed,attrs)
store=optuna.RDBStorage(location);
cleanup=onCleanup(@()store.dispose());
for state=["WAITING","RUNNING","COMPLETE"]
    switch state
        case "WAITING"
            waiting=fullfile(folder,"claim.h5");
            study.save(Storage=waiting);
            study=optuna.load_study(storage=waiting);
        case "RUNNING"
            trial=study.ask();
            verifyEqual(testCase,trial.suggest_float("x",0,3),1);
            if contains(fixed,"x-y")
                verifyEqual(testCase,trial.suggest_float("x-y",0,3),2);
            end
        case "COMPLETE"
            study.tell(trial,1);
    end
    study.save(Storage=store,Append=true);
    checkpoint=fullfile(folder,state+".h5");
    study.save(Storage=checkpoint);
    destination="sqlite:///"+replace(fullfile(folder,state+".db"),"\","/");
    optuna.copy_study(from_study_name=study.Name, ...
        from_storage=checkpoint,to_storage=destination);
    verifyTrue(testCase,logical(comparePythonStudies(study.Name,location,destination)));
    valid=pyrun(["import ast, json, optuna"; ...
        "t=optuna.load_study(study_name=name,storage=url).trials[0]"; ...
        "valid=t.state.name==state and json.dumps(t.system_attrs['fixed_params'],sort_keys=True)==json.dumps(ast.literal_eval(fixed),sort_keys=True) and t.user_attrs==ast.literal_eval(attrs)"], ...
        "valid",name=char(study.Name),url=char(destination), ...
        state=char(state),fixed=char(fixed),attrs=char(attrs));
    verifyTrue(testCase,logical(valid),state);
end
end

function testSingletonNoneCategoricalSurvivesTransfers(testCase)
[~,location,folder]=databaseFixture(testCase);
store=optuna.RDBStorage(location);
cleanup=onCleanup(@()store.dispose());
for spec=["[None]","['']","[None,1]","['a',None]","[None,None]"]
    name="cat"+string(matlab.lang.makeValidName(spec));
    pyrun(["import ast, optuna"; ...
        "s=optuna.create_study(study_name=name,storage=url)"; ...
        "s.optimize(lambda t: 1.0 if t.suggest_categorical('c',ast.literal_eval(spec)) is None else 0.0,n_trials=3)"], ...
        name=char(name),url=char(location),spec=char(spec));
    study=optuna.load_study(study_name=name,storage=location);
    if spec=="[None]"
        trial=study.ask();
        verifyEqual(testCase,trial.suggest_categorical("c",{[]}),[]);
        study.tell(trial,1);
    end
    study.save(Storage=store,Append=true);
    checkpoint=fullfile(folder,name+".h5");
    study.save(Storage=checkpoint);
    destination="sqlite:///"+replace(fullfile(folder,name+".db"),"\","/");
    optuna.copy_study(from_study_name=name,from_storage=checkpoint,to_storage=destination);
    verifyTrue(testCase,logical(comparePythonStudies(name,location,destination)),spec);
end
end

function same=comparePythonStudies(name,source,destination)
same=pyrun(["import optuna"; ...
    "a,b=[optuna.load_study(study_name=name,storage=u) for u in (source,destination)]"; ...
    "def trial(t):"; ...
    "    return (t.number,t.state,t.values,t.params,t.distributions,t.user_attrs,t.system_attrs,t.intermediate_values)"; ...
    "same=(a.user_attrs,a._storage.get_study_system_attrs(a._study_id),[trial(t) for t in a.trials])==(b.user_attrs,b._storage.get_study_system_attrs(b._study_id),[trial(t) for t in b.trials])"], ...
    "same",name=char(name),source=char(source),destination=char(destination));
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

function testStudyAttributeThreeWayMergeSurvivesCheckpoint(testCase)
[~,url,folder]=databaseFixture(testCase);
db=optuna.RDBStorage(url);
cleanup=onCleanup(@()db.dispose());
study=optuna.Study(Name="merge",AutoSave=false);
study.set_user_attr("owner","original");
study.set_metric_names("loss");
study.save(Storage=db);
checkpoint=fullfile(folder,"baseline.h5");
study.save(Storage=checkpoint);
study=optuna.load_study(storage=checkpoint,AutoSave=false);
pyrun(["import optuna"; ...
    "s=optuna.load_study(study_name='merge',storage=url)"; ...
    "s.set_user_attr('owner','remote'); s.set_metric_names(['cost'])"],url=char(url));
study.set_user_attr("local",true);
study.save(Storage=db,Append=true);
valid=pyrun(["import optuna"; ...
    "s=optuna.load_study(study_name='merge',storage=url)"; ...
    "valid=s.user_attrs == dict(owner='remote',local=True) and s.metric_names==['cost']"], ...
    "valid",url=char(url));
verifyTrue(testCase,logical(valid));
other=optuna.load_study(study_name="merge",storage=db);
study.set_user_attr("owner","local-edit");
other.set_user_attr("owner","second-remote");
other.save(Storage=db,Append=true);
verifyError(testCase,@()study.save(Storage=db,Append=true),"optuna:StorageConflict");
end

function testJournalQueueTransitionsAfterFinishedPrefix(testCase)
[~,~,folder]=databaseFixture(testCase);
path=fullfile(folder,"append.log");
db=optuna.JournalStorage(optuna.JournalFileBackend(path));
study=optuna.Study(Name="journal-queue",AutoSave=false);
study.tell(study.ask(),1);
study.save(Storage=db);
study.enqueue_trial(struct("x",0.5));
study.save(Storage=db,Append=true);
trial=study.ask();
trial.suggest_float("x",0,1);
study.save(Storage=db,Append=true);
study.tell(trial,2);
study.save(Storage=db,Append=true);
valid=pyrun(["import optuna"; ...
    "from optuna.storages import JournalStorage"; ...
    "from optuna.storages.journal import JournalFileBackend"; ...
    "s=optuna.load_study(study_name='journal-queue',storage=JournalStorage(JournalFileBackend(path)))"; ...
    "valid=[t.state.name for t in s.trials]==['COMPLETE','COMPLETE'] and s.trials[1].params=={'x':0.5}"], ...
    "valid",path=char(path));
verifyTrue(testCase,logical(valid));
end

function testTrialAttributeThreeWayMerge(testCase)
[~,url]=databaseFixture(testCase);
db=optuna.RDBStorage(url);
cleanup=onCleanup(@()db.dispose());
study=optuna.Study(Name="trial-merge",AutoSave=false);
trial=study.ask();
trial.set_user_attr("progress",1);
study.save(Storage=db);
trial.set_user_attr("progress",2);
study.save(Storage=db,Append=true);
trial.set_user_attr("progress",3);
pyrun(["import optuna"; ...
    "s=optuna.load_study(study_name='trial-merge',storage=url)"; ...
    "s._storage.set_trial_user_attr(s.trials[0]._trial_id,'progress',4)"],url=char(url));
verifyError(testCase,@()study.save(Storage=db,Append=true),"optuna:StorageConflict");
valid=pyrun(["import optuna"; ...
    "s=optuna.load_study(study_name='trial-merge',storage=url)"; ...
    "valid=s.trials[0].user_attrs=={'progress':4}"],"valid",url=char(url));
verifyTrue(testCase,logical(valid));
end

function testExactAttributeNamesPreserveCollisions(testCase)
[~,url]=databaseFixture(testCase);
db=optuna.RDBStorage(url);
cleanup=onCleanup(@()db.dispose());
study=optuna.Study(Name="names",AutoSave=false);
study.set_user_attr("a-b",1);
trial=study.ask();
trial.set_user_attr("a-b",1);
study.save(Storage=db);
study=optuna.load_study(study_name="names",storage=db);
trial=study.ask();
trial.set_user_attr("a-b",1);
trial.set_user_attr("a_b",2);
study.set_user_attr("a_b",2);
study.set_user_attr("a-b",3);
trial.set_user_attr("a-b",3);
verifyEqual(testCase,study.user_attrs("a-b"),3);
verifyEqual(testCase,study.user_attrs("a_b"),2);
verifyEqual(testCase,trial.user_attrs("a-b"),3);
verifyEqual(testCase,trial.user_attrs("a_b"),2);
study.save(Storage=db,Append=true);
valid=pyrun(["import optuna"; ...
    "s=optuna.load_study(study_name='names',storage=url)"; ...
    "valid=s.user_attrs==s.trials[1].user_attrs=={'a-b':3,'a_b':2}"], ...
    "valid",url=char(url));
verifyTrue(testCase,logical(valid));
end

function testJournalReadsPrefixOnce(testCase)
[~,~,folder]=databaseFixture(testCase);
db=optuna.JournalStorage(optuna.JournalFileBackend(fullfile(folder,"prefix.log")));
study=optuna.Study(Name="prefix",AutoSave=false);
study.tell(study.ask(),1);
study.save(Storage=db);
for i=2:6
    study.tell(study.ask(),i);
end
pyrun(["from optuna.storages import JournalStorage"; ...
    "JournalStorage.batch2_original = JournalStorage.get_all_trials"; ...
    "JournalStorage.batch2_reads = 0"; ...
    "def count(self, *args, **kwargs):"; ...
    "    cls = type(self)"; ...
    "    cls.batch2_reads += 1"; ...
    "    return cls.batch2_original(self, *args, **kwargs)"; ...
    "JournalStorage.get_all_trials = count"]);
cleanup=onCleanup(@restoreJournalReader);
study.save(Storage=db,Append=true);
reads=pyrun(["from optuna.storages import JournalStorage"; ...
    "reads = JournalStorage.batch2_reads"],"reads");
verifyEqual(testCase,double(reads),1);
end

function restoreJournalReader()
pyrun(["from optuna.storages import JournalStorage"; ...
    "JournalStorage.get_all_trials = JournalStorage.batch2_original"; ...
    "del JournalStorage.batch2_original, JournalStorage.batch2_reads"]);
end
