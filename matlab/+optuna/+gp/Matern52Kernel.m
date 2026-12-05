classdef Matern52Kernel < optuna.gp.StationaryARDKernel
    methods
        function obj = Matern52Kernel()
            obj.id = "matern52";
        end
    end

    methods (Access=protected)
        function [value, slope] = profile(~, distance)
            radius = sqrt(5*distance);
            decay = exp(-radius);
            value = (1+radius+radius.^2/3).*decay;
            slope = -(5/6)*(1+radius).*decay;
        end
    end
end
