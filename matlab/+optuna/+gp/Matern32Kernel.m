classdef Matern32Kernel < optuna.gp.StationaryARDKernel
    methods
        function obj = Matern32Kernel()
            obj.id = "matern32";
        end
    end

    methods (Access=protected)
        function [value, slope] = profile(~, distance)
            radius = sqrt(3*distance);
            decay = exp(-radius);
            value = (1+radius).*decay;
            slope = -(3/2)*decay;
        end
    end
end
