"""Read and write storage transfer fixtures using upstream Optuna directly."""

import json

import optuna


def snapshot(study):
    attrs = study._storage.get_study_system_attrs(study._study_id)
    attrs = {key: value for key, value in attrs.items() if key != "study:metric_names"}
    return {
        "name": study.study_name,
        "metric_names": study.metric_names,
        "directions": [direction.name.lower() for direction in study.directions],
        "user_attrs": study.user_attrs,
        "system_attrs": attrs,
        "trials": [
            {
                "number": trial.number,
                "state": trial.state.name,
                "values": trial.values,
                "params": trial.params,
                "distributions": {
                    key: json.loads(optuna.distributions.distribution_to_json(value))
                    for key, value in trial.distributions.items()
                },
                "intermediate": sorted(trial.intermediate_values.items()),
                "user_attrs": trial.user_attrs,
                "system_attrs": {
                    key: value for key, value in trial.system_attrs.items()
                    if key != "optuna_matlab:trial_metadata"
                },
                "start": trial.datetime_start.isoformat(timespec="microseconds")
                if trial.datetime_start else None,
                "complete": trial.datetime_complete.isoformat(timespec="microseconds")
                if trial.datetime_complete else None,
            }
            for trial in study.trials
        ],
    }


def write_fixture(storage, name):
    study = optuna.create_study(
        storage=storage, study_name=name, directions=["minimize", "maximize"]
    )
    study.set_metric_names(["loss", "quality"])
    study.set_user_attr("origin", "python")
    study.add_trial(optuna.trial.create_trial(
        values=[1.25, 2.5],
        params={"size": 3, "kind": "steel"},
        distributions={
            "size": optuna.distributions.IntDistribution(1, 5, step=2),
            "kind": optuna.distributions.CategoricalDistribution(["air", "steel"]),
        },
        intermediate_values={2: 0.5},
        system_attrs={"constraints": [-0.5, 0]},
        user_attrs={"worker": 3},
    ))


def run(backend, location, name, action):
    if backend == "journal":
        from optuna.storages.journal import JournalFileBackend, JournalStorage

        storage = JournalStorage(JournalFileBackend(location))
    else:
        storage = optuna.storages.RDBStorage(location)
    try:
        if action == "write":
            write_fixture(storage, name)
        result = snapshot(optuna.load_study(storage=storage, study_name=name))
        return json.dumps(result)
    finally:
        if isinstance(storage, optuna.storages.RDBStorage):
            storage.remove_session()
            storage.engine.dispose()


# Entry point used by MATLAB pyrunfile.
if "action" in globals():
    result = run(backend, location, name, action)
