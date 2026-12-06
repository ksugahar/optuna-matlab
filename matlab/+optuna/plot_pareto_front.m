function figureHandle=plot_pareto_front(study,varargin)
%PLOT_PARETO_FRONT Draw pareto front with native MATLAB graphics.
figureHandle=optuna.internal.visualization("pareto_front",study,varargin{:});
end
