function count = optuna_tune_simulink()
%OPTUNA_TUNE_SIMULINK Run the bundled quadratic Simulink exercise.
folder = string(tempname);
mkdir(folder);
[~, suffix] = fileparts(folder);
model = string(matlab.lang.makeValidName("tuning_" + suffix));
modelFile = fullfile(folder, model + ".slx");
cleanup = onCleanup(@()finish(model,folder));
optuna.simulink.buildOptunaTeachingModel(Exercise="quadratic", ...
    OutputPath=modelFile, StoragePath=fullfile(folder,"study.h5"));
load_system(modelFile);
sim(model);
review = optuna.simulink.reviewOptunaStudy(model + "/Optuna Study");
count = height(review.trials);
assert(count == 12,"Expected 12 saved trials, got %d.",count);
end

function finish(model,folder)
if bdIsLoaded(model)
    close_system(model,0);
end
rmdir(folder,"s");
end
