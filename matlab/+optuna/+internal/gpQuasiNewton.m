function [x, success] = gpQuasiNewton(objective, x, lo, hi, gradientTolerance)
%GPQUASINEWTON Projected limited-memory BFGS for GP objectives.
x = min(max(x,lo),hi);
[value,gradient] = objective(x);
steps = zeros(numel(x),0);
changes = steps;
success = false;
for iteration = 1:15000
    projected = x-min(max(x-gradient,lo),hi);
    if norm(projected,inf) <= gradientTolerance
        success = true;
        return
    end
    free = ~((x==lo & gradient>0) | (x==hi & gradient<0));
    direction = gradient;
    direction(~free) = 0;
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
    direction(~free) = 0;
    if gradient'*direction >= 0
        direction = -projected;
    end
    stepLength = 1;
    accepted = false;
    for attempt = 1:20
        next = min(max(x+stepLength*direction,lo),hi);
        displacement = next-x;
        [nextValue,nextGradient] = objective(next);
        if isfinite(nextValue) && nextValue <= value+1e-4*(gradient'*displacement)
            accepted = true;
            break
        end
        stepLength = stepLength/2;
    end
    if ~accepted
        return
    end
    change = nextGradient-gradient;
    if change'*displacement > eps*norm(change)*norm(displacement)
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
