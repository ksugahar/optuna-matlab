function study = createStudy(options)
%CREATESTUDY CamelCase alias for CREATE_STUDY.
arguments
    options.study_name (1,1) string = ""
    options.direction = string.empty
    options.directions = string.empty
    options.sampler = []
    options.pruner = []
    options.storage (1,1) string = ""
    options.StoragePath (1,1) string = ""
    options.AutoSave (1,1) logical = true
    options.SaveEvery (1,1) double {mustBeInteger,mustBePositive} = 10
    options.ProgressFcn = []
    options.load_if_exists (1,1) logical = false
end
study = optuna.create_study( ...
    study_name=options.study_name, direction=options.direction, ...
    directions=options.directions, sampler=options.sampler, pruner=options.pruner, ...
    storage=options.storage, StoragePath=options.StoragePath, AutoSave=options.AutoSave, SaveEvery=options.SaveEvery, ...
    ProgressFcn=options.ProgressFcn,load_if_exists=options.load_if_exists);
end
