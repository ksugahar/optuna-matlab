function enable_default_handler()
%ENABLE_DEFAULT_HANDLER Enable Optuna's process-local default handler.
optuna.internal.LoggingState.set("default_handler",true);
end
