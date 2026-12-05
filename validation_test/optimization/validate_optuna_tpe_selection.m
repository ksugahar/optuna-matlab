function result = validate_optuna_tpe_selection(repoRoot, outputPath, matlabDirectory)
%VALIDATE_OPTUNA_TPE_SELECTION Pinned upstream TPE selection acceptance on the native CPU kernels.
arguments
    repoRoot (1,1) string
    outputPath (1,1) string = fullfile(repoRoot,'validation_test','optimization','results_optuna_tpe_selection.json')
    matlabDirectory (1,1) string = fullfile(repoRoot,'matlab')
end
addpath(matlabDirectory,'-begin');
binary = string(java.io.File(which('optuna_mex')).getCanonicalPath());
expected = string(java.io.File(fullfile(matlabDirectory,"optuna_mex."+mexext)).getCanonicalPath());
assert(strcmpi(binary,expected), 'Unexpected native gateway: %s',binary);
assert(~any(string(optuna_mex('api.commands'))=="api.execution"), ...
    'The native gateway must not expose an execution selector.');
fixturePath = fullfile(repoRoot,'oracles','optuna_tpe_oracle.json');
oracle = jsondecode(fileread(fixturePath));
assert(string(oracle.optuna_version) == optuna.version());
result = struct(schema="optuna.tpe-selection-acceptance.v1", ok=false, ...
    platform="windows-x64", source_sha=string(getenv('OPTUNA_SOURCE_SHA')), ...
    execution_route="official-matlab-engine-or-batch", matlab=string(version), ...
    release=string(version('-release')), ...
    binary="matlab/optuna_mex.mexw64", binary_sha256=sha256(binary), ...
    fixture_sha256=sha256(fixturePath), optuna_version=string(oracle.optuna_version), ...
    numpy_version=string(oracle.numpy_version), timing_class="diagnostic-only-not-performance-acceptance");
if strcmp(mexext,'mexa64')
    result.platform = "linux-x64";
    result.binary = "matlab/optuna_mex.mexa64";
    result.execution_route = "matlab-actions/run-command";
end
sources=["native/optuna_mex.cpp", ...
    "native/optuna_kernels.cpp", "native/optuna_kernels.hpp", ...
    "tools/build_native.py", ...
    "matlab/+optuna/+internal/NativeKernels.m", ...
    "validation_test/optimization/validate_optuna_tpe_selection.m"];
result.sources=struct(path=sources,sha256=arrayfun(@(p)sha256(fullfile(repoRoot,p)),sources));
before = optuna_mex('api.info');
assert(string(before.execution) == "matlab-mex-shared-cpu" && ...
    string(before.build_route) == "host-cxx-shared-library", ...
    'The shared CPU library gateway is required.');
records = cell(0,1);
try
    for index = 1:numel(oracle.cases)
        entry = oracle.cases(index);
        lower = descriptors(entry.below);
        upper = descriptors(entry.above);
        flags = cellfun(@(e)e.categorical,lower);
        handle = optuna_mex('optuna.random_state.create',double(entry.seed));
        cleanup = onCleanup(@()optuna_mex('optuna.random_state.destroy',handle));
        actual = optuna_mex('optuna.tpe.best_joint',handle,double(entry.count),flags,lower,upper);
        errorBest = max(abs(actual(:)-entry.best(:)));
        assert(errorBest <= 5e-11, 'Upstream candidate differs in %s: %.17g',entry.name,errorBest);
        next = optuna_mex('optuna.random_state.rand',handle,8);
        assert(isequal(next(:),entry.next_random(:)), 'Random consumption differs in %s',entry.name);
        clear cleanup
        densityError = 0;
        if numel(lower) == 1
            samples = entry.samples(:);
            densityError = max(abs(densityCall(samples,lower{1})-entry.below_pdf(:)));
            densityError = max(densityError,max(abs(densityCall(samples,upper{1})-entry.above_pdf(:))));
            assert(densityError <= 1e-10,'Upstream density differs in %s: %.17g',entry.name,densityError);
            if ~flags
                handle = optuna_mex('optuna.random_state.create',double(entry.seed));
                cleanup = onCleanup(@()optuna_mex('optuna.random_state.destroy',handle));
                l=lower{1}; u=upper{1};
                value=optuna_mex('optuna.tpe.best_numerical',handle,double(entry.count), ...
                    l.weights,l.mu,l.sigma,u.weights,u.mu,u.sigma, ...
                    l.internal_low,l.internal_high,l.low,l.high,l.log,l.step);
                assert(abs(value-entry.best) <= 5e-11,'Fused numerical candidate differs in %s',entry.name);
                next=optuna_mex('optuna.random_state.rand',handle,8);
                assert(isequal(next(:),entry.next_random(:)));
                clear cleanup
            end
        end
        % Identical densities exercise first-candidate tie breaking.
        handle = optuna_mex('optuna.random_state.create',double(entry.seed));
        cleanup = onCleanup(@()optuna_mex('optuna.random_state.destroy',handle));
        tied=optuna_mex('optuna.tpe.best_joint',handle,double(entry.count),flags,lower,lower);
        first=entry.samples(1,:);
        assert(max(abs(tied(:)-first(:))) <= 5e-11,'Tie breaking differs');
        clear cleanup
        records{index}=struct(name=string(entry.name),density_max_abs_error=densityError, ...
            selected_candidate_max_abs_error=errorBest,random_state_exact=true,tie_breaking=true);
    end
    % History/grouping parity is covered once by validate_native_cpu.
    result.ok=true;
catch exception
    result.error=string(getReport(exception,'extended','hyperlinks','off'));
end

result.cases=records;
result.native=optuna_mex('api.info');
result.cpu_density_delta=result.native.cpu_density_calls-before.cpu_density_calls;
result.cpu_selection_delta=result.native.cpu_selection_calls-before.cpu_selection_calls;
result.ok=result.ok && result.cpu_density_delta>0 && result.cpu_selection_delta>0;
folder=fileparts(outputPath);
if ~isfolder(folder), mkdir(folder); end
fid=fopen(outputPath,'w');
assert(fid>=0,'Cannot write acceptance JSON');
cleanup=onCleanup(@()fclose(fid));
fprintf(fid,'%s\n',jsonencode(result,PrettyPrint=true));
clear cleanup
assert(result.ok,'Optuna TPE selection acceptance failed; see %s',outputPath);
end

function values=descriptors(raw)
if iscell(raw), values=raw; else, values=arrayfun(@(e)e,raw,UniformOutput=false); end
for index=1:numel(values)
    entry=values{index};
    entry.weights=entry.weights(:);
    if ~entry.categorical
        entry.mu=entry.mu(:); entry.sigma=entry.sigma(:);
        if isempty(entry.step), entry.step=NaN; end
    end
    values{index}=entry;
end
end

function result=densityCall(samples,e)
if e.categorical
    result=optuna_mex('optuna.parzen.log_pdf_categorical',samples,e.weights,e.probabilities);
else
    result=optuna_mex('optuna.parzen.log_pdf_numerical',samples,e.weights,e.mu,e.sigma, ...
        e.internal_low,e.internal_high,e.log,e.step);
end
end

function value=sha256(filename)
digest=java.security.MessageDigest.getInstance('SHA-256');
fid=fopen(filename,'rb'); assert(fid>=0); cleanup=onCleanup(@()fclose(fid));
while ~feof(fid), digest.update(fread(fid,1048576,'*uint8')); end
value=lower(string(reshape(dec2hex(typecast(digest.digest(),'uint8'),2).',1,[])));
end
