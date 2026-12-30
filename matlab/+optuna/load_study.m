function study=load_study(options)
%LOAD_STUDY Load an HDF5 or upstream database study.
arguments
    options.study_name (1,1) string = ""
    options.storage
    options.sampler = []
    options.pruner = []
    options.AutoSave = []
    options.SaveEvery (1,1) double {mustBeInteger,mustBePositive} = 10
    options.ProgressFcn = []
end
storage=optuna.internal.studyStorage(options.storage);
name=options.study_name;
autoSave=options.AutoSave;
if isempty(autoSave)
    autoSave=~isa(storage,"optuna.RDBStorage");
end
if isa(storage,"optuna.RDBStorage")
    if ~isa(options.storage,"optuna.RDBStorage")
        connection=onCleanup(@() storage.dispose());
    end
    if strlength(name)==0
        studies=storage.get_all_studies();
        if numel(studies)~=1
            error("optuna:StudyNotFound", "Specify a study name for this storage.");
        end
        name=studies(1).study_name;
    end
    id=storage.get_study_id_from_name(name);
    study=optuna.Study(Name=name, Directions=storage.get_study_directions(id), ...
        Sampler=options.sampler, Pruner=options.pruner, AutoSave=autoSave, ...
        SaveEvery=options.SaveEvery, ProgressFcn=options.ProgressFcn);
    [trials,originalNames,rawTrials]=storage.get_all_trials(id);
    [userAttrs,systemAttrs,metricNames,attributeSource,rawUser,rawSystem]= ...
        storage.transferStudyAttributes(id);
    study.restoreDatabase(trials,originalNames,userAttrs,systemAttrs,metricNames,attributeSource);
    study.setDatabaseBaseline(storage.baselineIdentity(),name, ...
        storage.encodeTransferBaseline(rawTrials,rawUser,rawSystem));
    return
end
if ~isfile(storage) && ~isfile(storage+".bak")
    error("optuna:StudyNotFound", "Study storage '%s' does not exist.",storage);
end
study=optuna.Study(Name=name, StoragePath=storage,Sampler=options.sampler, ...
    Pruner=options.pruner, AutoSave=autoSave, ...
    SaveEvery=options.SaveEvery, ProgressFcn=options.ProgressFcn);
if strlength(name)>0 && study.Name~=name
    error("optuna:StudyNotFound", ...
        "Storage contains study '%s', not '%s'.",study.Name,name);
end
end
