function value=get_verbosity()
%GET_VERBOSITY Return the process-local Optuna logging level.
state=optuna.internal.LoggingState.get();
value=state.verbosity;
end
