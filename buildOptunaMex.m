function binary = buildOptunaMex(python,buildDirectory)
%BUILDOPTUNAMEX Build the shared CPU kernel archive and the plain MSVC MEX.
% One CMake run; no compiler fallback. Stored-oracle checks run afterwards
% in MATLAB (validation_test/validate_optuna_tpe_selection.m).
arguments
    python (1,1) string
    buildDirectory (1,1) string
end
assert(ispc && isfile(python),'radia:optuna:Build','An explicit Python interpreter is required.');
package=fileparts(mfilename('fullpath'));
script=fullfile(package,'tools','build_native.ps1');
command=sprintf('pwsh -NoProfile -File "%s" -Python "%s" -MatlabRoot "%s" -BuildDirectory "%s"', ...
    script,python,matlabroot,buildDirectory);
[status,output]=system(command);fprintf('%s',output);
assert(status==0,'radia:optuna:Build','Plain MEX build failed.');
binary=fullfile(package,'matlab',"optuna_mex."+mexext);
assert(isfile(binary),'radia:optuna:Build','Plain MEX target is missing.');
end
