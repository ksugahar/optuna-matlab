classdef (Abstract) StationaryARDKernel < optuna.gp.BaseKernel
    %STATIONARYARDKERNEL Shared ARD distance and covariance derivatives.
    properties (Access=private)
        Categorical logical = false(1,0)
    end

    methods
        function supported = supportsCategorical(~)
            supported = true;
        end

        function obj = configure(obj, categorical)
            obj.Categorical = reshape(categorical, 1, []);
        end

        function values = diagonal(~,x,theta)
            values=repmat(exp(theta(end)),size(x,1),1);
        end

        function K = evaluate(obj, X1, X2, theta)
            distance = obj.distance(X1, X2, theta);
            K = exp(theta(end))*obj.profile(distance);
        end

        function dK = gradient(obj, X, theta)
            [distance, components] = obj.distance(X, X, theta);
            [profileValue, slope] = obj.profile(distance);
            scale = exp(theta(end));
            dK = cat(3, (scale*slope).*components, scale*profileValue);
        end
    end

    methods (Abstract, Access=protected)
        [value, slope] = profile(obj, distance)
    end

    methods (Access=private)
        function [total, components] = distance(obj, X1, X2, theta)
            % Optuna optuna/_gp/gp.py (MIT). Category labels use mismatch distance.
            dims = size(X1, 2);
            total = zeros(size(X1, 1), size(X2, 1));
            if nargout > 1
                components = zeros(size(X1, 1), size(X2, 1), dims);
            end
            for dim = 1:dims
                delta = X1(:,dim)-X2(:,dim)';
                if ~isempty(obj.Categorical) && obj.Categorical(dim)
                    delta = double(delta ~= 0);
                end
                weighted = exp(theta(dim))*delta.^2;
                total = total+weighted;
                if nargout > 1
                    components(:,:,dim) = weighted;
                end
            end
        end
    end
end
