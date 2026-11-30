function value=plot_pareto_front(study,varargin)
value=optuna.internal.upstreamVisualization( ...
    "plot_pareto_front",study,varargin{:});
end
