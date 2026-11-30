classdef UpdateFinishedTrialError < optuna.OptunaError
    %UPDATEFINISHEDTRIALERROR A finished trial cannot be updated.

    methods
        function obj=UpdateFinishedTrialError(varargin)
            obj@optuna.OptunaError(varargin{:});
            obj.identifier="radia:optuna:UpdateFinishedTrialError";
        end
    end
end
