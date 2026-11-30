function receipt = validate_native_cpu(checkout, binaryDirectory, outputJson, densitySamples)
%VALIDATE_NATIVE_CPU Reproduce focused upstream parity and diagnostics on the native CPU kernels.
arguments
    checkout (1,1) string
    binaryDirectory (1,1) string
    outputJson (1,1) string
    densitySamples (1,1) double {mustBeInteger,mustBePositive} = 16384
end
binaryDirectory=string(java.io.File(binaryDirectory).getCanonicalPath());
addpath(binaryDirectory,'-begin');
binary=string(java.io.File(which('optuna_mex')).getCanonicalPath());
expected=string(java.io.File(fullfile(binaryDirectory,"optuna_mex."+mexext)).getCanonicalPath());
assert(strcmpi(binary,expected), 'Unexpected MEX origin.');
info=optuna_mex('api.info');
assert(string(info.build_route)=="host-cxx-shared-library" && ~info.taskmanager && ...
    string(info.execution)=="matlab-mex-shared-cpu");
suite=testsuite(fullfile(checkout,'tests','matlab','test_optuna_upstream_oracle.m'));
selected=suite(~cellfun(@isempty,regexp({suite.Name}, ...
    'TPE|Random|Sobol|Mixed|MultiObjective|SingleDistribution')));
extra=testsuite(fullfile(checkout,'tests','matlab','test_optuna_native_cpu.m'));
cpuResults=run([selected(:);extra(:)]);
historySuite=testsuite(fullfile(checkout,'tests','matlab','test_optuna_table.m'));
historySuite=historySuite(contains({historySuite.Name},'NamedHistory'));
assert(numel(historySuite)==1, 'Named-history regression was not found.');
historyResults=run(historySuite);
results=[cpuResults(:);historyResults(:)];
% Diagnostic timings do not establish performance acceptance.
samples=linspace(-2,3,densitySamples)';
weights=ones(64,1)/64; mu=linspace(-1,2,64)'; sigma=ones(64,1);
call=@()optuna_mex('optuna.parzen.log_pdf_numerical',samples,weights,mu,sigma,-2,3,false,NaN);
t=tic; values=call(); first=toc(t);
times=zeros(5,1);
for index=1:numel(times), t=tic; unused=call(); times(index)=toc(t); end
assert(all(isfinite(values)));
receipt=struct('schema','radia.validation.optuna-native-cpu.v1', ...
    'platform',computer('arch'),'matlab',version,'api_before',info,'api',optuna_mex('api.info'), ...
    'cpu_suite_passed',sum([cpuResults.Passed]), ...
    'history_index_passed',sum([historyResults.Passed]), ...
    'passed',sum([results.Passed]),'failed',sum([results.Failed]), ...
    'incomplete',sum([results.Incomplete]),'test_names',string({results.Name}), ...
    'timing_kind','diagnostic-only-not-performance-acceptance', ...
    'density_samples',numel(samples),'mixture_components',numel(weights), ...
    'first_density_call_s',first,'warmed_median_s',median(times), ...
    'warmed_samples_s',times,'speedup_claimed',false, ...
    'optuna_oracle',char(optuna.version()),'taskmanager_used',false);
folder=fileparts(outputJson); if ~isfolder(folder), mkdir(folder); end
fid=fopen(outputJson,'w'); assert(fid~=-1); cleanup=onCleanup(@()fclose(fid));
fprintf(fid,'%s\n',jsonencode(receipt,PrettyPrint=true));
assert(receipt.failed==0 && receipt.incomplete==0, 'Optuna native CPU acceptance failed.');
end
