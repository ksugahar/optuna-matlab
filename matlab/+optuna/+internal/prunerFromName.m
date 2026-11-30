function pruner = prunerFromName(name)
%PRUNERFROMNAME Construct a pruner from its public short name.
arguments
    name (1,1) string
end

switch lower(name)
    case "none"
        pruner = [];
    case "median"
        pruner = optuna.MedianPruner();
    case "hyperband"
        pruner = optuna.HyperbandPruner();
    case "percentile"
        pruner = optuna.PercentilePruner(25);
    case "patient"
        pruner = optuna.PatientPruner( ...
            optuna.MedianPruner(), 1);
    case "successivehalving"
        pruner = optuna.SuccessiveHalvingPruner();
    case "threshold"
        pruner = optuna.ThresholdPruner();
    otherwise
        error("radia:optuna:PrunerName", ...
            "Unknown pruner '%s'.", name);
end
end
