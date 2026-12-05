classdef GaussianProcess
    %GAUSSIANPROCESS Toolbox-free Optuna GP regression (optuna/_gp/gp.py, MIT).
    methods (Static)
        function [model, theta] = fit(x, y, categorical, deterministic, initialTheta, kernel)
            arguments
                x double
                y double
                categorical logical
                deterministic (1,1) logical = false
                initialTheta double = zeros(0,1)
                kernel (1,1) optuna.gp.BaseKernel = optuna.gp.Matern52Kernel()
            end
            if isempty(x) || size(x,1) ~= numel(y) || ...
                    size(x,2) ~= numel(categorical) || any(~isfinite(x),"all") || any(isnan(y),"all")
                error("optuna:GPObservations", "GP observations must be aligned and valid.");
            end
            [standardized, center, scale] = optuna.internal.GaussianProcess.standardize(y(:));
            kernel = kernel.configure(categorical);
            dims = size(x,2);
            defaults = kernel.initialTheta(dims);
            [lo, hi] = kernel.thetaBounds(dims);
            minimumNoise = 1e-6;
            defaults = [defaults(:); log(1-0.99*minimumNoise)];
            lo = [lo(:); -inf];
            hi = [hi(:); inf];
            if numel(initialTheta) == numel(defaults) && all(isfinite(initialTheta),"all")
                start = initialTheta(:);
                start(end) = log(exp(start(end))+0.01*minimumNoise);
            else
                start = defaults;
            end
            objective = @(t)optuna.internal.GaussianProcess.loss(t,x,standardized,kernel,deterministic);
            [theta, success] = optuna.internal.gpQuasiNewton(objective,start,lo,hi,1e-2);
            if ~success && ~isequal(start,defaults)
                [theta, success] = optuna.internal.gpQuasiNewton(objective,defaults,lo,hi,1e-2);
            end
            if success
                % Polish to reduce fit-quality drift across line searches.
                theta = optuna.internal.gpQuasiNewton(objective,theta,lo,hi,1e-5);
            else
                theta = defaults;
            end
            [~, ~, factor, alpha] = optuna.internal.GaussianProcess.loss( ...
                theta,x,standardized,kernel,deterministic);
            model = struct("x",x,"kernel",kernel,"theta",theta,"factor",factor, ...
                "alpha",alpha,"center",center,"scale",scale);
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

        function [value, gradient, factor, alpha] = loss(theta,x,y,kernel,deterministic)
            kernelTheta = theta(1:end-1);
            [prior, priorGradient] = kernel.logPrior(kernelTheta);
            noiseExtra = exp(theta(end))*double(~deterministic);
            noise = 1e-6+noiseExtra;
            covariance = kernel.evaluate(x,x,kernelTheta)+noise*eye(size(x,1));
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
            alpha = factor'\(factor\y);
            % The upstream objective omits the additive Gaussian constant.
            value = 0.5*(y'*alpha)+sum(log(diag(factor))) ...
                - prior - 0.1*log(noise)+30*noise;
            if nargout > 1
                inverseFactor = factor\eye(size(factor));
                weights = 0.5*(inverseFactor'*inverseFactor-alpha*alpha');
                derivatives = kernel.gradient(x,kernelTheta);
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
            cross = model.kernel.evaluate(model.x,query,theta);
            mu = cross'*model.alpha;
            projected = model.factor\cross;
            diagonal = model.kernel.diagonal(query,theta);
            if joint
                variance = model.kernel.evaluate(query,query,theta)-projected'*projected;
                variance = (variance+variance')/2;
                variance(1:size(variance,1)+1:end) = max(diag(variance),0);
            else
                variance = max(diagonal-sum(projected.^2,1)',0);
            end
        end
    end
end
