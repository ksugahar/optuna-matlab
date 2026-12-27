classdef GaussianProcess
    %GAUSSIANPROCESS Toolbox-free Optuna GP regression (optuna/_gp/gp.py, MIT).
    methods (Static)
        function [model, theta] = fit(x, y, categorical, deterministic, initialTheta, optimizer)
            arguments
                x double
                y double
                categorical logical
                deterministic (1,1) logical = false
                initialTheta double = zeros(0,1)
                optimizer (1,1) function_handle = @optuna.internal.gpQuasiNewton
            end
            if isempty(x) || size(x,1) ~= numel(y) || ...
                    size(x,2) ~= numel(categorical) || any(~isfinite(x),"all") || any(isnan(y),"all")
                error("optuna:GPObservations", "GP observations must be aligned and valid.");
            end
            [standardized, center, scale] = optuna.internal.GaussianProcess.standardize(y(:));
            dims = size(x,2);
            minimumNoise = 1e-6;
            defaults = [zeros(dims+1,1);log(1-0.99*minimumNoise)];
            lo = -inf(size(defaults));
            hi = inf(size(defaults));
            if numel(initialTheta) == numel(defaults) && all(isfinite(initialTheta),"all")
                start = initialTheta(:);
                start(end) = log(exp(start(end))+0.01*minimumNoise);
            else
                start = defaults;
            end
            objective = @(t)optuna.internal.GaussianProcess.loss(t,x,standardized,categorical,deterministic);
            [theta, success] = optimizer(objective,start,lo,hi,1e-2);
            if ~success && ~isequal(start,defaults)
                [theta, success] = optimizer(objective,defaults,lo,hi,1e-2);
            end
            if ~success
                theta = optuna.internal.GaussianProcess.fallbackTheta(dims);
                deterministic = false;
            end
            [~, ~, factor, alpha] = optuna.internal.GaussianProcess.loss( ...
                theta,x,standardized,categorical,deterministic);
            model = struct("x",x,"categorical",categorical,"theta",theta,"factor",factor, ...
                "alpha",alpha,"center",center,"scale",scale);
        end

        function theta = fallbackTheta(dims)
            warning("optuna:GPFitFailed", ...
                "Kernel parameter optimization failed. Using the default kernel parameters.");
            % Unit length scales, kernel scale and observation noise.
            theta = [zeros(dims+1,1); log1p(-1e-6)];
        end

        function [z, center, scale] = standardize(y)
            % Optuna optuna/samplers/_gp/sampler.py (MIT).
            for column = 1:size(y,2)
                finite = y(isfinite(y(:,column)),column);
                if isempty(finite)
                    y(:,column) = 0;
                else
                    y(:,column) = min(max(y(:,column),min(finite)),max(finite));
                end
            end
            center = mean(y,1);
            scale = std(y,1,1);
            z = (y-center)./max(1e-10,scale);
        end

        function [value, gradient, factor, alpha] = loss(theta,x,y,categorical,deterministic)
            kernelTheta = theta(1:end-1);
            [prior, priorGradient] = optuna.internal.GaussianProcess.logPrior(kernelTheta);
            noiseExtra = exp(theta(end))*double(~deterministic);
            noise = 1e-6+noiseExtra;
            [matrix,derivatives] = optuna.internal.GaussianProcess.covariance(x,x,kernelTheta,categorical);
            covariance = matrix+noise*eye(size(x,1));
            if ~isfinite(prior) || any(~isfinite(covariance),"all")
                value = inf;
                gradient = nan(size(theta));
                factor = [];
                alpha = [];
                return
            end
            [factor, status] = chol(covariance,"lower");
            if status ~= 0
                value = inf;
                gradient = nan(size(theta));
                alpha = [];
                return
            end
            whitened = factor\y;
            alpha = factor'\whitened;
            % The upstream objective omits the additive Gaussian constant.
            value = 0.5*(whitened'*whitened)+sum(log(diag(factor))) ...
                - prior - 0.1*log(noise)+30*noise;
            if nargout > 1
                inverseFactor = factor\eye(size(factor));
                weights = 0.5*(inverseFactor'*inverseFactor-alpha*alpha');
                kernelGradient = reshape(sum(weights.*derivatives,[1 2]),[],1)-priorGradient(:);
                gradient = [kernelGradient; noiseExtra*(trace(weights)+30-0.1/noise)];
            end
        end

        function [mu, sigma] = predict(model, query)
            [meanStandard, variance] = optuna.internal.GaussianProcess.posterior(model,query);
            mu = model.center+model.scale*meanStandard;
            sigma = max(1e-10,model.scale)*sqrt(variance);
        end

        function [mu, variance] = posterior(model, query, joint)
            if nargin<3, joint=false; end
            if size(query,2) ~= size(model.x,2) || any(~isfinite(query),"all")
                error("optuna:GPPrediction", "GP query points must be finite and dimension-compatible.");
            end
            theta = model.theta(1:end-1);
            cross = optuna.internal.GaussianProcess.covariance(model.x,query,theta,model.categorical);
            mu = cross'*model.alpha;
            precisionCross = model.factor'\(model.factor\cross);
            diagonal = exp(theta(end));
            if joint
                variance = optuna.internal.GaussianProcess.covariance(query,query,theta,model.categorical)-cross'*precisionCross;
                variance = (variance+variance')/2;
                variance(1:size(variance,1)+1:end) = max(diag(variance),0);
            else
                variance = max(diagonal-sum(cross.*precisionCross,1)',0);
            end
        end
        function [dMean,dVariance]=posteriorGradient(model,point)
            theta=model.theta(1:end-1);
            delta=point-model.x;
            squared=delta.^2;
            squared(:,model.categorical)=double(delta(:,model.categorical)~=0);
            delta(:,model.categorical)=0;
            inverseSquared=exp(theta(1:end-1))';
            radius=sqrt(5*(squared*inverseSquared'));
            decay=exp(-radius);
            signal=exp(theta(end));
            cross=signal*((1+radius+radius.^2/3).*decay);
            derivative=-(5/3)*signal*((1+radius).*decay).*delta.*inverseSquared;
            dMean=derivative'*model.alpha;
            precisionCross=model.factor'\(model.factor\cross);
            dVariance=-2*derivative'*precisionCross;
        end
        function [matrix,derivatives] = covariance(x1,x2,theta,categorical)
            % Optuna optuna/_gp/gp.py (MIT). Category labels use mismatch distance.
            dims = size(x1,2);
            distance = zeros(size(x1,1),size(x2,1));
            if nargout>1
                components = zeros(size(x1,1),size(x2,1),dims);
            end
            for dim = 1:dims
                delta = x1(:,dim)-x2(:,dim)';
                if categorical(dim)
                    delta = double(delta~=0);
                end
                weighted = exp(theta(dim))*delta.^2;
                distance = distance+weighted;
                if nargout>1
                    components(:,:,dim) = weighted;
                end
            end
            radius = sqrt(5*distance);
            decay = exp(-radius);
            scale = exp(theta(end));
            matrix = scale*((1+radius+radius.^2/3).*decay);
            if nargout>1
                slope = -(5/6)*(1+radius).*decay;
                derivatives = cat(3,(scale*slope).*components,matrix);
            end
        end

        function [value,derivative] = logPrior(theta)
            % Optuna optuna/_gp/prior.py (MIT).
            q = exp(theta(1:end-1));
            scale = exp(theta(end));
            value = -0.1*sum(q+1./q)+theta(end)-scale;
            derivative = [0.1*(1./q-q);1-scale];
        end
    end
end
