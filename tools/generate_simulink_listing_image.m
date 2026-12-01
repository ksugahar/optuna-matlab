function generate_simulink_listing_image(outputFolder)
%GENERATE_SIMULINK_LISTING_IMAGE Render the seeded example from the installed add-on.
% Run from a clean MATLAB session with the packaged add-on installed and enabled.
% The output folder must not contain a previous study.

arguments
    outputFolder (1,1) string
end

addons = matlab.addons.installedAddons;
assert(nnz(string(addons.Identifier) == optuna.internal.addonIdentifier() & addons.Enabled) == 1, ...
    "Enable exactly one installed add-on.");
mexFiles = string(which("optuna_mex", "-all"));
assert(numel(mexFiles) == 1, "Expected exactly one optuna_mex on the MATLAB path.");
payload = string(fileparts(mexFiles(1)));
installedRoot = string(settings().matlab.addons.InstallationFolder.ActiveValue);
installedRoot = string(java.io.File(char(installedRoot)).getCanonicalPath());
payload = string(java.io.File(char(payload)).getCanonicalPath());
assert(startsWith(payload, installedRoot + filesep, IgnoreCase=true), ...
    "optuna_mex must resolve inside the add-on installation folder.");
build = jsondecode(fileread(fullfile(payload, "optuna_native_build.json")));
assert(string(build.mex_sha256) == sha256(mexFiles(1)), ...
    "The installed MEX differs from its build receipt.");

if ~isfolder(outputFolder), mkdir(outputFolder); end
docFolder = fullfile(outputFolder, "doc");
if ~isfolder(docFolder), mkdir(docFolder); end

model = "optuna_listing_demo";
studyFile = fullfile(outputFolder, "study.h5");
assert(~isfile(studyFile));
modelFile = fullfile(outputFolder, model + ".slx");
optuna.simulink.buildOptunaTeachingModel(OutputPath=modelFile, StoragePath=studyFile);
load_system(modelFile);
modelCleanup = onCleanup(@()close_system(model,0));
sim(model);
block = model + "/Optuna Study";
review = optuna.simulink.reviewOptunaStudy(block);
study = optuna.load_study(storage=studyFile);
best = study.bestSolution();
count = height(review.trials);
assert(count == 12 && best.available && isfinite(best.value));
annotationHandle = find_system(model,"FindAll","on","SearchDepth",1,"Type","annotation");
label = get_param(annotationHandle(1),"Object");
label.Text = sprintf("Quadratic loss | MATLAB callback\nTPE | %d trials run | Best loss %.5g",count,best.value);
label.Position = [300 0 650 100];
label.FontName = "Arial";
label.FontSize = 22;
set_param(block,"ShowName","off");
set_param(model+"/Study Dashboard","ShowName","off");
imageFile = fullfile(docFolder, "simulink-block-results.png");
assert(string(get_param(block,"sampler_name")) == "tpe" && str2double(get_param(block,"seed")) == 20260829);
print("-s"+model,"-dpng","-r150",imageFile);
result = struct("matlab_version",version,"matlab_release",version("-release"), ...
    "source_sha",build.source_sha,"mex_sha256",build.mex_sha256, ...
    "sampler",string(get_param(block,"sampler_name")), ...
    "seed",str2double(get_param(block,"seed")), ...
    "trial_budget",str2double(get_param(block,"num_trials")), ...
    "n_trials",count,"trial_states",review.trials.State, ...
    "complete",nnz(review.trials.State=="COMPLETE"), ...
    "pruned",nnz(review.trials.State=="PRUNED"), ...
    "best_value",best.value,"best_params",best.params, ...
    "hdf5_sha256",sha256(studyFile),"png_sha256",sha256(imageFile));
fid = fopen(fullfile(outputFolder,"result.json"),"w");
assert(fid >= 0);
fileCleanup = onCleanup(@()fclose(fid));
fprintf(fid,"%s\n",jsonencode(result,PrettyPrint=true));
disp(jsonencode(result));
end

function hash = sha256(file)
fid = fopen(file,"rb"); assert(fid >= 0);
cleanup = onCleanup(@()fclose(fid));
digest = java.security.MessageDigest.getInstance("SHA-256");
digest.update(typecast(fread(fid,Inf,"*uint8"),"int8"));
hash = lower(string(reshape(dec2hex(typecast(digest.digest(),"uint8"),2).',1,[])));
end
