function figureHandle=plot_parallel_coordinate(study,varargin)
%PLOT_PARALLEL_COORDINATE Draw parallel coordinate with native MATLAB graphics.
figureHandle=optuna.internal.visualization("parallel_coordinate",study,varargin{:});
end
