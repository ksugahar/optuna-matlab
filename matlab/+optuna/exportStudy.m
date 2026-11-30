function payload = exportStudy(study, options)
%EXPORTSTUDY camelCase alias of optuna.export_study.
arguments
    study (1,1) optuna.Study
    options.Path (1,1) string = ""
end
payload = optuna.export_study(study, Path=options.Path);
end
