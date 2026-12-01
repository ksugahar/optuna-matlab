function receipt = package_mltbx(packageRoot, outputFile)
%PACKAGE_MLTBX Package the built MATLAB tree and CPU MEX as one MATLAB add-on.
%
%   receipt = package_mltbx(packageRoot, outputFile) stages packageRoot/matlab
%   with the public native build receipt, LICENSE, NOTICE and
%   THIRD_PARTY_NOTICES.md, and writes one
%   Windows x64 .mltbx. The MEX must already be built from this exact checkout
%   (tools/build_native.ps1); the staged MEX must match the receipt hash.
%   No install, test or publication happens here.

arguments
    packageRoot (1,1) string
    outputFile (1,1) string
end

% ToolboxOptions accepts only native Windows separators after the drive colon.
packageRoot = string(fullfile(char(packageRoot)));
outputFile = string(fullfile(char(outputFile)));
version = projectVersion(packageRoot);
receiptFile = fullfile(packageRoot, "native_build.json");
assert(isfile(receiptFile), "optuna:PackageReceipt", ...
    "Missing native build receipt: %s", receiptFile);
build = jsondecode(fileread(receiptFile));
mexFile = fullfile(packageRoot, "matlab", "optuna_mex.mexw64");
assert(isfile(mexFile), "optuna:PackageMex", "Missing built MEX: %s", mexFile);
assert(fileSha256(mexFile) == string(build.mex_sha256), "optuna:PackageMex", ...
    "The built MEX differs from its native build receipt.");
assert(string(build.build_route) == "host-cxx-shared-library" && ...
    string(build.wrapper) == "plain-msvc-mex", "optuna:PackageRoute", ...
    "Unapproved native build route.");
assert(~isfile(outputFile), "optuna:PackageOutput", ...
    "Output already exists: %s", outputFile);

stage = string(tempname);
mkdir(stage);
removeStage = onCleanup(@()rmdir(stage, "s"));
copyfile(fullfile(packageRoot, "matlab", "*"), stage);
copyfile(receiptFile, fullfile(stage, "optuna_native_build.json"));
copyfile(fullfile(packageRoot, "upstream.json"), ...
    fullfile(stage, "upstream.json"));
copyfile(fullfile(packageRoot, "LICENSE"), fullfile(stage, "LICENSE"));
copyfile(fullfile(packageRoot, "NOTICE"), fullfile(stage, "NOTICE"));
copyfile(fullfile(packageRoot, "THIRD_PARTY_NOTICES.md"), ...
    fullfile(stage, "THIRD_PARTY_NOTICES.md"));

options = matlab.addons.toolbox.ToolboxOptions(stage, optuna.internal.addonIdentifier());
options.ToolboxName = "optuna-matlab";
options.ToolboxVersion = version;
options.AuthorName = "optuna-matlab contributors";
options.Summary = "Unofficial MATLAB/Simulink port of Optuna (developed by Preferred Networks, Inc.)";
options.Description = options.Summary + ". Tested against the pinned upstream release. " + ...
    "Windows x64; native Random/TPE/CMA-ES/NSGA-II/III, unscrambled QMC and pruners run without Python. " + ...
    "GP, scrambled QMC, importance, storage bridges and upstream visualization use Python 3.12 with pinned Optuna.";
options.MinimumMatlabRelease = "R2026a";
options.SupportedPlatforms = struct("Win64", true, "Glnxa64", false, ...
    "Mac", false, "MatlabOnline", false);
options.ToolboxGettingStartedGuide = fullfile(stage, "doc", "GettingStarted.mlx");
options.ToolboxImageFile = fullfile(stage, "doc", "toolbox-preview.png");
assert(isfile(options.ToolboxGettingStartedGuide) && isfile(options.ToolboxImageFile), ...
    "optuna:PackageDocumentation", "The Getting Started guide and toolbox image are required.");
options.ToolboxMatlabPath = [stage, fullfile(stage, "examples")];
options.OutputFile = outputFile;
matlab.addons.toolbox.packageToolbox(options);
assert(isfile(outputFile), "optuna:PackageOutput", "Packaging produced no file.");

receipt = struct("schema", "optuna.mltbx-package.v1", ...
    "version", version, "identifier", optuna.internal.addonIdentifier(), ...
    "source_sha", string(build.source_sha), "mex_sha256", string(build.mex_sha256), ...
    "mltbx", string(outputFile), "mltbx_sha256", fileSha256(outputFile));
end

function version = projectVersion(packageRoot)
text = fileread(fullfile(packageRoot, "pyproject.toml"));
tokens = regexp(text, '(?m)^version\s*=\s*"([0-9]+(?:\.[0-9]+){2,3})"\s*$', "tokens", "once");
assert(~isempty(tokens), "optuna:PackageVersion", "Cannot read the project version.");
version = string(tokens{1});
end

function value = fileSha256(path)
fileId = fopen(path, "r");
assert(fileId >= 0, "optuna:PackageHash", "Cannot read %s", path);
closeFile = onCleanup(@()fclose(fileId));
bytes = fread(fileId, Inf, "*uint8");
engine = java.security.MessageDigest.getInstance("SHA-256");
engine.update(bytes);
value = lower(string(reshape(dec2hex(typecast(engine.digest(), "uint8"), 2).', 1, [])));
end
