function figureHandle=plot_rank(study,varargin)
%PLOT_RANK Draw rank with native MATLAB graphics.
figureHandle=optuna.internal.visualization("rank",study,varargin{:});
end
