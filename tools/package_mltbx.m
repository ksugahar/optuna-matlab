function receipt = package_mltbx(packageRoot, outputFile, expectedSha)
%PACKAGE_MLTBX Package the built MATLAB tree and CPU MEX as one MATLAB add-on.
%
%   receipt = package_mltbx(packageRoot, outputFile) stages packageRoot/matlab
%   with the public native build receipt, LICENSE, NOTICE and
%   THIRD_PARTY_NOTICES.md, and writes one
%   Windows and Linux x64 .mltbx. Each MEX must match the native build
%   receipt for the expected source SHA. The optional third argument defaults
%   to GITHUB_SHA, then to the checkout's HEAD for local packaging.
%   No install, test or publication happens here.

arguments
    packageRoot (1,1) string
    outputFile (1,1) string
    expectedSha (1,1) string = ""
end

% ToolboxOptions accepts only native Windows separators after the drive colon.
packageRoot = string(fullfile(char(packageRoot)));
outputFile = string(fullfile(char(outputFile)));
version = projectVersion(packageRoot);
if expectedSha == "", expectedSha = string(getenv("GITHUB_SHA")); end
if expectedSha == "", expectedSha = strip(readGit(packageRoot,["rev-parse","HEAD"])); end
assert(~isempty(regexp(expectedSha, "^[a-f0-9]{40}$", "once")), ...
    "optuna:PackageSource", "An expected full Git commit SHA is required.");
windowsReceipt = fullfile(packageRoot, "native_build.json");
linuxReceipt = fullfile(packageRoot, "native_build_linux.json");
assert(~isfile(outputFile), "optuna:PackageOutput", ...
    "Output already exists: %s", outputFile);

stage = string(tempname);
mkdir(stage);
removeStage = onCleanup(@()rmdir(stage, "s"));
copyfile(fullfile(packageRoot, "matlab", "*"), stage);
build = checkBuild(windowsReceipt, fullfile(stage, "optuna_mex.mexw64"), "plain-msvc-mex");
linux = checkBuild(linuxReceipt, fullfile(stage, "optuna_mex.mexa64"), "plain-gcc-mex");
assert(string(build.source_sha) == expectedSha && string(linux.source_sha) == expectedSha, ...
    "optuna:PackageReceipt", "Both native build receipts must name the expected source commit.");
checkStagedSource(packageRoot, stage, expectedSha);
readme = fileread(fullfile(packageRoot, "README.md"), Encoding="UTF-8");
readme = regexprep(readme, '(\]\()matlab/doc/([^()\r\n]+\.png\))', '$1doc/$2');
writeReadme(fullfile(stage, "README.md"), readme);
guideSource = fullfile(stage, "doc", "GettingStartedSource.m");
guide = fullfile(stage, "doc", "GettingStarted.mlx");
matlab.internal.liveeditor.openAndSave(char(guideSource), char(guide));
matlab.internal.liveeditor.executeAndSave(char(guide));
copyfile(windowsReceipt, fullfile(stage, "optuna_native_build.json"));
copyfile(linuxReceipt, fullfile(stage, "optuna_native_build_linux.json"));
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
    "Windows x64, Linux x64 and MATLAB Online. Native Random/TPE/CMA-ES/NSGA-II/III, GP (Matérn-5/2 ARD), QMC, pruners, importance, terminators and figures run without Python. " + ...
    "Storage bridges, integrations and the optional upstream-python GP backend use Python 3.12 with pinned Optuna.";
options.MinimumMatlabRelease = "R2026a";
options.SupportedPlatforms = struct("Win64", true, "Glnxa64", true, ...
    "Mac", false, "MatlabOnline", true);
options.ToolboxGettingStartedGuide = guide;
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
    "linux_mex_sha256", string(linux.mex_sha256), "mltbx", string(outputFile), "mltbx_sha256", fileSha256(outputFile));
end

function checkStagedSource(packageRoot, stage, expectedSha)
assert(strip(readGit(packageRoot, ["rev-parse", expectedSha+"^{commit}"])) == expectedSha, ...
    "optuna:PackageSource", "The expected SHA must identify a commit.");
manifest = readGit(packageRoot, ["ls-tree", "-r", "--full-tree", expectedSha, "--", "matlab"]);
entries = regexp(char(manifest), '(?m)^100[0-9]{3} blob ([a-f0-9]{40})\tmatlab/(.+)\r?$', 'tokens');
assert(~isempty(entries) && numel(entries) == numel(splitlines(strip(manifest))), ...
    "optuna:PackageSource", "The commit has an empty or unsupported MATLAB file manifest.");
paths = strings(numel(entries),1);
for i = 1:numel(entries)
    path = string(entries{i}{2});
    paths(i) = path;
    stagedFile = fullfile(stage, path);
    assert(isfile(stagedFile), "optuna:PackageSource", "Missing staged MATLAB file %s.", path);
    bytes = readBytes(stagedFile);
    engine = java.security.MessageDigest.getInstance("SHA-1");
    engine.update([uint8(sprintf('blob %d',numel(bytes))),uint8(0)]);
    engine.update(bytes);
    assert(digestHex(engine) == string(entries{i}{1}), ...
        "optuna:PackageSource", "Staged MATLAB file %s differs from the expected commit.", path);
end
files = dir(fullfile(stage, "**", "*"));
files = files(~[files.isdir]);
staged = replace(extractAfter(fullfile(string({files.folder}),string({files.name})), ...
    strlength(stage)+1),filesep,"/");
staged = setdiff(staged,["optuna_mex.mexw64","optuna_mex.mexa64"]);
assert(isequal(sort(staged(:)),sort(paths)), ...
    "optuna:PackageSource", "Staged MATLAB files differ from the expected manifest.");
end

function output = readGit(packageRoot, args)
command = java.util.ArrayList();
for arg = ["git", "-c", "core.quotePath=false", "-C", packageRoot, args]
    command.add(char(arg));
end
builder = java.lang.ProcessBuilder(command);
builder.redirectErrorStream(true);
process = builder.start();
scanner = java.util.Scanner(process.getInputStream(), "UTF-8");
closeScanner = onCleanup(@()scanner.close());
scanner.useDelimiter('\A');
output = "";
if scanner.hasNext(), output = string(scanner.next()); end
assert(process.waitFor() == 0, "optuna:PackageSource", "Git failed: %s", output);
end

function writeReadme(path, readme)
fileId = fopen(path, "wb");
assert(fileId >= 0, "optuna:PackageDocumentation", "Cannot write the staged README.");
closeFile = onCleanup(@()fclose(fileId));
bytes = unicode2native(readme, "UTF-8");
assert(fwrite(fileId, bytes, "uint8") == numel(bytes), "optuna:PackageDocumentation", ...
    "Cannot write the complete staged README.");
end

function build = checkBuild(receiptFile, mexFile, wrapper)
assert(isfile(receiptFile), "optuna:PackageReceipt", "Missing native build receipt: %s", receiptFile);
build = jsondecode(fileread(receiptFile));
assert(isfile(mexFile) && fileSha256(mexFile) == string(build.mex_sha256), "optuna:PackageMex", ...
    "Missing MEX or hash mismatch: %s", mexFile);
assert(string(build.build_route) == "host-cxx-shared-library" && string(build.wrapper) == wrapper, ...
    "optuna:PackageRoute", "Unapproved native build route.");
end

function version = projectVersion(packageRoot)
text = fileread(fullfile(packageRoot, "pyproject.toml"));
tokens = regexp(text, '(?m)^version\s*=\s*"([0-9]+(?:\.[0-9]+){2})"\s*$', "tokens", "once");
assert(~isempty(tokens), "optuna:PackageVersion", "Cannot read the project version.");
version = string(tokens{1});
end

function value = fileSha256(path)
engine = java.security.MessageDigest.getInstance("SHA-256");
engine.update(readBytes(path));
value = digestHex(engine);
end

function bytes = readBytes(path)
fileId = fopen(path, "rb");
assert(fileId >= 0, "optuna:PackageHash", "Cannot read %s", path);
closeFile = onCleanup(@()fclose(fileId));
bytes = fread(fileId, Inf, "*uint8");
end

function value = digestHex(engine)
value = lower(string(reshape(dec2hex(typecast(engine.digest(), "uint8"), 2).', 1, [])));
end
