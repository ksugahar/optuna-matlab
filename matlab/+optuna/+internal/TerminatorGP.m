classdef TerminatorGP
    % Terminator-specific GP equations from the pinned Optuna release (MIT).
    methods (Static)
        function [x,y,distributions,categorical] = observations(trials,direction)
            if isa(trials,"optuna.Study"), trials=trials.get_trials(); end
            if iscell(trials), trials=[trials{:}]; end
            space=optuna.intersection_search_space(trials);
            names=sort(string(keys(space)));
            if ~isempty(trials)
                trials=trials(string({trials.State})=="COMPLETE");
            end
            x=zeros(numel(trials),numel(names));
            y=zeros(numel(trials),1);
            if ~isempty(trials)
                y(:)=[trials.Value];
            end
            if optuna.StudyDirection.from(direction)==optuna.StudyDirection.MINIMIZE
                y=-y;
            end
            distributions=cell(size(names));
            categorical=false(size(names));
            for j=1:numel(names)
                d=space(char(names(j)));
                distributions{j}=d;
                categorical(j)=d.kind=="categorical";
                if categorical(j)
                    tokens=optuna.internal.DistributionCodec.choiceTokens(d.choices);
                    for i=1:numel(trials)
                        token=optuna.internal.DistributionCodec.choiceToken(trials(i).Params.(names(j)));
                        x(i,j)=find(tokens==token,1)-1;
                    end
                else
                    for i=1:numel(trials)
                        x(i,j)=trials(i).Params.(names(j));
                    end
                    x(:,j)=optuna.internal.TerminatorGP.normalize(x(:,j),d);
                end
            end
        end

        function stream=stream(seed)
            if isnan(seed), seed=randi([0,double(intmax("uint32"))]); end
            stream=optuna.internal.NumpyRandomState(seed);
        end

        function points=samples(distributions,stream)
            seed=randi(stream,double(intmax("int32")))-1;
            points=optuna.internal.gpSobol(numel(distributions),2048,seed,true);
            for j=1:numel(distributions)
                d=distributions{j};
                if d.kind=="categorical"
                    points(:,j)=floor(points(:,j)*numel(d.choices));
                elseif isfinite(d.step)
                    [low,high]=optuna.internal.TerminatorGP.bounds(d);
                    raw=points(:,j)*(high-low)+low;
                    if d.log, raw=exp(raw); end
                    raw=floor((raw-d.low+0.5*d.step)/d.step)*d.step+d.low;
                    points(:,j)=optuna.internal.TerminatorGP.normalize( ...
                        min(max(raw,d.low),d.high),d);
                end
            end
        end

        function model=fit(x,y,categorical,deterministic,previous,optimizer)
            % These observations have already been standardized by the evaluator.
            if nargin<5, previous=[]; end
            if nargin<6, optimizer=@optuna.internal.gpQuasiNewton; end
            defaults=[zeros(size(x,2)+1,1);log(1-0.99e-6)];
            starts=defaults;
            if ~isempty(previous)
                start=previous.theta;
                if deterministic
                    start(end)=log(0.01e-6);
                else
                    start(end)=log(exp(start(end))+0.01e-6);
                end
                starts=[start,defaults];
            end
            objective=@(theta)optuna.internal.GaussianProcess.loss( ...
                theta,x,y,categorical,deterministic);
            for start=starts
                [theta,success]=optimizer(objective,start, ...
                    -inf(size(start)),inf(size(start)),1e-2);
                if success, break, end
            end
            if ~success
                theta=optuna.internal.GaussianProcess.fallbackTheta(size(x,2));
                deterministic=false;
            end
            model=optuna.internal.TerminatorGP.model(x,y,categorical,deterministic,theta);
        end

        function model=model(x,y,categorical,deterministic,theta)
            [~,~,factor,alpha]=optuna.internal.GaussianProcess.loss( ...
                theta,x,y,categorical,deterministic);
            model=struct("x",x,"categorical",categorical,"theta",theta, ...
                "factor",factor,"alpha",alpha);
        end

        function [bound,terms]=regret(model,x,samples,delta)
            beta=2*log(size(x,2)*size(x,1)^2*pi^2/6/delta)/5;
            [mu,variance]=optuna.internal.GaussianProcess.posterior(model,x);
            [sampleMean,sampleVariance]=optuna.internal.GaussianProcess.posterior(model,samples);
            upper=max(max(mu+sqrt(beta*variance)),max(sampleMean+sqrt(beta*sampleVariance)));
            lower=max(mu-sqrt(beta*variance));
            bound=upper-lower;
            terms=[beta,upper,lower,bound];
        end

        function [value,terms]=emmr(x,y,previous,current,samples,delta)
            [~,best]=max(y);
            [~,oldBest]=max(y(1:end-1));
            [mu,covariance]=optuna.internal.GaussianProcess.posterior( ...
                current,x([best,oldBest],:),true);
            [lastMean,lastVariance]=optuna.internal.GaussianProcess.posterior(current,x(end,:));
            oldMean=optuna.internal.GaussianProcess.posterior(previous,x(oldBest,:));
            kappa=optuna.internal.TerminatorGP.regret(previous,x(1:end-1,:),samples,delta);
            deviation=sqrt(max(1e-10,covariance(1,1)-2*covariance(1,2)+covariance(2,2)));
            g=(mu(1)-oldMean)/deviation;
            eq4=[0.5*log(1+1e6*lastVariance), ...
                -0.5*lastVariance/(lastVariance+1e-6), ...
                0.5*lastVariance*(y(end)-lastMean)^2/(lastVariance+1e-6)^2];
            improvement=[oldMean-mu(1),deviation*exp(-g^2/2)/sqrt(2*pi), ...
                deviation*g*erfc(-g/sqrt(2))/2,kappa*sqrt(0.5*sum(eq4))];
            value=min(realmax*0.5,sum(improvement));
            terms=[kappa,deviation,g,eq4,improvement,value];
        end
    end

    methods (Static, Access=private)
        function x=normalize(x,d)
            [low,high]=optuna.internal.TerminatorGP.bounds(d);
            if d.log, x=log(x); end
            if high==low
                x=0.5*ones(size(x));
            else
                x=(x-low)/(high-low);
            end
        end

        function [low,high]=bounds(d)
            low=d.low;
            high=d.high;
            if isfinite(d.step)
                low=low-0.5*d.step;
                high=high+0.5*d.step;
            end
            if d.log
                low=log(low);
                high=log(high);
            end
        end
    end
end
