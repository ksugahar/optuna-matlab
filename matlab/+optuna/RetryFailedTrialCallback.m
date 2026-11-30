classdef RetryFailedTrialCallback < optuna.RetryHeartbeatStaleTrialCallback
    %RETRYFAILEDTRIALCALLBACK Deprecated retry alias retained by Optuna 5.

    methods
        function obj=RetryFailedTrialCallback(options)
            arguments
                options.max_retry double = NaN
                options.inherit_intermediate_values (1,1) logical = false
            end
            warningState=warning("off","optuna:ExperimentalWarning");
            cleanup=onCleanup(@()warning(warningState));
            obj@optuna.RetryHeartbeatStaleTrialCallback( ...
                max_retry=options.max_retry, ...
                inherit_intermediate_values= ...
                options.inherit_intermediate_values);
            clear cleanup
            warning("optuna:FutureWarning", ...
                "RetryFailedTrialCallback is deprecated; use " + ...
                "RetryHeartbeatStaleTrialCallback instead.");
        end
    end
end
