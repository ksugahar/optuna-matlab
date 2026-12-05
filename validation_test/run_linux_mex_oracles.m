function run_linux_mex_oracles(repoRoot, buildDirectory, python)
%RUN_LINUX_MEX_ORACLES Run the shared source suites against the MEX for this platform.
arguments
    repoRoot (1,1) string
    buildDirectory (1,1) string
    python (1,1) string
end
pyenv(Version=python,ExecutionMode='InProcess');
addpath(fullfile(repoRoot,'matlab'),'-begin');
expected = fullfile(repoRoot,'matlab',['optuna_mex.' mexext]);
assert(strcmp(string(java.io.File(which('optuna_mex')).getCanonicalPath()), ...
    string(java.io.File(expected).getCanonicalPath())),'The oracle must use the freshly built MEX.');
addpath(fullfile(repoRoot,'validation_test','optimization'));
validate_optuna_tpe_selection(repoRoot,fullfile(buildDirectory,'selection-validation.json'));

testsDir = fullfile(repoRoot,'tests','matlab');
native = "test_optuna_native_cpu.m";
files = string({dir(fullfile(testsDir,'test_optuna_*.m')).name});
oracleFiles = files(files ~= native);
assert(~isempty(oracleFiles),'No MATLAB oracle suites were found.');
nativeSuite = testsuite(fullfile(testsDir,native));
assert(~isempty(nativeSuite),'The native CPU suite was not discovered.');
oracleSuite = testsuite(fullfile(testsDir,oracleFiles));
assert(numel(unique(extractBefore(string({oracleSuite.Name}),'/'))) == numel(oracleFiles), ...
    'A MATLAB test file was not discovered.');
nativeResults = run(nativeSuite);
oracleResults = run(oracleSuite);
receipt = struct(source_sha=string(getenv('GITHUB_SHA')),matlab=string(version), ...
    native=summarize(nativeResults),oracle=summarize(oracleResults));
fid = fopen(fullfile(buildDirectory,'matlab-validation.json'),'w');
assert(fid >= 0,'Cannot write MATLAB validation receipt.');
cleanup = onCleanup(@()fclose(fid));
fprintf(fid,'%s\n',jsonencode(receipt,PrettyPrint=true));
clear cleanup
results = [nativeResults(:); oracleResults(:)];
assertSuccess(results);
assert(~any([results.Incomplete]),'Incomplete MATLAB tests are not accepted.');
end

function summary = summarize(results)
summary = struct(total=numel(results),passed=nnz([results.Passed]), ...
    failed=nnz([results.Failed]),incomplete=nnz([results.Incomplete]), ...
    failed_or_incomplete=string({results(~[results.Passed]).Name}));
end
