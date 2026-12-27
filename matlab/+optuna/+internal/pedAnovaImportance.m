function [names, scores] = pedAnovaImportance(study, numbers, losses, options)
%PEDANOVAIMPORTANCE Conditional PED-ANOVA, following the pinned Optuna release.
% Upstream Optuna is by Preferred Networks, Inc. This is an unofficial port.
if ~(0 < options.target_quantile && options.target_quantile < ...
        options.region_quantile && options.region_quantile <= 1)
    error("optuna:ImportanceQuantiles", ...
        "Require 0 < target_quantile < region_quantile <= 1.");
end
rows = study.ParamTable(ismember(study.ParamTable.TrialNumber, numbers), :);
names = options.params(:);
if isempty(names)
    names = unique(rows.Name);
elseif ~all(ismember(names, rows.Name))
    error("optuna:ImportanceParameters", ...
        "Each specified parameter must appear in a completed trial.");
end
names = unique(names, "stable");
scores = zeros(size(names));
finite = all(isfinite(losses),2);
numbers = numbers(finite);
losses = losses(finite,:);
if numel(numbers) <= 1
    return
end
target = quantileMask(losses, options.target_quantile, study.Directions);
region = quantileMask(losses, options.region_quantile, study.Directions);
targetCount = nnz(target);
regionCount = nnz(region);
rows = rows(ismember(rows.TrialNumber, numbers(region)), :);
for p = 1:numel(names)
    parameter = rows(rows.Name == names(p), :);
    specs = cell(height(parameter), 1);
    group = zeros(height(parameter), 1);
    groupCount = 0;
    for r = 1:height(parameter)
        spec = optuna.internal.DistributionCodec.decode( ...
            parameter.Kind(r), parameter.Distribution(r));
        g = 1;
        while g <= groupCount && ...
                ~optuna.internal.DistributionCodec.equivalent(specs{g}, spec)
            g = g + 1;
        end
        if g > groupCount
            groupCount = g;
            specs{g} = spec;
        end
        group(r) = g;
    end
    for g = 1:groupCount
        subset = parameter(group == g, :);
        top = ismember(subset.TrialNumber, numbers(target));
        if height(subset) < 2 || ~any(top)
            continue
        end
        [indices, count] = gridIndices(subset, specs{g});
        if count <= 1
            continue
        end
        pdfTop = gridDensity(indices(top), count, specs{g}.kind) + 1e-12;
        if options.evaluate_on_local
            pdfRegion = gridDensity(indices, count, specs{g}.kind) + 1e-12;
        else
            pdfRegion = ones(count, 1) / count;
        end
        divergence = sum(pdfRegion .* (pdfTop ./ pdfRegion - 1).^2);
        scores(p) = scores(p) + (nnz(top) / targetCount)^2 / ...
            (height(subset) / regionCount) * divergence;
    end
end
scores = scores * (targetCount / regionCount)^2;
end

function keep = quantileMask(losses, quantile, directions)
count = ceil(quantile*size(losses,1));
if count == size(losses,1)
    keep = true(count,1);
elseif size(losses,2)>1
    keep = optuna.internal.ParetoSupport.selectByParetoHV(losses,directions,count);
else
    ordered = sort(losses);
    keep = losses <= ordered(count);
end
end

function [indices, count] = gridIndices(rows, spec)
if spec.kind == "categorical"
    choices = optuna.internal.DistributionCodec.choiceTokens(spec.choices);
    count = numel(choices);
    indices = zeros(height(rows), 1);
    for r = 1:height(rows)
        value = rows.ValueNumeric(r);
        if isnan(value)
            value = jsondecode(rows.ValueText(r));
        end
        token = optuna.internal.DistributionCodec.choiceToken(value);
        index = find(choices == token, 1);
        if isempty(index)
            error("optuna:ImportanceParameter", ...
                "A categorical observation is absent from its distribution.");
        end
        indices(r) = index;
    end
    return
end
count = 50;
low = spec.low;
high = spec.high;
values = rows.ValueNumeric;
if spec.log
    if spec.kind == "integer"
        count = min(count, ceil(log(high-low+1)/log(2)) + 1);
    end
    low = log(low);
    high = log(high);
    values = log(values);
elseif isfinite(spec.step)
    count = min(count, round((high-low)/spec.step) + 1);
end
if high == low || count == 1
    count = 1;
    indices = ones(height(rows), 1);
    return
end
step = (high-low)/(count-1);
indices = max(0, min(count-1, ceil((values-low)/step - 0.5))) + 1;
end

function pdf = gridDensity(indices, count, kind)
counts = accumarray(indices, 1, [count, 1]);
observations = find(counts) - 1;
weights = counts(observations + 1);
total = sum(weights);
grid = (0:count-1).';
if kind == "categorical"
    regularizer = 1 / (numel(weights) + 1);
    kernels = (double(grid == observations.') + regularizer) / ...
        (1 + count * regularizer);
    pdf = (kernels * weights + 1/count) / (total + 1);
    return
end
cumulative = cumsum(weights);
first = find(cumulative >= floor(total/4), 1);
third = find(cumulative > floor(total*3/4), 1);
spread = (observations(third) - observations(first)) / 1.34;
meanValue = sum(observations.*weights) / total;
deviation = sqrt(sum((observations-meanValue).^2.*weights) / max(1,total-1));
sigma = max(0.5/1.64, 1.059 * min(spread,deviation) * total^-0.2);
mu = [observations; (count-1)/2].';
scale = [repmat(sigma,1,numel(weights)), count];
kernels = gaussianMass((grid-0.5-mu)./scale, (grid+0.5-mu)./scale);
area = gaussianMass((-0.5-mu)./scale, (count-0.5-mu)./scale);
pdf = (kernels./area) * [weights; 1] / (total + 1);
end

function mass = gaussianMass(low, high)
tail = low > 0;
mass = (erfc(-high/sqrt(2))-erfc(-low/sqrt(2))) / 2;
mass(tail) = (erfc(low(tail)/sqrt(2))-erfc(high(tail)/sqrt(2))) / 2;
end
