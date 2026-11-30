function value=plot_hypervolume_history(study,varargin)
value=optuna.internal.upstreamVisualization( ...
    "plot_hypervolume_history",study,varargin{:});
end
