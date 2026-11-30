function [value, mcp] = version()
%VERSION Return the upstream Optuna compatibility version.
%   MATLAB identifiers cannot begin with two underscores, so this function
%   is the language-equivalent surface for both optuna.__version__ and
%   optuna.version.__version__.

matlabRoot = string(fileparts(fileparts(mfilename('fullpath'))));
packageRoot = fileparts(matlabRoot);
% Installed add-on root, then the source checkout's package root.
candidates = [fullfile(matlabRoot, 'upstream.json'), ...
    fullfile(packageRoot, 'upstream.json')];
pinPath = candidates(find(isfile(candidates), 1));
assert(~isempty(pinPath), 'radia:optuna:MissingUpstreamPin', ...
    'Cannot find upstream.json next to %s.', matlabRoot);
pin = jsondecode(fileread(pinPath));
value = string(pin.optuna);
mcp = string(pin.optuna_mcp);
end
