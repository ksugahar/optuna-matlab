function [choice,score] = gpDiscreteLineSearch(evaluate,grid,count,initial,initialScore)
%GPDISCRETELINESEARCH Bracketed Brent search on the interpolated acquisition.
% The grid is indexed lazily. pinned upstream Optuna uses SciPy's Brent iteration
% with an infinite value outside the grid and a nearest-grid final choice.
lower = grid(1);
upper = grid(count);
initialIndex = nearest(initial);
indices = initialIndex;
losses = -initialScore;
x = grid(initialIndex);
previous = x;
older = x;
fx = -initialScore;
fp = fx;
fo = fx;
left = lower-1e-12;
right = upper+1e-12;
tolerance = min(grid(2)-lower,upper-grid(count-1))/4;
movement = 0;
step = 0;
for iteration = 1:500
    dx = tolerance*abs(x)+1e-11;
    middle = (left+right)/2;
    if abs(x-middle)<2*dx-(right-left)/2
        break
    end
    if abs(movement)<=dx
        movement = goldenSide();
        step = 0.3819660*movement;
    else
        a = (x-previous)*(fx-fo);
        b = (x-older)*(fx-fp);
        numerator = (x-older)*b-(x-previous)*a;
        denominator = 2*(b-a);
        if denominator>0, numerator=-numerator; end
        denominator = abs(denominator);
        lastMovement = movement;
        movement = step;
        if numerator>denominator*(left-x) && numerator<denominator*(right-x) && ...
                abs(numerator)<abs(0.5*denominator*lastMovement)
            step = numerator/denominator;
            if x+step-left<2*dx || right-(x+step)<2*dx
                step = dx*direction(middle-x);
            end
        else
            movement = goldenSide();
            step = 0.3819660*movement;
        end
    end
    u = x+max(abs(step),dx)*direction(step);
    fu = interpolatedLoss(u);
    if fu>fx
        if u<x, left=u; else, right=u; end
        if fu<=fp || previous==x
            older=previous; fo=fp;
            previous=u; fp=fu;
        elseif fu<=fo || older==x || older==previous
            older=u; fo=fu;
        end
    else
        if u<x, right=x; else, left=x; end
        older=previous; fo=fp;
        previous=x; fp=fx;
        x=u; fx=fu;
    end
end
index = nearest(x);
choice = initial;
score = initialScore;
value = -gridLoss(index);
if index~=initialIndex && value>score
    choice = grid(index);
    score = value;
end

    function side = goldenSide()
        if x>=middle, side=left-x; else, side=right-x; end
    end

    function index = rightIndex(point)
        first = 2;
        last = count;
        while first<last
            midpoint = floor((first+last)/2);
            if grid(midpoint)<point, first=midpoint+1; else, last=midpoint; end
        end
        index = first;
    end

    function index = nearest(point)
        index = rightIndex(point);
        if abs(point-grid(index-1))<abs(point-grid(index))
            index=index-1;
        end
    end

    function f = gridLoss(index)
        cached = find(indices==index,1);
        if isempty(cached)
            f = -evaluate(grid(index));
            indices(end+1) = index;
            losses(end+1) = f;
        else
            f = losses(cached);
        end
    end

    function f = interpolatedLoss(point)
        if point<lower || point>upper
            f=Inf;
            return
        end
        j = rightIndex(point);
        low = grid(j-1);
        high = grid(j);
        weight = (high-point)/(high-low);
        f = weight*gridLoss(j-1)+(1-weight)*gridLoss(j);
    end
end

function signValue = direction(value)
signValue = 2*double(value>=0)-1;
end
