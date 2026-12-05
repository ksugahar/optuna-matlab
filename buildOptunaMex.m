function binary = buildOptunaMex(python,buildDirectory)
%BUILDOPTUNAMEX Build the shared CPU kernel archive and the plain MEX.
% One CMake run; no compiler fallback. Stored-oracle checks run afterwards
% in MATLAB (validation_test/validate_optuna_tpe_selection.m).
arguments
    python (1,1) string
    buildDirectory (1,1) string
end
assert(isfile(python),'optuna:Build','An explicit Python interpreter is required.');
package=fileparts(mfilename('fullpath'));
switch mexext
    case 'mexw64'
        script=fullfile(package,'tools','build_native.ps1');
        command=sprintf('pwsh -NoProfile -File "%s" -Python "%s" -MatlabRoot "%s" -BuildDirectory "%s"', ...
            script,python,matlabroot,buildDirectory);
    case 'mexa64'
        script=fullfile(package,'tools','build_native.py');
        args=quoteShellArguments([python,script,matlabroot,buildDirectory]);
        command=sprintf('%s %s --matlab-root %s --build-dir %s',args(1),args(2),args(3),args(4));
    otherwise
        error('optuna:Build','Unsupported MEX platform: %s',mexext);
end
[status,output]=system(command);fprintf('%s',output);
assert(status==0,'optuna:Build','Plain MEX build failed.');
binary=fullfile(package,'matlab',"optuna_mex."+mexext);
assert(isfile(binary),'optuna:Build','Plain MEX target is missing.');
end

function quoted = quoteShellArguments(args)
quote = string(char(39));
quoted = quote + replace(args,quote,quote + string(char(34)) + quote + string(char(34)) + quote) + quote;
end
