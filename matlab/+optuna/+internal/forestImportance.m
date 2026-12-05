function [names, scores] = forestImportance(study, numbers, targets, options, fanova)
%FORESTIMPORTANCE Pinned Optuna search-space encoding, MDI and fANOVA.
rows = study.ParamTable(ismember(study.ParamTable.TrialNumber,numbers),:);
requested = options.params(:);
names = unique(rows.Name);
if ~isempty(requested)
    names = unique(requested);
end
present = false(numel(numbers),numel(names));
for p = 1:numel(names)
    present(:,p) = ismember(numbers, rows.TrialNumber(rows.Name == names(p)));
end
if ~isempty(requested)
    keep = all(present,2);
    if ~any(keep)
        error("optuna:ImportanceParameters", ...
            "A completed trial must contain all specified parameters.");
    end
    numbers = numbers(keep);
    targets = targets(keep);
end
columns = cell(numel(names),1);
bounds = cell(numel(names),1);
valid = false(numel(names),1);
for p = 1:numel(names)
    parameter = rows(rows.Name == names(p) & ismember(rows.TrialNumber,numbers),:);
    if height(parameter) ~= numel(numbers)
        continue
    end
    spec = optuna.internal.DistributionCodec.decode( ...
        parameter.Kind(1), parameter.Distribution(1));
    same = true;
    for r = 2:height(parameter)
        other = optuna.internal.DistributionCodec.decode( ...
            parameter.Kind(r), parameter.Distribution(r));
        if ~optuna.internal.DistributionCodec.equivalent(spec,other)
            same = false;
            break
        end
    end
    if ~same
        if ~isempty(requested)
            error("optuna:ImportanceParameters", ...
                "Specified parameters must have consistent distributions.");
        end
        continue
    end
    valid(p) = true;
    [~, index] = ismember(numbers,parameter.TrialNumber);
    parameter = parameter(index,:);
    if spec.kind == "categorical"
        choices = optuna.internal.DistributionCodec.choiceTokens(spec.choices);
        if fanova && numel(choices) == 1
            continue
        end
        encoded = zeros(numel(numbers),numel(choices));
        for r = 1:height(parameter)
            value = parameter.ValueNumeric(r);
            if isnan(value)
                value = jsondecode(parameter.ValueText(r));
            end
            token = optuna.internal.DistributionCodec.choiceToken(value);
            choice = find(choices == token,1);
            if isempty(choice)
                error("optuna:ImportanceParameter", ...
                    "A categorical observation is absent from its distribution.");
            end
            encoded(r,choice) = 1;
        end
        columns{p} = encoded;
        bounds{p} = repmat([0,1],numel(choices),1);
    elseif ~fanova || spec.low ~= spec.high
        columns{p} = parameter.ValueNumeric;
        bounds{p} = [spec.low,spec.high];
    end
end
names = names(valid);
columns = columns(valid);
bounds = bounds(valid);
scores = zeros(numel(names),1);
finite = isfinite(targets);
widths = cellfun(@(c)size(c,2),columns);
if nnz(finite) <= 1 || ~any(widths)
    return
end
x = [columns{:}];
trees = optuna.internal.importanceForest(x(finite,:),targets(finite), ...
    options.seed,options.n_trees,options.max_depth);
coordinates = repelem((1:numel(names)).',widths);
if fanova
    limits = vertcat(bounds{:});
    byTree = zeros(numel(names),numel(trees));
    used = 0;
    for t = 1:numel(trees)
        [fractions, variance] = marginalFractions(trees{t},limits,coordinates,numel(names));
        if variance > 0
            used = used + 1;
            byTree(:,used) = fractions;
        end
    end
    if used == 0
        error("optuna:ImportanceVariance","Encountered zero total variance in all trees.");
    end
    for p = 1:numel(names)
        scores(p) = pairwiseSum(byTree(p,1:used))/used;
    end
else
    featureCount = size(x,2);
    featureSum = zeros(featureCount,1);
    fittedTrees = 0;
    for t = 1:numel(trees)
        tree = trees{t};
        if size(tree,1) == 1
            continue
        end
        mdi = zeros(featureCount,1);
        for j = reshape(find(tree(:,1)>0),1,[])
            feature = tree(j,1);
            a = tree(j,3);
            b = tree(j,4);
            mdi(feature) = mdi(feature) + (tree(j,6)*tree(j,7) ...
                - tree(a,6)*tree(a,7) - tree(b,6)*tree(b,7));
        end
        mdi = mdi./tree(1,6);
        total = pairwiseSum(mdi);
        if total > 0
            mdi = mdi./total;
        end
        featureSum = featureSum + mdi;
        fittedTrees = fittedTrees + 1;
    end
    if fittedTrees > 0
        featureMean = featureSum./fittedTrees;
        featureScores = featureMean./pairwiseSum(featureMean);
        for f = 1:featureCount
            p = coordinates(f);
            scores(p) = scores(p)+featureScores(f);
        end
    end
    if ~isempty(requested) && numel(requested) == numel(names)
        % Optuna associates MDI scores with the supplied parameter order.
        names = requested;
    end
end
end

function [result, variance] = marginalFractions(tree, limits, coordinates, count)
nodes = size(tree,1);
dims = size(limits,1);
lower = zeros(nodes,dims);
upper = zeros(nodes,dims);
lower(1,:) = limits(:,1).';
upper(1,:) = limits(:,2).';
splits = find(tree(:,1)>0).';
for j = splits
    f = tree(j,1);
    a = tree(j,3);
    b = tree(j,4);
    lower([a,b],:) = repmat(lower(j,:),2,1);
    upper([a,b],:) = repmat(upper(j,:),2,1);
    upper(a,f) = tree(j,2);
    lower(b,f) = tree(j,2);
end
leaf = tree(:,1)==0;
means = tree(:,5);
volumes = prod(upper-lower,2);
active = false(nodes,dims);
for j = fliplr(splits)
    a = tree(j,3);
    b = tree(j,4);
    volumes(j) = volumes(a)+volumes(b);
    means(j) = (means(a)*volumes(a)+means(b)*volumes(b))/volumes(j);
    active(j,:) = active(a,:) | active(b,:);
    active(j,tree(j,1)) = true;
end
variance = weightedVariance(means(leaf),volumes(leaf));
result = zeros(count,1);
if variance <= 0
    return
end
for p = 1:count
    selected = find(coordinates==p).';
    if isempty(selected)
        continue
    end
    cuts = cell(numel(selected),1);
    sizes = zeros(numel(selected),1);
    for k = 1:numel(selected)
        f = selected(k);
        thresholds = unique(tree(tree(:,1)==f,2));
        cuts{k} = [limits(f,1); thresholds; limits(f,2)];
        sizes(k) = numel(thresholds)+1;
    end
    predicted = zeros(prod(sizes),1);
    weight = zeros(size(predicted));
    for point = 1:numel(predicted)
        code = point-1;
        sample = NaN(1,dims);
        cellWidths = zeros(1,numel(selected));
        for k = numel(selected):-1:1
            f = selected(k);
            bin = mod(code,sizes(k))+1;
            code = floor(code/sizes(k));
            low = cuts{k}(bin);
            high = cuts{k}(bin+1);
            sample(f) = (low+high)/2;
            cellWidths(k) = high-low;
        end
        stack = zeros(nodes,1);
        stack(1) = 1;
        pending = 1;
        representatives = zeros(nodes,1);
        n = 0;
        while pending > 0
            j = stack(pending);
            pending = pending-1;
            f = tree(j,1);
            if f > 0 && isfinite(sample(f))
                pending = pending+1;
                if sample(f) <= tree(j,2)
                    stack(pending) = tree(j,3);
                else
                    stack(pending) = tree(j,4);
                end
            elseif f > 0 && any(active(j,selected))
                stack(pending+1:pending+2) = tree(j,3:4);
                pending = pending+2;
            else
                n = n+1;
                representatives(n) = j;
            end
        end
        representatives = representatives(1:n);
        widths = upper(representatives,selected)-lower(representatives,selected);
        partial = volumes(representatives)./prod(widths,2);
        density = pairwiseSum(partial);
        predicted(point) = pairwiseSum(means(representatives).*partial)/density;
        weight(point) = density*prod(cellWidths);
    end
    result(p) = max(0,weightedVariance(predicted,weight))/variance;
end
end

function value = weightedVariance(values, weights)
total = pairwiseSum(weights);
average = pairwiseSum(values.*weights)/total;
residual = values-average;
value = pairwiseSum((residual.*residual).*weights)/total;
end

function total = pairwiseSum(values)
% Match NumPy's contiguous float64 reduction in fANOVA.
n = numel(values);
if n < 8
    total = 0;
    for k = 1:n
        total = total+values(k);
    end
elseif n <= 128
    carries = values(1:8);
    width = n-mod(n,8);
    for k = 9:8:width
        carries = carries+values(k:k+7);
    end
    total = ((carries(1)+carries(2))+(carries(3)+carries(4))) + ...
        ((carries(5)+carries(6))+(carries(7)+carries(8)));
    for k = width+1:n
        total = total+values(k);
    end
else
    middle = 8*floor(n/16);
    total = pairwiseSum(values(1:middle))+pairwiseSum(values(middle+1:end));
end
end
