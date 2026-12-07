function timeStorageCadence(root, scratch, label)
addpath(fullfile(root,"matlab"));
addpath(scratch,"-begin");
study = optuna.Study(StoragePath=fullfile(scratch, label + ".h5"), ...
    Sampler=optuna.RandomSampler(42));
started = tic;
study.optimize(@(trial) trial.suggestFloat("x", -1, 1)^2, 1000);
writelines(string(toc(started)), fullfile(scratch, label + ".txt"));
end
