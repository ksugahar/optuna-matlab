function info = nativeStatus()
%NATIVESTATUS Report the required plain MEX/shared-kernel gateway used by optuna.
info = optuna.internal.NativeKernels.status();
end
