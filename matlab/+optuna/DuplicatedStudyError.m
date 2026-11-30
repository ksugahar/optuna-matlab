classdef DuplicatedStudyError < optuna.OptunaError
    %DUPLICATEDSTUDYERROR A study with the requested name already exists.

    methods
        function obj=DuplicatedStudyError(varargin)
            obj@optuna.OptunaError(varargin{:});
            obj.identifier="radia:optuna:DuplicatedStudyError";
        end
    end
end
