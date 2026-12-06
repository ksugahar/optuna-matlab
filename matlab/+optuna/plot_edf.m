function figureHandle=plot_edf(study,varargin)
%PLOT_EDF Draw edf with native MATLAB graphics.
figureHandle=optuna.internal.visualization("edf",study,varargin{:});
end
