function trees = importanceForest(x, y, seed, treeCount, maxDepth)
%IMPORTANCEFOREST Dense squared-error trees for the pinned Optuna release importance.
% Reproduces the scikit-learn 1.9.1 forest's default bootstrap and splitter.
% BSD 3-Clause License
%
% Copyright (c) 2007-2026 The scikit-learn developers.
% All rights reserved.
%
% Redistribution and use in source and binary forms, with or without
% modification, are permitted provided that the following conditions are met:
%
% * Redistributions of source code must retain the above copyright notice, this
%   list of conditions and the following disclaimer.
%
% * Redistributions in binary form must reproduce the above copyright notice,
%   this list of conditions and the following disclaimer in the documentation
%   and/or other materials provided with the distribution.
%
% * Neither the name of the copyright holder nor the names of its
%   contributors may be used to endorse or promote products derived from
%   this software without specific prior written permission.
%
% THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
% AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
% IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
% DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
% FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
% DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
% SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
% CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,

x = single(x);
if any(~isfinite(x), "all")
    error("optuna:ImportanceParameter", "Tree inputs must be finite in single precision.");
end
[n, p] = size(x);
random = optuna.internal.NumpyRandomState(seed);
treeSeeds = random.randi(2147483647, treeCount, 1) - 1;
trees = cell(treeCount, 1);
for t = 1:treeCount
    bootstrap = optuna.internal.NumpyRandomState(treeSeeds(t));
    draws = bootstrap.randi(n, n, 1);
    weights = accumarray(draws, 1, [n, 1]);
    splitter = optuna.internal.NumpyRandomState(treeSeeds(t));
    splitState = uint32(splitter.randi(2147483647) - 1);
    order = find(weights > 0);
    features = 1:p;
    constants = zeros(1, p);
    capacity = 2*numel(order)-1;
    tree = zeros(capacity, 7);
    next = 0;
    build(1, numel(order), 0, 0, NaN);
    trees{t} = tree(1:next,:);
end

    function node = build(lo, hi, depth, known, impurity)
        next = next + 1;
        node = next;
        total = 0;
        square = 0;
        weight = 0;
        for at = lo:hi
            row = order(at);
            w = weights(row);
            total = total + w*y(row);
            square = square + (w*y(row))*y(row);
            weight = weight + w;
        end
        value = total/weight;
        if isnan(impurity)
            impurity = square/weight - value*value;
        end
        tree(node,5:7) = [value, weight, impurity];
        if lo == hi || depth >= maxDepth || impurity <= eps
            return
        end
        bestFeature = 0;
        bestScore = -Inf;
        leaf = p;
        found = 0;
        drawn = 0;
        while leaf > known + found
            if splitState == 0
                splitState = uint32(1);
            end
            splitState = bitxor(splitState, bitshift(splitState,13));
            splitState = bitxor(splitState, bitshift(splitState,-17));
            splitState = bitxor(splitState, bitshift(splitState,5));
            draw = double(bitand(splitState, uint32(2147483647)));
            slot = drawn + mod(draw, leaf-found-drawn) + 1;
            if slot <= known
                drawn = drawn + 1;
                features([slot, drawn]) = features([drawn, slot]);
                continue
            end
            slot = slot + found;
            feature = features(slot);
            order(lo:hi) = splitSort(order(lo:hi), x(:,feature));
            values = x(order(lo:hi),feature);
            if values(end) <= values(1) + single(1e-7)
                found = found + 1;
                fixed = known + found;
                features([slot, fixed]) = features([fixed, slot]);
                continue
            end
            features([slot,leaf]) = features([leaf,slot]);
            leaf = leaf-1;
            left = 0;
            leftWeight = 0;
            previous = lo-1;
            cuts = find(values(2:end) > values(1:end-1) + single(1e-7));
            for cutoff = reshape(cuts,1,[])
                cut = lo + cutoff - 1;
                [left,leftWeight] = cumulative(cut,previous,left,leftWeight, ...
                    hi,total,weight);
                previous = cut;
                right = total-left;
                score = left*left/leftWeight + right*right/(weight-leftWeight);
                if score > bestScore
                    bestScore = score;
                    bestFeature = feature;
                    bestThreshold = double(values(cutoff))/2 + double(values(cutoff+1))/2;
                end
            end
        end
        features(1:known) = constants(1:known);
        constants(known+1:known+found) = features(known+1:known+found);
        if bestFeature == 0
            return
        end
        a = lo;
        b = hi;
        while a <= b
            if double(x(order(a),bestFeature)) <= bestThreshold
                a = a + 1;
            else
                order([a,b]) = order([b,a]);
                b = b - 1;
            end
        end
        [left,leftWeight] = cumulative(b,lo-1,0,0,hi,total,weight);
        leftSquare = 0;
        for at = lo:b
            row = order(at);
            leftSquare = leftSquare + (weights(row)*y(row))*y(row);
        end
        rightWeight = weight-leftWeight;
        leftMean = left/leftWeight;
        rightMean = (total-left)/rightWeight;
        leftImpurity = leftSquare/leftWeight - leftMean*leftMean;
        rightImpurity = (square-leftSquare)/rightWeight - rightMean*rightMean;
        improvement = weight/n * (impurity - rightWeight/weight*rightImpurity ...
            - leftWeight/weight*leftImpurity);
        if improvement + eps < 0
            return
        end
        leftNode = build(lo,b,depth+1,known+found,leftImpurity);
        rightNode = build(a,hi,depth+1,known+found,rightImpurity);
        tree(node,1:4) = [bestFeature,bestThreshold,leftNode,rightNode];
    end

    function [left,leftWeight] = cumulative(cut,previous,left,leftWeight,hi,total,weight)
        if cut-previous <= hi-cut
            for at = previous+1:cut
                row = order(at);
                left = left + weights(row)*y(row);
                leftWeight = leftWeight + weights(row);
            end
        else
            left = total;
            leftWeight = weight;
            for at = hi:-1:cut+1
                row = order(at);
                left = left - weights(row)*y(row);
                leftWeight = leftWeight - weights(row);
            end
        end
    end
end

function rows = splitSort(rows, values)
% CART's three-way introsort preserves a specific summation order at ties.
rows = introSort(rows, values, 2*floor(log2(numel(rows))));
end

function rows = introSort(rows, values, limit)
n = numel(rows);
if n <= 15
    [~, order] = sort(values(rows));
    rows = rows(order);
    return
end
if limit == 0
    for root = floor(n/2):-1:1
        rows = sift(rows, values, root, n);
    end
    for last = n:-1:2
        rows([1,last]) = rows([last,1]);
        rows = sift(rows, values, 1, last-1);
    end
    return
end
pivot = median(values(rows([1,floor(n/2)+1,n])));
lo = 1;
at = 1;
hi = n;
while at <= hi
    value = values(rows(at));
    if value < pivot
        rows([at,lo]) = rows([lo,at]);
        at = at+1;
        lo = lo+1;
    elseif value > pivot
        rows([at,hi]) = rows([hi,at]);
        hi = hi-1;
    else
        at = at+1;
    end
end
rows(1:lo-1) = introSort(rows(1:lo-1),values,limit-1);
rows(hi+1:end) = introSort(rows(hi+1:end),values,limit-1);
end

function rows = sift(rows, values, root, last)
while root*2 <= last
    child = root*2;
    if child < last && values(rows(child)) < values(rows(child+1))
        child = child+1;
    end
    if values(rows(root)) >= values(rows(child))
        return
    end
    rows([root,child]) = rows([child,root]);
    root = child;
end
end
