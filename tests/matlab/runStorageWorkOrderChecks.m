function runStorageWorkOrderChecks(root, scratch, phase)
addpath(fullfile(root,"matlab"));
addpath(scratch,"-begin");
assert(strcmpi(which("optuna_mex"),fullfile(scratch,"optuna_mex."+mexext)), ...
    "Expected the qualified MEX on the MATLAB path.");
temporary=fullfile(scratch,"tmp");
cache=fullfile(scratch,"simulink");
if ~isfolder(temporary), mkdir(temporary); end
if ~isfolder(cache), mkdir(cache); end
setenv("TEMP",temporary);
setenv("TMP",temporary);
setenv("OPTUNA_CI_PYTHON",fullfile(scratch,"venv","Scripts","python.exe"));
pyenv(Version=getenv("OPTUNA_CI_PYTHON"),ExecutionMode="InProcess");
if license("test","Simulink")
    Simulink.fileGenControl("set","CacheFolder",cache,"CodeGenFolder",cache);
end
folder = fullfile(root,"tests","matlab");
files = ["test_optuna_hdf5_storage", "test_optuna_reliability", ...
    "test_optuna_table", "test_optuna_storage_bridge", ...
    "test_optuna_simulink_block", "test_optuna_nsgaii_joint", "test_optuna_session"];
if startsWith(phase,"bridge")
    files = "test_optuna_storage_bridge";
elseif phase == "hdf5"
    files = "test_optuna_hdf5_storage";
elseif phase == "session"
    files = "test_optuna_session";
elseif phase == "upstream"
    files = ["test_optuna_upstream_oracle", "test_optuna_sampler_wrappers"];
elseif phase == "all"
    files = [files, "test_optuna_upstream_oracle"];
end
results = runtests(fullfile(folder,files + ".m"));
writetable(table(string({results.Name})', [results.Passed]', ...
    [results.Failed]', [results.Incomplete]', ...
    VariableNames=["Name","Passed","Failed","Incomplete"]), ...
    fullfile(scratch, phase + "-results.csv"));
assert(~any([results.Failed]), "Storage validation failed.");
end
