function [x, success] = gpQuasiNewton(objective, x, lo, hi, gradientTolerance, maxIterations)
%GPQUASINEWTON Projected limited-memory BFGS for GP objectives.
if nargin<6, maxIterations=15000; end
x = min(max(x,lo),hi);
[value,gradient] = objective(x);
steps = zeros(numel(x),0);
changes = steps;
success = false;
bounded = any(isfinite(lo) | isfinite(hi));
for iteration = 1:maxIterations
    projected = x-min(max(x-gradient,lo),hi);
    if norm(projected,inf) <= gradientTolerance
        success = true;
        return
    end
    if bounded
        direction=optuna.internal.gpBoundedDirection(x,gradient,lo,hi,steps,changes);
    else
        direction = gradient;
        coefficients = zeros(1,size(steps,2));
        for k = size(steps,2):-1:1
            coefficients(k) = (steps(:,k)'*direction)/(changes(:,k)'*steps(:,k));
            direction = direction-coefficients(k)*changes(:,k);
        end
        if ~isempty(steps)
            direction = direction*(steps(:,end)'*changes(:,end))/(changes(:,end)'*changes(:,end));
        end
        for k = 1:size(steps,2)
            beta = (changes(:,k)'*direction)/(changes(:,k)'*steps(:,k));
            direction = direction+steps(:,k)*(coefficients(k)-beta);
        end
        direction = -direction;
    end
    if gradient'*direction >= 0
        direction = -projected;
    end
    positive=direction>0;
    negative=direction<0;
    maxStep=min([1e10;(hi(positive)-x(positive))./direction(positive); ...
        (lo(negative)-x(negative))./direction(negative)]);
    if bounded && iteration==1, maxStep=min(maxStep,1); end
    if maxStep<=0, return, end
    stepLength=min(1,maxStep);
    if iteration==1 && ~all(isfinite(lo) & isfinite(hi))
        stepLength=min(stepLength,1/norm(direction));
    end
    [next,nextValue,nextGradient,accepted]=optuna.internal.gpLineSearch( ...
        objective,x,value,gradient,direction,stepLength,maxStep);
    next=min(max(next,lo),hi);
    displacement=next-x;
    if ~accepted
        if isempty(steps), return, end
        steps=steps(:,[]);
        changes=changes(:,[]);
        continue
    end
    change = nextGradient-gradient;
    if change'*displacement > -eps*(gradient'*displacement)
        steps = [steps(:,max(1,end-8):end),displacement];
        changes = [changes(:,max(1,end-8):end),change];
    end
    improvement = value-nextValue;
    scale = max([1,abs(value),abs(nextValue)]);
    x = next;
    value = nextValue;
    gradient = nextGradient;
    if improvement <= 1e7*eps*scale
        success = true;
        return
    end
end
end
