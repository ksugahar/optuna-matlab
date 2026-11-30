classdef CategoricalDistribution < optuna.BaseDistribution
    %CATEGORICALDISTRIBUTION Public Optuna 5 categorical distribution.

    methods
        function obj=CategoricalDistribution(choices)
            spec=optuna.internal.DistributionCodec.categorical(choices);
            obj.name="CategoricalDistribution";
            obj.kind=spec.kind;
            obj.low=spec.low;
            obj.high=spec.high;
            obj.log=spec.log;
            obj.step=spec.step;
            obj.choices=spec.choices;
        end
    end
end
