function figureHandle=plot_timeline(study,varargin)
%PLOT_TIMELINE Draw timeline with native MATLAB graphics.
figureHandle=optuna.internal.visualization("timeline",study,varargin{:});
end
