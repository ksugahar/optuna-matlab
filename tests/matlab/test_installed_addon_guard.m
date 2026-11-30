function tests = test_installed_addon_guard
%TEST_INSTALLED_ADDON_GUARD Refusal and cleanup paths of run_installed_addon_acceptance.
%
% Guards: the add-on acceptance never replaces or removes an add-on it did
% not install, never writes the account's add-on folder or registry, and
% cleans up its isolated scope after a failure that follows the install.
% Assumes: RADIA_OPTUNA_MLTBX names the exact .mltbx under test and
% RADIA_OPTUNA_SOURCE_SHA its source commit. Installs happen only in
% job-owned temporary add-on folders.
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
testCase.TestData.Mltbx = string(getenv("RADIA_OPTUNA_MLTBX"));
testCase.TestData.Sha = string(getenv("RADIA_OPTUNA_SOURCE_SHA"));
assert(isfile(testCase.TestData.Mltbx), "Set RADIA_OPTUNA_MLTBX to the .mltbx under test.");
assert(~isempty(regexp(testCase.TestData.Sha, "^[0-9a-f]{40}$", "once")), ...
    "Set RADIA_OPTUNA_SOURCE_SHA to its 40-digit source commit.");
testCase.TestData.Checkout = string(fileparts(fileparts(fileparts(mfilename("fullpath")))));
% Read the account baseline once, before any test switches folders: a read
% just after a switch can see the asynchronously refreshing registry.
folder = settings().matlab.addons.InstallationFolder;
assert(~hasTemporaryValue(folder), "Start the guard self-test without an add-on folder override.");
testCase.TestData.AccountFolder = string(folder.ActiveValue);
testCase.TestData.AccountRegistry = sort(string(matlab.addons.installedAddons().Identifier));
end

function teardown(testCase)
folder = settings().matlab.addons.InstallationFolder;
verifyFalse(testCase, hasTemporaryValue(folder), "A session add-on folder override was left behind.");
verifyEqual(testCase, string(folder.ActiveValue), testCase.TestData.AccountFolder);
% The registry refreshes asynchronously after a folder-setting change.
deadline = tic;
current = sort(string(matlab.addons.installedAddons().Identifier));
while ~isequal(current, testCase.TestData.AccountRegistry) && toc(deadline) < 60
    pause(0.5);
    current = sort(string(matlab.addons.installedAddons().Identifier));
end
verifyEqual(testCase, current, testCase.TestData.AccountRegistry, "The account add-on registry changed.");
end

function testWrongIdentifierIsRefusedBeforeInstall(testCase)
verifyRefusal(testCase, @()accept(testCase, ExpectedIdentifier="00000000-0000-0000-0000-000000000000"), ...
    "expected optuna-matlab");
end

function testExistingTargetFolderIsRefusedAndKept(testCase)
root = string(tempname);
marker = fullfile(root, "Toolboxes", "optuna-matlab", "marker.txt");
mkdir(fileparts(marker));
writelines("kept", marker);
removeRoot = onCleanup(@()rmdir(root, "s"));
verifyRefusal(testCase, @()accept(testCase, InstallationRoot=root), "target folder already exists");
verifyTrue(testCase, isfile(marker), "The refusal removed a pre-existing file.");
end

function testExistingInstallIsRefusedAndStaysInstalled(testCase)
% MATLAB derives the add-on registry from the installed folders, so a real
% earlier install is the case that reaches the identifier refusal.
root = string(tempname);
mkdir(root);
folder = settings().matlab.addons.InstallationFolder;
folder.TemporaryValue = char(root);
clearFolder = onCleanup(@()clearTemporaryValue(folder));
info = matlab.addons.install(testCase.TestData.Mltbx);
identifier = string(info.Identifier(1));
clear mex
clear clearFolder
removeInstall = onCleanup(@()uninstallFrom(root, identifier));
% The account registry refreshes asynchronously after the folder switch;
% until it does, the account check would (conservatively) refuse first.
deadline = tic;
while any(string(matlab.addons.installedAddons().Identifier) == identifier) && toc(deadline) < 60
    pause(0.5);
end
files = listing(root);
verifyRefusal(testCase, @()accept(testCase, InstallationRoot=root), "already installed in this scope");
verifyTrue(testCase, isfile(fullfile(root, "Toolboxes", "optuna-matlab", "resources", "addons_core.xml")), ...
    "The refusal uninstalled an add-on it did not install.");
verifyEqual(testCase, listing(root), files, "The refusal changed the earlier install's files.");
end

function testFailureAfterInstallCleansTheIsolatedScope(testCase)
before = string({dir(tempdir).name});
verifyError(testCase, @()accept(testCase, Sha=string(repmat('0', 1, 40))), ...
    "radia:optuna:AddonAcceptance");
verifyEmpty(testCase, which("optuna_mex"), "The failed run left the add-on on the path.");
created = setdiff(string({dir(tempdir).name}), before);
for name = created
    verifyFalse(testCase, isfolder(fullfile(tempdir, name, "Toolboxes", "optuna-matlab")), ...
        "The failed run left an installed add-on folder behind.");
end
end

function testFailureAfterInstallUninstallsFromASuppliedRoot(testCase)
% A supplied root is never deleted, so only the uninstall can clean it.
root = string(tempname);
mkdir(root);
removeRoot = onCleanup(@()rmdir(root, "s"));
verifyError(testCase, @()accept(testCase, InstallationRoot=root, Sha=string(repmat('0', 1, 40))), ...
    "radia:optuna:AddonAcceptance");
verifyTrue(testCase, isfolder(root), "The acceptance deleted a supplied root.");
verifyFalse(testCase, isfolder(fullfile(root, "Toolboxes", "optuna-matlab")), ...
    "The failed run did not uninstall the add-on it installed.");
end

function testAccountCopyIsRefusedBeforeSwitching(testCase)
% Any identifier registered in this account stands in for an account copy.
registered = string(matlab.addons.installedAddons().Identifier);
verifyRefusal(testCase, @()accept(testCase, ExpectedIdentifier=registered(1)), ...
    "already installed in this account");
end

function testPartialInstallInSuppliedRootIsRemoved(testCase)
root = string(tempname);
mkdir(root);
removeRoot = onCleanup(@()rmdir(root, "s"));
failure = verifyAcceptanceError(testCase, @()accept(testCase, InstallationRoot=root, FaultInjection="install"));
verifySubstring(testCase, string(failure.message), "Injected fault after the install");
verifyTrue(testCase, isfolder(root), "The acceptance deleted a supplied root.");
verifyFalse(testCase, isfolder(fullfile(root, "Toolboxes", "optuna-matlab")), ...
    "The partial install was left behind.");
end

function testUninstallFailureStillRestoresScope(testCase)
root = string(tempname);
mkdir(root);
removeRoot = onCleanup(@()rmdir(root, "s"));
warningState = warning("off", "MATLAB:onCleanup:ErrorInFunction");
restoreWarning = onCleanup(@()warning(warningState));
failure = verifyAcceptanceError(testCase, @()accept(testCase, InstallationRoot=root, ...
    Sha=string(repmat('0', 1, 40)), FaultInjection="uninstall"));
verifySubstring(testCase, string(failure.message), "was built from", ...
    "The primary failure was replaced by a cleanup failure.");
verifyFalse(testCase, isfolder(fullfile(root, "Toolboxes", "optuna-matlab")), ...
    "The add-on folder was left behind after the uninstall failed.");
% teardown checks that the session override was cleared.
end

function failure = verifyAcceptanceError(testCase, action)
failure = MException("radia:optuna:NoError", "No error");
try
    action();
    verifyFail(testCase, "The acceptance did not fail.");
catch failure
    verifyEqual(testCase, string(failure.identifier), "radia:optuna:AddonAcceptance");
end
end

function accept(testCase, options)
arguments
    testCase
    options.InstallationRoot (1,1) string = ""
    options.ExpectedIdentifier (1,1) string = ""
    options.Sha (1,1) string = ""
    options.FaultInjection (1,1) string = ""
end
sha = options.Sha;
if strlength(sha) == 0, sha = testCase.TestData.Sha; end
run_installed_addon_acceptance(testCase.TestData.Checkout, testCase.TestData.Mltbx, sha, ...
    string(tempname), InstallationRoot=options.InstallationRoot, ...
    ExpectedIdentifier=options.ExpectedIdentifier, FaultInjection=options.FaultInjection);
end

function verifyRefusal(testCase, action, messagePart)
% Each refusal must come from its own check, not from a later one.
try
    action();
    verifyFail(testCase, "The acceptance did not refuse.");
catch failure
    verifyEqual(testCase, string(failure.identifier), "radia:optuna:AddonRefused");
    verifySubstring(testCase, string(failure.message), messagePart);
end
end

function names = listing(root)
entries = dir(fullfile(root, "**", "*"));
names = sort(string(fullfile({entries.folder}, {entries.name})));
end

function uninstallFrom(root, identifier)
folder = settings().matlab.addons.InstallationFolder;
folder.TemporaryValue = char(root);
clearFolder = onCleanup(@()clearTemporaryValue(folder));
clear mex
if isfile(fullfile(root, "Toolboxes", "optuna-matlab", "resources", "addons_core.xml"))
    % The registry refreshes asynchronously after the folder-setting change.
    deadline = tic;
    while ~any(string(matlab.addons.installedAddons().Identifier) == identifier) && toc(deadline) < 60
        pause(0.5);
    end
    matlab.addons.uninstall(identifier);
end
clear clearFolder
rmdir(root, "s");
end
