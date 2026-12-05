classdef GPAcquisition
    %GPACQUISITION Log-space GP utilities from Optuna optuna/_gp/acqf.py (MIT).
    methods (Static)
        function value = logEI(mu, variance, threshold)
            if threshold == -inf
                value = zeros(size(mu));
                return
            end
            sigma = sqrt(variance+1e-12);
            z = (mu-threshold)./sigma;
            tail = z < -25;
            value = zeros(size(z));
            t = z(~tail);
            value(~tail) = log(0.5*t.*erfc(-t/sqrt(2)) + exp(-0.5*t.^2)/sqrt(2*pi));
            t = z(tail);
            value(tail) = -0.5*t.^2-0.5*log(2*pi) + ...
                log(1+sqrt(pi/2)*t.*erfcx(-t/sqrt(2)));
            value = value+log(sigma);
        end

        function value = logPI(mu, variance, threshold)
            z = (mu-threshold)./sqrt(variance+1e-12);
            tail = z < 0;
            value = zeros(size(z));
            value(tail) = log(erfcx(-z(tail)/sqrt(2))/2)-0.5*z(tail).^2;
            value(~tail) = log1p(-erfc(z(~tail)/sqrt(2))/2);
        end

        function gradient=logEIGradient(mu,variance,threshold,dMean,dVariance)
            if threshold==-inf
                gradient=zeros(size(dMean));
                return
            end
            sigma=sqrt(variance+1e-12);
            z=(mu-threshold)/sigma;
            logPDF=-0.5*z^2-0.5*log(2*pi);
            ei=optuna.internal.GPAcquisition.logEI(mu,variance,threshold);
            piValue=optuna.internal.GPAcquisition.logPI(mu,variance,threshold);
            gradient=exp(piValue-ei)*dMean+exp(logPDF-ei)/(2*sigma)*dVariance;
        end

        function gradient=logPIGradient(mu,variance,threshold,dMean,dVariance)
            sigma=sqrt(variance+1e-12);
            z=(mu-threshold)/sigma;
            logPDF=-0.5*z^2-0.5*log(2*pi);
            piValue=optuna.internal.GPAcquisition.logPI(mu,variance,threshold);
            gradient=exp(logPDF-piValue)*(dMean/sigma-z*dVariance/(2*sigma^2));
        end

        function conditional=condition(model,running,base)
            [mu,covariance]=optuna.internal.GaussianProcess.posterior(model,running,true);
            factor=chol(covariance+1e-12*eye(size(running,1)),"lower");
            conditional=struct("model",model,"running",running,"factor",factor, ...
                "base",base,"fantasy",mu'+base(:,1:end-1)*factor');
        end

        function samples=conditionalDraws(conditional,point)
            [mu,covariance]=optuna.internal.GaussianProcess.posterior( ...
                conditional.model,[conditional.running;point],true);
            cross=conditional.factor\covariance(1:end-1,end);
            deviation=sqrt(max(0,covariance(end,end)-cross'*cross)+1e-12);
            samples=mu(end)+conditional.base(:,1:end-1)*cross+ ...
                conditional.base(:,end)*deviation;
        end

        function evaluate=pendingUtility(models,constraints,front,threshold,running,base)
            objective=cellfun(@(model,z)optuna.internal.GPAcquisition.condition(model,running,z), ...
                models,base(1:numel(models)),UniformOutput=false);
            constraints=reshape(constraints,1,[]);
            constrained=cellfun(@(model,z)optuna.internal.GPAcquisition.condition(model,running,z), ...
                constraints,base(numel(models)+1:end),UniformOutput=false);
            count=size(base{1},1);
            lower=cell(count,1);
            upper=lower;
            if numel(models)>1 && ~isempty(front)
                worst=min(front,[],1);
                reference=min(1.1*worst,0.9*worst);
                reference=reference-eps(reference);
                for draw=1:count
                    keep=true(size(running,1),1);
                    for index=1:numel(constrained)
                        model=constraints{index};
                        keep=keep & constrained{index}.fantasy(draw,:)'>=-model.center/max(1e-10,model.scale);
                    end
                    fantasy=zeros(size(running,1),numel(models));
                    for index=1:numel(models)
                        fantasy(:,index)=objective{index}.fantasy(draw,:)';
                    end
                    [lower{draw},upper{draw}]=optuna.internal.GPAcquisition.boxes( ...
                        [front;fantasy(keep,:)],reference);
                end
            end
            evaluate=@utility;
            function score=utility(points)
                score=zeros(size(points,1),1);
                for row=1:size(points,1)
                    point=points(row,:);
                    if numel(models)==1
                        util=zeros(count,size(running,1)+1);
                        if isfinite(threshold)
                            posterior=[objective{1}.fantasy, ...
                                optuna.internal.GPAcquisition.conditionalDraws(objective{1},point)];
                            util=log(max(posterior-threshold,1e-12));
                        end
                    else
                        util=zeros(count,1);
                        if ~isempty(front)
                            posterior=zeros(count,numel(models));
                            for k=1:numel(models)
                                posterior(:,k)=optuna.internal.GPAcquisition.conditionalDraws(objective{k},point);
                            end
                            for k=1:count
                                util(k)=optuna.internal.GPAcquisition.logEHVI(posterior(k,:),lower{k},upper{k});
                            end
                        end
                    end
                    for k=1:numel(constrained)
                        model=constraints{k};
                        c=-model.center/max(model.scale,1e-10);
                        if numel(models)>1 && isempty(front)
                            [mu,var]=optuna.internal.GaussianProcess.posterior(model,point);
                            util=util+optuna.internal.GPAcquisition.logPI(mu,var,c);
                        else
                            samples=optuna.internal.GPAcquisition.conditionalDraws(constrained{k},point);
                            if numel(models)==1, samples=[constrained{k}.fantasy,samples]; end
                            z=(samples-c)/0.01;
                            util=util-max(-z,0)-log1p(exp(-abs(z)));
                        end
                    end
                    maxima=max(util,[],2);
                    peak=max(maxima);
                    score(row)=peak+log(mean(exp(maxima-peak)));
                end
            end
        end

        function [lower,upper]=boxes(front,reference)
            % Split the complement of the dominated region into disjoint boxes.
            if nargin<2
                worst=min(front,[],1);
                reference=min(1.1*worst,0.9*worst);
                reference=reference-eps(reference);
            end
            front=front(all(front>reference,2),:);
            lower=reference;
            upper=inf(size(reference));
            for row=1:size(front,1)
                point=front(row,:);
                affected=all(lower<point,2);
                oldLower=lower(affected,:);
                oldUpper=upper(affected,:);
                lower=lower(~affected,:);
                upper=upper(~affected,:);
                for box=1:size(oldLower,1)
                    boundary=min(point,oldUpper(box,:));
                    prefixUpper=oldUpper(box,:);
                    for axis=1:size(front,2)
                        newLower=oldLower(box,:);
                        newLower(axis)=boundary(axis);
                        if all(newLower<prefixUpper)
                            lower(end+1,:)=newLower;
                            upper(end+1,:)=prefixUpper;
                        end
                        prefixUpper(axis)=boundary(axis);
                    end
                end
            end
        end

        function value = logEHVI(samples, lower, upper)
            % Rows of samples are draws for one candidate. Rows of lower and
            % upper are non-overlapping boxes in maximization coordinates.
            totals = zeros(size(samples,1),size(lower,1));
            for box = 1:size(lower,1)
                intervals = max(upper(box,:)-lower(box,:),1e-12);
                lengths = min(max(samples-lower(box,:),1e-12),intervals);
                totals(:,box) = sum(log(lengths),2);
            end
            peak = max(totals,[],"all");
            value = peak+log(sum(exp(totals-peak),"all")/size(samples,1));
        end
    end
end
