function disable_propagation()
%DISABLE_PROPAGATION Disable propagation from the root Optuna logger.
optuna.internal.LoggingState.set("propagation",false);
end
