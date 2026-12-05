classdef EMMREvaluator < optuna.BaseImprovementEvaluator
    %EMMREVALUATOR Expected minimum model regret from Optuna 5.

    properties (Access=private)
        Deterministic
        Delta
        MinNTrials
        Stream
    end

    methods
        function obj=EMMREvaluator(options)
            arguments
                options.deterministic_objective (1,1) logical = false
                options.delta (1,1) double {mustBePositive} = 0.1
                options.min_n_trials (1,1) double ...
                    {mustBeInteger,mustBePositive} = 2
                options.seed double = NaN
            end
            warning("optuna:ExperimentalWarning", ...
                "EMMREvaluator is experimental (supported from Optuna 4.0.0).");
            if options.min_n_trials<2 || ~isfinite(options.min_n_trials)
                error("optuna:TerminatorTrials","min_n_trials must be a finite integer greater than one.");
            end
            obj.Deterministic=options.deterministic_objective;
            obj.Delta=options.delta;
            obj.MinNTrials=options.min_n_trials;
            obj.Stream=optuna.internal.TerminatorGP.stream(options.seed);
        end

        function value=evaluate(obj,trials,study_direction)
            [x,y,distributions,categorical]=optuna.internal.TerminatorGP.observations( ...
                trials,study_direction);
            if numel(y)<obj.MinNTrials
                value=realmax*0.1;
                return
            end
            if isempty(distributions)
                warning("optuna:TerminatorSearchSpace", ...
                    "EMMREvaluator requires a nonempty intersection search space.");
                value=realmax*0.1;
                return
            end
            finite=y(isfinite(y));
            if numel(finite)~=numel(y)
                warning("optuna:TerminatorNonfinite","Clipping nonfinite values for GP fitting.");
                if isempty(finite)
                    y(:)=0;
                else
                    y=min(max(y,min(finite)),max(finite));
                end
            end
            y=(y-mean(y))/max(realmin,std(y,1));
            previous=optuna.internal.TerminatorGP.fit( ...
                x(1:end-1,:),y(1:end-1),categorical,obj.Deterministic);
            current=optuna.internal.TerminatorGP.fit(x,y,categorical,obj.Deterministic,previous);
            samples=optuna.internal.TerminatorGP.samples(distributions,obj.Stream);
            value=optuna.internal.TerminatorGP.emmr(x,y,previous,current,samples,obj.Delta);
        end
    end
end
