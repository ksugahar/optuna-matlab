function study=loadStudy(options)
%LOADSTUDY CamelCase alias for LOAD_STUDY.
arguments
    options.study_name (1,1) string = ""
    options.storage (1,1) string
    options.sampler = []
    options.pruner = []
    options.AutoSave = []
    options.SaveEvery (1,1) double {mustBeInteger,mustBePositive} = 10
    options.ProgressFcn = []
end
study=optuna.load_study(study_name=options.study_name, ...
    storage=options.storage,sampler=options.sampler,pruner=options.pruner, ...
    AutoSave=options.AutoSave,SaveEvery=options.SaveEvery,ProgressFcn=options.ProgressFcn);
end
