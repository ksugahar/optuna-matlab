function study = create_study(options)
%CREATE_STUDY Create a study from the verified Optuna 5 MATLAB subset.
arguments
    options.study_name (1,1) string = ""
    options.direction = string.empty
    options.directions = string.empty
    options.sampler = []
    options.pruner = []
    options.storage (1,1) string = ""
    options.StoragePath (1,1) string = ""
    options.AutoSave (1,1) logical = true
    options.SaveEvery (1,1) double {mustBeInteger,mustBePositive} = 10
    options.ProgressFcn = []
    options.load_if_exists (1,1) logical = false
end
if ~isempty(options.directions) && ~isempty(options.direction)
    error("optuna:Direction", ...
        "Specify only one of direction or directions.");
elseif ~isempty(options.directions)
    directions = options.directions;
elseif ~isempty(options.direction)
    directions = options.direction;
else
    directions = "minimize";
end
storage = options.storage;
if strlength(options.StoragePath) > 0
    storage = options.StoragePath;
end
if strlength(storage)>0 && (isfile(storage) || isfile(storage+".bak"))
    if ~options.load_if_exists
        error("optuna:DuplicatedStudy", ...
            "Study storage '%s' already exists. Set load_if_exists=true to load it.", ...
            storage);
    end
    study=optuna.load_study(study_name=options.study_name, ...
        storage=storage,sampler=options.sampler,pruner=options.pruner, ...
        AutoSave=options.AutoSave, SaveEvery=options.SaveEvery, ...
        ProgressFcn=options.ProgressFcn);
    return
end
study = optuna.Study( ...
    Name=options.study_name, Directions=directions, Sampler=options.sampler, ...
    Pruner=options.pruner, StoragePath=storage, AutoSave=options.AutoSave, SaveEvery=options.SaveEvery, ...
    ProgressFcn=options.ProgressFcn, LoadExisting=false);
end
