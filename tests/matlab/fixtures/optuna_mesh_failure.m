function value = optuna_mesh_failure(trial)
%OPTUNA_MESH_FAILURE Deterministic CAE failure fixture.
trial.suggestFloat("mesh_scale", 0.5, 1.5);
error("optuna:test:meshInvalid", ...
    "Mesh Jacobian is invalid for this frozen negative control.");
value = NaN;
end
