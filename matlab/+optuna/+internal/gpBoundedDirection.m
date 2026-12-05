function direction=gpBoundedDirection(x,g,lo,hi,steps,changes)
%GPBOUNDEDDIRECTION Generalized Cauchy point and free-variable subspace step.
% L-BFGS-B follows the projected steepest-descent path in its local
% quadratic model, then minimizes that model in the remaining subspace.
scale=1;
if ~isempty(steps)
    scale=(changes(:,end)'*changes(:,end))/(changes(:,end)'*steps(:,end));
end
basis=zeros(numel(x),2*size(steps,2));
signs=repmat([-1;1],size(steps,2),1);
for i=1:size(steps,2)
    s=steps(:,i);
    y=changes(:,i);
    bs=product(s,basis(:,1:2*i-2),signs(1:2*i-2),scale);
    basis(:,2*i-1)=bs/sqrt(s'*bs);
    basis(:,2*i)=y/sqrt(s'*y);
end

path=-g;
negative=path<0;
positive=path>0;
breakpoint=inf(size(x));
breakpoint(negative)=(lo(negative)-x(negative))./path(negative);
breakpoint(positive)=(hi(positive)-x(positive))./path(positive);
path(breakpoint<=0)=0;
points=unique(breakpoint(isfinite(breakpoint) & breakpoint>0));
cauchy=x;
priorTime=0;
for time=[points(:)',inf]
    if ~any(path), break, end
    hessianPath=product(path,basis,signs,scale);
    slope=g'*path+(cauchy-x)'*hessianPath;
    distance=max(0,-slope/(path'*hessianPath));
    if distance<=time-priorTime
        cauchy=cauchy+distance*path;
        break
    end
    cauchy=cauchy+(time-priorTime)*path;
    hit=breakpoint==time & path~=0;
    cauchy(hit & negative)=lo(hit & negative);
    cauchy(hit & positive)=hi(hit & positive);
    path(hit)=0;
    priorTime=time;
end

free=cauchy>lo & cauchy<hi;
reduced=g+product(cauchy-x,basis,signs,scale);
r=-reduced(free);
columns=basis(free,:);
delta=zeros(size(x));
if isempty(columns)
    delta(free)=r/scale;
else
    gram=diag(signs)+(columns'*columns)/scale;
    delta(free)=r/scale-columns*(gram\(columns'*r))/scale^2;
end
target=min(max(cauchy+delta,lo),hi);
if g'*(target-x)>0
    down=delta<0;
    up=delta>0;
    fraction=min([1; (lo(down)-cauchy(down))./delta(down); ...
        (hi(up)-cauchy(up))./delta(up)]);
    target=min(max(cauchy+fraction*delta,lo),hi);
end
direction=target-x;
end

function result=product(v,basis,signs,scale)
result=scale*v+basis*(signs.*(basis'*v));
end
