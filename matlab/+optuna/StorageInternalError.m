classdef StorageInternalError < optuna.OptunaError
    %STORAGEINTERNALERROR Optuna storage backend failure.

    methods
        function obj=StorageInternalError(varargin)
            obj@optuna.OptunaError(varargin{:});
            obj.identifier="radia:optuna:StorageInternalError";
        end
    end
end
