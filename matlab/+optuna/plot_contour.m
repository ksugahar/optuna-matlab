function figureHandle=plot_contour(study,varargin)
%PLOT_CONTOUR Draw contour with native MATLAB graphics.
figureHandle=optuna.internal.visualization("contour",study,varargin{:});
end
