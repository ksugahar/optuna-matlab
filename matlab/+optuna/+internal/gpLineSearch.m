function [point,value,gradient,accepted]=gpLineSearch(objective,x,f,g,d,step,maxStep)
%GPLINESEARCH More-Thuente search used by SciPy's L-BFGS-B.
% Based on scipy/optimize/_dcsrch.py (BSD); thresholds from L-BFGS-B lnsrlb.
initialSlope=g'*d;
sufficientSlope=1e-3*initialSlope;
best=[0,f,initialSlope];
other=best;
bracketed=false;
stageOne=true;
width=maxStep;
previousWidth=2*width;
bounds=[0,5*step];
accepted=false;
point=x;
value=f;
gradient=g;
for evaluation=1:20
    trial=x+step*d;
    [trialValue,trialGradient]=objective(trial);
    slope=trialGradient'*d;
    sufficientValue=f+step*sufficientSlope;
    if ~isfinite(trialValue) || ~isfinite(slope)
        % Invalid covariance is outside the usable interval.
        step=(best(1)+step)/2;
        continue
    end
    if trialValue<=sufficientValue && (abs(slope)<=-0.9*initialSlope || ...
            (step==maxStep && slope<=sufficientSlope))
        point=trial;
        value=trialValue;
        gradient=trialGradient;
        accepted=true;
        return
    end
    if bracketed && (step<=bounds(1) || step>=bounds(2) || ...
            diff(bounds)<=0.1*bounds(2))
        if trialValue<f
            point=trial;
            value=trialValue;
            gradient=trialGradient;
            accepted=true;
        end
        return
    end
    if stageOne && trialValue<=sufficientValue && slope>=0
        stageOne=false;
    end
    current=[step,trialValue,slope];
    if stageOne && trialValue<=best(2) && trialValue>sufficientValue
        shift=@(a,h)a+[0,h*a(1),h];
        [best,other,step,bracketed]=updateInterval( ...
            shift(best,-sufficientSlope),shift(other,-sufficientSlope), ...
            shift(current,-sufficientSlope),bracketed,bounds);
        best=shift(best,sufficientSlope);
        other=shift(other,sufficientSlope);
    else
        [best,other,step,bracketed]=updateInterval(best,other,current,bracketed,bounds);
    end
    if bracketed
        if abs(other(1)-best(1))>=0.66*previousWidth
            step=(best(1)+other(1))/2;
        end
        previousWidth=width;
        width=abs(other(1)-best(1));
        bounds=sort([best(1),other(1)]);
    else
        bounds=step+[1.1,4]*(step-best(1));
    end
    step=min(max(step,0),maxStep);
    if bracketed && (step<=bounds(1) || step>=bounds(2) || ...
            diff(bounds)<=0.1*bounds(2))
        step=best(1);
    end
end
end

function [best,other,step,bracketed]=updateInterval(best,other,current,bracketed,bounds)
x=best(1); fx=best(2); dx=best(3);
t=current(1); ft=current(2); dt=current(3);
opposite=sign(dt)*sign(dx)<0;
difference=t-x;
if ft>fx
    theta=3*(fx-ft)/difference+dx+dt;
    gamma=sign(difference)*scaledRoot(theta,dx,dt);
    cubic=x+((gamma-dx+theta)/(2*gamma-dx+dt))*difference;
    quadratic=x+0.5*(dx/((fx-ft)/difference+dx))*difference;
    step=cubic;
    if abs(cubic-x)>abs(quadratic-x), step=(cubic+quadratic)/2; end
    bracketed=true;
elseif opposite
    theta=3*(fx-ft)/difference+dx+dt;
    gamma=-sign(difference)*scaledRoot(theta,dx,dt);
    cubic=t-((gamma-dt+theta)/(2*gamma-dt+dx))*difference;
    secant=t-(dt/(dt-dx))*difference;
    step=secant;
    if abs(cubic-t)>abs(secant-t), step=cubic; end
    bracketed=true;
elseif abs(dt)<abs(dx)
    theta=3*(fx-ft)/difference+dx+dt;
    gamma=-sign(difference)*scaledRoot(theta,dx,dt);
    ratio=(gamma-dt+theta)/(2*gamma-dt+dx);
    cubic=bounds(1+(difference>0));
    if ratio<0 && gamma~=0, cubic=t-ratio*difference; end
    secant=t-(dt/(dt-dx))*difference;
    step=secant;
    if bracketed
        if abs(cubic-t)<abs(secant-t), step=cubic; end
        limit=t+0.66*(other(1)-t);
        if difference>0, step=min(limit,step); else, step=max(limit,step); end
    else
        if abs(cubic-t)>abs(secant-t), step=cubic; end
        step=min(max(step,bounds(1)),bounds(2));
    end
elseif bracketed
    gap=other(1)-t;
    theta=3*(ft-other(2))/gap+other(3)+dt;
    gamma=sign(gap)*scaledRoot(theta,other(3),dt);
    step=t+((gamma-dt+theta)/(2*gamma-dt+other(3)))*gap;
else
    step=bounds(1+(difference>0));
end
if ft>fx
    other=current;
else
    if opposite, other=best; end
    best=current;
end
if ~isfinite(step)
    step=(x+t)/2;
end
end

function root=scaledRoot(theta,a,b)
scale=max(abs([theta,a,b]));
root=scale*sqrt(max(0,(theta/scale)^2-(a/scale)*(b/scale)));
end
