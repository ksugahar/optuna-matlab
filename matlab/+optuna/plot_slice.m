function figureHandle=plot_slice(study,varargin)
%PLOT_SLICE Draw slice with native MATLAB graphics.
figureHandle=optuna.internal.visualization("slice",study,varargin{:});
end
