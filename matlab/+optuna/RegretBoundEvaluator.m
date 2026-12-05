classdef RegretBoundEvaluator < optuna.BaseImprovementEvaluator
    %REGRETBOUNDEVALUATOR Gaussian-process regret bound from Optuna 5.

    properties (Access=private)
        TopTrialsRatio
        MinNTrials
        Stream
    end

    methods
        function obj=RegretBoundEvaluator(options)
            arguments
                options.top_trials_ratio (1,1) double {mustBePositive} = 0.5
                options.min_n_trials (1,1) double ...
                    {mustBeInteger,mustBePositive} = 20
                options.seed double = NaN
            end
            warning("optuna:ExperimentalWarning", ...
                "RegretBoundEvaluator is experimental (supported from Optuna 3.2.0).");
            obj.TopTrialsRatio=options.top_trials_ratio;
            obj.MinNTrials=options.min_n_trials;
            obj.Stream=optuna.internal.TerminatorGP.stream(options.seed);
        end

        function value=evaluate(obj,trials,study_direction)
            [x,y,distributions,categorical]=optuna.internal.TerminatorGP.observations( ...
                trials,study_direction);
            if isempty(y)
                error("optuna:TerminatorTrials","At least one COMPLETE trial is required.");
            end
            if isempty(distributions)
                error("optuna:TerminatorSearchSpace","The intersection search space is empty.");
            end
            count=min(numel(y),max(obj.MinNTrials,floor(numel(y)*obj.TopTrialsRatio)));
            sorted=sort(y,"descend");
            selected=y>=sorted(count);
            x=x(selected,:);
            y=y(selected);
            scale=max(1e-10,std(y,1));
            model=optuna.internal.TerminatorGP.fit(x,(y-mean(y))/scale,categorical,false);
            samples=optuna.internal.TerminatorGP.samples(distributions,obj.Stream);
            value=scale*optuna.internal.TerminatorGP.regret(model,x,samples,0.1);
        end
    end
end
