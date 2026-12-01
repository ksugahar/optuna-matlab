function result = run_installed_addon_acceptance(checkout, mltbxFile, expectedSourceSha, evidenceDirectory, options)
%RUN_INSTALLED_ADDON_ACCEPTANCE Install one .mltbx in an isolated scope, accept it, uninstall it.
%
% The add-on is installed into a job-owned add-on folder, selected for this
% MATLAB session only (InstallationFolder.TemporaryValue). The account's
% normal add-on folder and its registry are never written; the call checks
% that both are unchanged afterwards. Before installing, the call refuses:
%   - an .mltbx whose identifier, name or version is not the checkout's;
%   - an installed add-on with that identifier or name in the scope;
%   - an existing target folder.
% MATLAB derives its add-on registry from the installed folders and
% refreshes it asynchronously after the folder setting changes, so scope
% checks read the installed folders' resources/addons_core.xml, and the
% account registry is compared after it has settled (bounded wait).
% Only the add-on this call installed is ever uninstalled. Every other
% optuna-matlab tree is removed from the path, so every entry point must
% resolve inside the installed add-on folder. The checks are the
% installed checks (native CPU parity, TPE selection, HDF5 storage,
% standalone Simulink). Cleanup runs on success and on failure.
%
% Restoration does not depend on the uninstall: the session override is
% cleared and job-owned files are removed even when the uninstall or the
% install fails part-way, and the first failure is the one reported.
%
% IsolatedProfile requires this session to run in the job-owned MATLAB
% preferences folder named by MATLAB_PREFDIR. The runner uses it so that an
% add-on deployed in the runner account stays out of this session's
% registry; the same-identifier refusal below applies unchanged inside it.
%
% InstallationRoot selects an existing add-on folder instead of a fresh
% one (used by the refusal self-test); that folder is never deleted, and
% inside it only the target folder this call created is removed.
% FaultInjection ("install" or "uninstall") makes that step fail, for the
% guard self-test only.

arguments
    checkout (1,1) string
    mltbxFile (1,1) string
    expectedSourceSha (1,1) string
    evidenceDirectory (1,1) string
    options.InstallationRoot (1,1) string = ""
    options.ExpectedIdentifier (1,1) string = ""
    options.FaultInjection (1,1) string {mustBeMember(options.FaultInjection, ["", "install", "uninstall"])} = ""
    options.IsolatedProfile (1,1) logical = false
end

refuse = "optuna:AddonRefused";
assert(isfile(mltbxFile), refuse, "Missing add-on: %s", mltbxFile);
assert(~isempty(regexp(expectedSourceSha, "^[0-9a-f]{40}$", "once")), refuse, ...
    "Expected a 40-digit source SHA.");
expectedIdentifier = options.ExpectedIdentifier;
if strlength(expectedIdentifier) == 0
    expectedIdentifier = checkoutIdentifier(checkout);
end
if options.IsolatedProfile
    jobPrefdir = string(getenv("MATLAB_PREFDIR"));
    assert(strlength(jobPrefdir) > 0 && isAbsolutePath(jobPrefdir) && ...
        canonical(prefdir) == canonical(jobPrefdir), refuse, ...
        "This session is not running in the job-owned MATLAB preferences folder.");
end
folderSetting = settings().matlab.addons.InstallationFolder;
assert(~hasTemporaryValue(folderSetting), refuse, ...
    "The add-on installation folder already has a session override.");
accountSetting = string(folderSetting.ActiveValue);
accountFolder = accountAddonFolder(accountSetting);
accountExists = isfolder(accountFolder);
accountAddons = matlab.addons.installedAddons;
accountCores = installedCores(accountFolder);
% Refuse an account copy before any folder switch, so it is never touched.
assert(~any(string(accountAddons.Identifier) == expectedIdentifier) && ...
    ~any(string(accountAddons.Name) == "optuna-matlab") && ...
    ~any(accountCores.identifier == expectedIdentifier) && ~any(accountCores.label == "optuna-matlab"), ...
    refuse, "A optuna-matlab add-on is already installed in this account; refusing to run.");
accountRegistry = registryIds();
accountListing = folderListing(accountFolder);

expectedVersion = projectVersion(checkout);
metadata = addonMetadata(mltbxFile);
assert(metadata.identifier == expectedIdentifier && metadata.name == "optuna-matlab" && ...
    metadata.version == expectedVersion, refuse, ...
    "The add-on is %s %s (%s); expected optuna-matlab %s (%s).", ...
    metadata.name, metadata.version, metadata.identifier, expectedVersion, expectedIdentifier);

ownsRoot = strlength(options.InstallationRoot) == 0;
if ownsRoot
    root = string(tempname);
    mkdir(root);
else
    root = options.InstallationRoot;
    assert(isfolder(root), refuse, "Missing installation root: %s", root);
end
% A handle object, not a nested function: an onCleanup holding a nested
% function handle keeps its own workspace alive and never runs on error.
target = fullfile(root, "Toolboxes", "optuna-matlab");
state = containers.Map(["attempted", "installed", "done", "fault"], {false, false, false, options.FaultInjection});
cleanup = onCleanup(@()restoreScope(state, folderSetting, root, target, ownsRoot, expectedIdentifier));
folderSetting.TemporaryValue = char(root);
assert(canonical(folderSetting.ActiveValue) == canonical(root), refuse, ...
    "MATLAB did not select the isolated add-on folder.");

existing = installedCores(root);
assert(~any(existing.identifier == expectedIdentifier) && ~any(existing.label == "optuna-matlab"), ...
    refuse, "A optuna-matlab add-on is already installed in this scope; refusing to touch it.");
assert(~isfolder(target), refuse, "The target folder already exists: %s", target);
removed = removeOtherTrees();

% From here on the target folder, if present, was created by this call.
state("attempted") = true;
info = matlab.addons.install(mltbxFile);
assert(state("fault") ~= "install", "optuna:AddonAcceptance", "Injected fault after the install.");
installed = installedCores(root);
added = setdiff(installed.identifier, existing.identifier);
state("installed") = any(added == expectedIdentifier);
fail = "optuna:AddonAcceptance";
assert(isequal(added, expectedIdentifier) && height(info) == 1 && ...
    string(info.Identifier(1)) == expectedIdentifier && ...
    isequal(installed.folder(installed.identifier == expectedIdentifier), canonical(target)), fail, ...
    "The install did not add exactly the expected add-on at %s.", target);

mexCandidates = string(which("optuna_mex", "-all"));
assert(numel(mexCandidates) == 1, fail, ...
    "Expected one optuna_mex on the path, found %d.", numel(mexCandidates));
assert(isInside(mexCandidates(1), target), fail, "optuna_mex does not come from %s.", target);
matlabPath = string(fileparts(mexCandidates(1)));
build = jsondecode(fileread(fullfile(matlabPath, "optuna_native_build.json")));
assert(string(build.source_sha) == expectedSourceSha, fail, ...
    "The add-on was built from %s, expected %s.", build.source_sha, expectedSourceSha);
mexSha256 = fileSha256(mexCandidates(1));
assert(mexSha256 == string(build.mex_sha256), fail, ...
    "The installed MEX differs from the add-on build receipt.");

if ~isfolder(evidenceDirectory), mkdir(evidenceDirectory); end
addpath(fullfile(checkout, "validation_test", "optuna"));
native = validate_native_cpu(checkout, matlabPath, fullfile(evidenceDirectory, "validation.json"));
addpath(fullfile(checkout, "validation_test", "optimization"));
selection = validate_optuna_tpe_selection(checkout, ...
    fullfile(evidenceDirectory, "selection-validation.json"), matlabPath);
assert(selection.ok, fail, "TPE selection acceptance failed.");
addpath(fullfile(checkout, "tests", "matlab"));
run_installed_hdf5_storage(matlabPath, ...
    fullfile(checkout, "tests", "matlab", "test_optuna_hdf5_storage.m"), ...
    fullfile(evidenceDirectory, "hdf5-storage.json"));
simulink = test_standalone_simulink(matlabPath);
assert(simulink.ok && string(simulink.native.execution) == "matlab-mex-shared-cpu" && ...
    string(simulink.native.build_route) == "host-cxx-shared-library", ...
    fail, "The installed add-on Simulink test did not pass.");

docs = runInstalledDocs(matlabPath, checkout);

uninstallOwn(state, target, expectedIdentifier);
remaining = installedCores(root);
assert(isequal(sort(remaining.identifier), sort(existing.identifier)), fail, ...
    "The scope's installed add-ons differ from their state before the install.");
assert(isempty(which("optuna_mex")), fail, "optuna_mex is still on the path after uninstalling.");
assert(~isfolder(target), fail, "The uninstaller left %s behind.", target);
restoreScope(state, folderSetting, root, target, ownsRoot, expectedIdentifier);
assert(string(settings().matlab.addons.InstallationFolder.ActiveValue) == accountSetting, ...
    fail, "The account add-on folder setting was not restored.");
assert(isfolder(accountFolder) == accountExists && isequal(folderListing(accountFolder), accountListing), fail, ...
    "The account add-on folder changed.");
assert(registrySettlesTo(accountRegistry), fail, "The account add-on registry changed.");

result = struct("schema", "optuna.installed-addon-acceptance.v2", ...
    "ok", true, "mltbx", string(mltbxFile), "mltbx_sha256", fileSha256(mltbxFile), ...
    "identifier", expectedIdentifier, "version", expectedVersion, ...
    "source_sha", expectedSourceSha, "mex_sha256", mexSha256, ...
    "native_passed", native.passed, "native_failed", native.failed, ...
    "simulink", simulink, "documentation", docs, "removed_paths", removed, "isolated_scope", true, ...
    "account_registry_unchanged", true, "uninstalled", true, ...
    "account_folder", accountFolder, "account_folder_setting_empty", strlength(accountSetting) == 0, ...
    "account_folder_exists", accountExists, "isolated_profile", options.IsolatedProfile);
fileId = fopen(fullfile(evidenceDirectory, "installed-addon-acceptance.json"), "w");
assert(fileId >= 0, fail, "Cannot write the evidence file.");
closeFile = onCleanup(@()fclose(fileId));
fprintf(fileId, "%s\n", jsonencode(result, PrettyPrint=true));

end

function result = runInstalledDocs(matlabPath, checkout)
originalPath = path;
originalFolder = pwd;
cleanup = onCleanup(@()restoreDocumentationScope(originalPath, originalFolder));
for entry = split(string(originalPath), pathsep).'
    if strlength(entry) > 0 && (canonical(entry) == canonical(checkout) || isInside(entry, checkout))
        rmpath(entry);
    end
end
cd(matlabPath);
guide = fullfile(matlabPath, "doc", "GettingStarted.mlx");
assert(isfile(guide), "optuna:AddonAcceptance", "Getting Started guide is missing.");
run(guide);
% The guide uses its own temporary path scope for the Simulink example.
exampleFolder = fullfile(matlabPath, "examples");
addpath(exampleFolder, "-begin");
examples = dir(fullfile(exampleFolder, "optuna_*.m"));
assert(numel(examples) == 3, "optuna:AddonAcceptance", "Expected three installed examples.");
seconds = zeros(1,numel(examples));
for index = 1:numel(examples)
    [~, name] = fileparts(examples(index).name);
    file = fullfile(examples(index).folder, examples(index).name);
    assert(canonical(which(name)) == canonical(file), "optuna:AddonAcceptance", ...
        "Example %s is not loaded from the installed add-on.", name);
    start = tic;
    feval(name);
    seconds(index) = toc(start);
    assert(seconds(index) < 60, "optuna:AddonAcceptance", "Example %s took %.1f seconds.", ...
        name, seconds(index));
end
result = struct("getting_started", true, "examples", {string({examples.name})}, ...
    "example_seconds", seconds);
end

function restoreDocumentationScope(originalPath, originalFolder)
cd(originalFolder);
path(originalPath);
end

function uninstallOwn(state, target, identifier)
% Uninstall what this call installed, including a partial install.
if state("installed") || (state("attempted") && isfile(fullfile(target, "resources", "addons_core.xml")))
    % Live random-state handles keep the MEX locked; an unloaded MEX lets
    % the uninstaller delete the add-on folder.
    clear mex
    assert(state("fault") ~= "uninstall", "optuna:AddonAcceptance", "Injected uninstall fault.");
    matlab.addons.uninstall(identifier);
    state("installed") = false;
end
end

function restoreScope(state, folderSetting, root, target, ownsRoot, identifier)
% Every step runs even when an earlier one fails; the first failure is
% reported after all of them (as a warning when unwinding another error).
if state("done"), return, end
state("done") = true;
failures = {};
try
    uninstallOwn(state, target, identifier);
catch failure
    failures{end + 1} = failure;
end
try
    if hasTemporaryValue(folderSetting)
        clearTemporaryValue(folderSetting);
    end
catch failure
    failures{end + 1} = failure;
end
try
    clear mex
    if ownsRoot
        if isfolder(root), rmdir(root, "s"); end
    elseif state("attempted") && isfolder(target)
        rmdir(target, "s");
    end
catch failure
    failures{end + 1} = failure;
end
if ~isempty(failures)
    rethrow(failures{1});
end
end

function ids = registryIds()
ids = sort(string(matlab.addons.installedAddons().Identifier));
ids = ids(:).';
end

function settled = registrySettlesTo(expected)
% The registry refreshes asynchronously after a folder-setting change.
deadline = tic;
settled = isequal(registryIds(), sort(expected));
while ~settled && toc(deadline) < 60
    pause(0.5);
    settled = isequal(registryIds(), sort(expected));
end
end

function cores = installedCores(root)
assert(isAbsolutePath(root), "optuna:AddonAcceptance", "Not an absolute path: ""%s""", root);
files = dir(fullfile(root, "**", "resources", "addons_core.xml"));
cores = struct("identifier", {strings(1, 0)}, "label", {strings(1, 0)}, "folder", {strings(1, 0)});
for file = files(:).'
    text = fileread(fullfile(file.folder, file.name));
    cores.identifier(end + 1) = coreText(text, "identifier");
    cores.label(end + 1) = coreText(text, "label");
    cores.folder(end + 1) = canonical(fileparts(file.folder));
end
end

function value = coreText(text, tag)
tokens = regexp(text, "<" + tag + ">([^<]*)</" + tag + ">", "tokens");
assert(numel(tokens) == 1, "optuna:AddonRefused", "Unreadable installed add-on metadata.");
value = string(tokens{1}{1});
end

function folder = accountAddonFolder(setting)
% An unset installation folder (an account that never installed an add-on)
% reads as empty; MATLAB then uses its default under the roaming profile.
folder = setting;
if strlength(folder) == 0
    assert(ispc && strlength(string(getenv("APPDATA"))) > 0, "optuna:AddonRefused", ...
        "Cannot resolve the default add-on folder of this account.");
    folder = fullfile(string(getenv("APPDATA")), "MathWorks", "MATLAB Add-Ons");
end
assert(isAbsolutePath(folder), "optuna:AddonRefused", ...
    "The account add-on folder is not an absolute path: ""%s""", folder);
end

function listing = folderListing(folder)
% Empty for a missing folder; never resolved against the current folder.
assert(isAbsolutePath(folder), "optuna:AddonAcceptance", "Not an absolute path: ""%s""", folder);
listing = strings(0, 1);
if ~isfolder(folder), return, end
entries = dir(fullfile(folder, "**", "*"));
entries = entries(~ismember({entries.name}, {'.', '..'}));
if isempty(entries), return, end
listing = sort(string(fullfile({entries.folder}, {entries.name}))).';
end

function value = isAbsolutePath(folder)
value = strlength(folder) > 0 && java.io.File(char(folder)).isAbsolute();
end

function metadata = addonMetadata(mltbxFile)
folder = string(tempname);
mkdir(folder);
removeFolder = onCleanup(@()rmdir(folder, "s"));
unzip(mltbxFile, folder);
metadata = struct( ...
    "identifier", xmlText(fullfile(folder, "metadata", "addonProperties.xml"), "identifier"), ...
    "name", xmlText(fullfile(folder, "metadata", "coreProperties.xml"), "dc:title"), ...
    "version", xmlText(fullfile(folder, "metadata", "coreProperties.xml"), "cp:version"));
end

function value = xmlText(file, tag)
tokens = regexp(fileread(file), "<" + tag + "(?: [^>]*)?>([^<]*)</" + tag + ">", "tokens");
assert(numel(tokens) == 1, "optuna:AddonRefused", "Missing add-on metadata %s.", tag);
value = string(tokens{1}{1});
end

function value = checkoutIdentifier(checkout)
text = fileread(fullfile(checkout, "matlab", "+optuna", "+internal", "addonIdentifier.m"));
tokens = regexp(text, 'value = "([0-9a-f-]{36})";', "tokens");
assert(numel(tokens) == 1, "optuna:AddonRefused", "Cannot read the checkout add-on identifier.");
value = string(tokens{1}{1});
end

function version = projectVersion(checkout)
text = fileread(fullfile(checkout, "pyproject.toml"));
tokens = regexp(text, '(?m)^version\s*=\s*"([0-9]+(?:\.[0-9]+){2})"\s*$', "tokens", "once");
assert(~isempty(tokens), "optuna:AddonRefused", "Cannot read the project version.");
version = string(tokens{1});
end

function removed = removeOtherTrees()
entries = string(strsplit(path, pathsep));
removed = strings(1, 0);
for entry = entries
    if strlength(entry) > 0 && (isfile(fullfile(entry, "optuna_mex." + mexext)) || ...
            isfolder(fullfile(entry, "+optuna")))
        rmpath(entry);
        removed(end + 1) = entry; %#ok<AGROW>
    end
end
assert(isempty(which("optuna_mex")) && isempty(which("optuna.Study")), ...
    "optuna:AddonRefused", "Another optuna-matlab tree is still on the path.");
end

function inside = isInside(file, folder)
% Directory-boundary-aware: a sibling folder sharing the prefix is outside.
inside = startsWith(lower(canonical(file)), lower(canonical(folder)) + filesep);
end

function value = canonical(pathText)
value = string(java.io.File(char(pathText)).getCanonicalPath());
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
