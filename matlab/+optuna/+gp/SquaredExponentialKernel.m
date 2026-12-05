classdef SquaredExponentialKernel < optuna.gp.StationaryARDKernel
    methods
        function obj = SquaredExponentialKernel()
            obj.id = "squared-exponential";
        end
    end

    methods (Access=protected)
        function [value, slope] = profile(~, distance)
            value = exp(-distance/2);
            slope = -value/2;
        end
    end
end
