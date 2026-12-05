function generate_motpe_pareto_image(outputFolder)
%GENERATE_MOTPE_PARETO_IMAGE Render the seeded study using the installed Linux add-on.
arguments
    outputFolder (1,1) string
end

addons = matlab.addons.installedAddons;
assert(nnz(string(addons.Identifier) == optuna.internal.addonIdentifier() & addons.Enabled) == 1, ...
    "Enable exactly one installed optuna-matlab add-on.");
mexFiles = string(which("optuna_mex", "-all"));
assert(numel(mexFiles) == 1 && endsWith(mexFiles(1), filesep + "optuna_mex.mexa64"), ...
    "Expected exactly one Linux optuna_mex on the MATLAB path.");
installedRoot = settings().matlab.addons.InstallationFolder.ActiveValue;
installedRoot = string(java.io.File(char(installedRoot)).getCanonicalPath());
payload = string(java.io.File(fileparts(char(mexFiles(1)))).getCanonicalPath());
assert(startsWith(payload, installedRoot + filesep), ...
    "optuna_mex must resolve inside the add-on installation folder.");
build = jsondecode(fileread(fullfile(payload, "optuna_native_build_linux.json")));
assert(string(build.mex_sha256) == sha256(mexFiles(1)), ...
    "The installed MEX differs from its build receipt.");
expectedSource = string(getenv("GITHUB_SHA"));
assert(strlength(expectedSource) == 0 || string(build.source_sha) == expectedSource, ...
    "The installed MEX was built from a different source commit.");

seed = 20261205;
trialBudget = 80;
study = optuna.create_study(directions=["minimize","minimize"], ...
    sampler=optuna.TPESampler(Seed=seed));
study.optimize(@objectives, trialBudget);
trials = study.get_trials();
complete = study.trials("COMPLETE");
front = study.best_trials;
assert(numel(trials) == trialBudget && height(complete) == trialBudget && ~isempty(front), ...
    "Expected every trial to complete and a nonempty Pareto front.");
values = reshape([trials.Values], 2, []).';
pareto = reshape([front.Values], 2, []).';
assert(all(isfinite([values; pareto]), "all"), "Nonfinite objective values.");

dominated = false(size(pareto,1), 1);
distances = zeros(size(dominated));
for i = 1:size(pareto,1)
    point = pareto(i,:);
    dominated(i) = any(all(values <= point, 2) & any(values < point, 2));
    distances(i) = distanceToFront(point);
end

fig = figure(Visible="off", Color="white", Units="pixels", Position=[100 100 900 590]);
figureCleanup = onCleanup(@()close(fig));
ax = axes(fig);
hold(ax, "on");
allPoints = scatter(ax, values(:,1), values(:,2), 34, [0.75 0.78 0.81], "filled");
paretoPoints = scatter(ax, pareto(:,1), pareto(:,2), 42, [0.03 0.35 0.65], "filled");
x = linspace(0, 2, 401);
analytic = plot(ax, x.^2, (x-2).^2, Color=[0.75 0.27 0.12], LineWidth=1.8);
xlabel(ax, "f_1");
ylabel(ax, "f_2");
title(ax, sprintf("Multi-objective TPE (%d trials)", numel(trials)));
ax.FontSize = 14;
xlim(ax, [-0.2, ceil(max(values(:,1)))]);
ylim(ax, [-0.2, ceil(max(values(:,2)))]);
grid(ax, "on");
box(ax, "on");
key = legend(ax, [allPoints paretoPoints analytic], ...
    ["All trials", "Pareto trials", "Analytic front"], FontSize=12);
% Reserve room for the labels on the headless renderer.
key.Units = "normalized";
key.Position = [0.66 0.75 0.23 0.16];

if ~isfolder(outputFolder)
    mkdir(outputFolder);
end
imageFile = fullfile(outputFolder, "motpe-pareto-front.png");
exportgraphics(ax, imageFile, Resolution=90, BackgroundColor="white");
stripPngMetadata(imageFile);
receipt = struct(source_sha=string(build.source_sha), matlab_version=string(version), ...
    mex_sha256=string(build.mex_sha256), seed=seed, trials=numel(trials), ...
    complete=height(complete), pareto_count=size(pareto,1), ...
    dominated_pareto_count=nnz(dominated), max_front_distance=max(distances), ...
    trial_objectives=values, pareto_objectives=pareto, png_sha256=sha256(imageFile));
writelines(string(jsonencode(receipt, PrettyPrint=true)), fullfile(outputFolder, "result.json"));
assert(~any(dominated), "A Pareto point is dominated by another trial.");
end

function values = objectives(trial)
x = trial.suggest_float("x", -1, 3);
y = trial.suggest_float("y", -1, 1);
values = [x^2 + y^2, (x-2)^2 + y^2];
end

function distance = distanceToFront(point)
% Minimize squared Euclidean distance to [x^2, (x-2)^2] on [0, 2].
stationary = roots([2, -6, 12-sum(point), 2*point(2)-8]);
x = real(stationary(imag(stationary) == 0));
x = [0; 2; x(x > 0 & x < 2)];
distance = min(hypot(x.^2-point(1), (x-2).^2-point(2)));
end

function stripPngMetadata(file)
% Preserve the image and its color information while removing free-form metadata.
bytes = readBytes(file);
keep = true(size(bytes));
offset = 9;  % Skip the eight-byte PNG signature.
while offset <= numel(bytes)
    length = [16777216 65536 256 1] * double(bytes(offset:offset+3));
    kind = string(char(bytes(offset+4:offset+7).'));
    last = offset + length + 11;  % Length, type, payload, and CRC.
    if any(kind == ["tEXt", "zTXt", "iTXt", "eXIf", "tIME"])
        keep(offset:last) = false;
    end
    offset = last + 1;
end
fid = fopen(file, "wb");
assert(fid >= 0, "Cannot write the rendered PNG.");
cleanup = onCleanup(@()fclose(fid));
assert(fwrite(fid, bytes(keep), "uint8") == nnz(keep), "Could not write the complete PNG.");
end

function hash = sha256(file)
digest = java.security.MessageDigest.getInstance("SHA-256");
digest.update(typecast(readBytes(file), "int8"));
hash = lower(string(reshape(dec2hex(typecast(digest.digest(), "uint8"), 2).', 1, [])));
end

function bytes = readBytes(file)
fid = fopen(file, "rb");
assert(fid >= 0, "Cannot read the file: %s", file);
cleanup = onCleanup(@()fclose(fid));
bytes = fread(fid, Inf, "*uint8");
end
