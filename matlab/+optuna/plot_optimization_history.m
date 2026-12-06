function figureHandle=plot_optimization_history(study,varargin)
%PLOT_OPTIMIZATION_HISTORY Draw optimization history with native MATLAB graphics.
figureHandle=optuna.internal.visualization("optimization_history",study,varargin{:});
end
