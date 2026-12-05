classdef (Abstract) BaseKernel
    %BASEKERNEL Covariance interface for the native GP sampler.
    properties (SetAccess=protected)
        id (1,1) string = ""
    end

    methods (Abstract)
        K = evaluate(obj, X1, X2, theta)
        dK = gradient(obj, X, theta)
    end

    methods
        function supported = supportsCategorical(~)
            supported = false;
        end

        function obj = configure(obj, categorical)
            if any(categorical) && ~obj.supportsCategorical()
                error("optuna:GPKernelCategorical", ...
                    "The selected GP kernel does not support categorical inputs.");
            end
        end

        function values = diagonal(obj,x,theta)
            values=zeros(size(x,1),1);
            for row=1:size(x,1)
                values(row)=obj.evaluate(x(row,:),x(row,:),theta);
            end
        end

        function theta = initialTheta(~, dims)
            theta = zeros(dims+1, 1);
        end

        function [lo, hi] = thetaBounds(~, dims)
            lo = -inf(dims+1, 1);
            hi = inf(dims+1, 1);
        end

        function [value, derivative] = logPrior(~, theta)
            % Optuna optuna/_gp/prior.py (MIT).
            theta = theta(:);
            q = exp(theta(1:end-1));
            scale = exp(theta(end));
            value = -0.1*sum(q+1./q)+theta(end)-scale;
            derivative = [0.1*(1./q-q); 1-scale];
        end
    end
end
