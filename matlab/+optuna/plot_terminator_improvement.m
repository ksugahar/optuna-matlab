function figureHandle=plot_terminator_improvement(study,varargin)
%PLOT_TERMINATOR_IMPROVEMENT Draw terminator improvement with native MATLAB graphics.
figureHandle=optuna.internal.visualization("terminator_improvement",study,varargin{:});
end
