function figureHandle=plot_intermediate_values(study,varargin)
%PLOT_INTERMEDIATE_VALUES Draw intermediate values with native MATLAB graphics.
figureHandle=optuna.internal.visualization("intermediate_values",study,varargin{:});
end
