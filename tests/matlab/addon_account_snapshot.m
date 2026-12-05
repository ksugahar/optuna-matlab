function addon_account_snapshot(outputFile, identifier, baselineFile, options)
%ADDON_ACCOUNT_SNAPSHOT Record this profile's add-on registry and optuna-matlab trees.
%
% The add-on acceptance runs in a job-owned MATLAB preferences folder, so an
% add-on deployed in the runner account stays out of its registry. The runner
% takes this snapshot in the account's own profile before and after that run
% and requires the two files to be identical: the registry rows (name,
% version, enabled state, identifier) and, for every optuna-matlab tree on the
% account's startup path, the relative path and SHA-256 of each file.

arguments
    outputFile (1,1) string
    identifier (1,1) string
    baselineFile (1,1) string = ""
    options.ExpectedProducts (1,:) string = strings(1,0)
end

rows = registryRows();
if ~isempty(options.ExpectedProducts)
    % MATLAB registers installed products asynchronously on a fresh runner.
    deadline = tic;
    while ~productsRegistered(rows, options.ExpectedProducts) && toc(deadline) < 60
        pause(0.5);
        rows = registryRows();
    end
    assert(productsRegistered(rows, options.ExpectedProducts), ...
        "optuna:AddonAcceptance", "The products required by acceptance were not registered in the baseline.");
end
if strlength(baselineFile) > 0
    baseline = jsondecode(fileread(baselineFile));
    expected = reshape(string(baseline.addons), [], 1);
    % The hosted runner may still be refreshing its registry at startup.
    deadline = tic;
    while ~isequal(rows, expected) && toc(deadline) < 60
        pause(0.5);
        rows = registryRows();
    end
end

mexFiles = string(which("optuna_mex", "-all"));
roots = strings(0, 1);
for file = mexFiles(:).'
    roots(end + 1, 1) = string(fileparts(file)); %#ok<AGROW>
end
roots = unique(roots);
trees = struct("root", {}, "files", {});
for root = roots(:).'
    entries = dir(fullfile(root, "**", "*"));
    entries = entries(~[entries.isdir]);
    files = strings(numel(entries), 1);
    for k = 1:numel(entries)
        full = fullfile(entries(k).folder, entries(k).name);
        files(k) = extractAfter(string(full), strlength(root) + 1) + "|" + fileSha256(full);
    end
    trees(end + 1) = struct("root", root, "files", {sort(files)}); %#ok<AGROW>
end

registered = any(endsWith(rows, "|" + identifier));
snapshot = struct("schema", "optuna.addon-account-snapshot.v1", ...
    "prefdir", string(prefdir), "addons", {rows}, "optuna_registered", registered, ...
    "trees", trees);
fileId = fopen(outputFile, "w");
assert(fileId >= 0, "optuna:AddonAcceptance", "Cannot write %s", outputFile);
closeFile = onCleanup(@()fclose(fileId));
fprintf(fileId, "%s\n", jsonencode(snapshot, PrettyPrint=true));
end

function registered = productsRegistered(rows, products)
registered = all(arrayfun(@(product) any(endsWith(rows, "|true|" + product)), products));
end

function rows = registryRows()
addons = matlab.addons.installedAddons;
rows = strings(height(addons), 1);
for k = 1:height(addons)
    rows(k) = join([string(addons.Name(k)), string(addons.Version(k)), ...
        string(addons.Enabled(k)), string(addons.Identifier(k))], "|");
end
rows = sort(rows);
end

function value = fileSha256(pathText)
fileId = fopen(pathText, "r");
assert(fileId >= 0, "optuna:AddonAcceptance", "Cannot read %s", pathText);
closeFile = onCleanup(@()fclose(fileId));
bytes = fread(fileId, Inf, "*uint8");
engine = java.security.MessageDigest.getInstance("SHA-256");
engine.update(bytes);
value = lower(string(reshape(dec2hex(typecast(engine.digest(), "uint8"), 2).', 1, [])));
end
