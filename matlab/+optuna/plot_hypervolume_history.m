function figureHandle=plot_hypervolume_history(study,varargin)
%PLOT_HYPERVOLUME_HISTORY Draw hypervolume history with native MATLAB graphics.
figureHandle=optuna.internal.visualization("hypervolume_history",study,varargin{:});
end
