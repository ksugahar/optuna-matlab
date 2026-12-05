classdef GPLaplaceExampleKernel < optuna.gp.StationaryARDKernel
    %GPLAPLACEEXAMPLEKERNEL Test-only user-defined Matérn-1/2 covariance.
    methods
        function obj=GPLaplaceExampleKernel()
            obj.id="test-laplace";
        end
    end
    methods (Access=protected)
        function [value,slope]=profile(~,distance)
            radius=sqrt(distance);
            value=exp(-radius);
            slope=zeros(size(radius));
            nonzero=radius>0;
            slope(nonzero)=-value(nonzero)./(2*radius(nonzero));
        end
    end
end
