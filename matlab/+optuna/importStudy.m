function study = importStudy(payload, options)
%IMPORTSTUDY camelCase alias of optuna.import_study.
arguments
    payload
    options.Name (1,1) string = ""
    options.StoragePath (1,1) string = ""
    options.Sampler = []
    options.AutoSave (1,1) logical = true
    options.SaveEvery (1,1) double {mustBeInteger,mustBePositive} = 10
end
study = optuna.import_study(payload, Name=options.Name, ...
    StoragePath=options.StoragePath, Sampler=options.Sampler, ...
    AutoSave=options.AutoSave, SaveEvery=options.SaveEvery);
end
