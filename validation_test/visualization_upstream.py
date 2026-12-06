"""Generate live figure references from pinned Optuna for native MATLAB validation."""
import argparse
from datetime import datetime, timedelta
import json
from pathlib import Path

import numpy as np
import optuna
from optuna import visualization as vis
from optuna.terminator.improvement.evaluator import BestValueStagnationEvaluator
from optuna.visualization._contour import _get_contour_info
from optuna.visualization._pareto_front import _get_pareto_front_info
from optuna.visualization._rank import _get_order_with_same_order_averaging, _get_rank_info
from optuna.visualization._parallel_coordinate import _get_parallel_coordinate_info
from optuna.visualization._timeline import _get_timeline_info
from optuna.visualization.matplotlib._contour import _calculate_griddata, _calculate_axis_data


def fixture():
    single = optuna.create_study(study_name="Single")
    multi = optuna.create_study(study_name="Multi", directions=["minimize", "maximize"])
    multi.set_metric_names(["Cost", "Benefit"])
    start = datetime(2025, 1, 2, 3, 4, 5)
    rows = []
    distributions = {
        "x": optuna.distributions.FloatDistribution(.1, 10, log=True),
        "group": optuna.distributions.CategoricalDistribution(["z", "a"]),
    }
    for index in range(14):
        state = "PRUNED" if index == 12 else "FAIL" if index == 13 else "COMPLETE"
        x = [.1, 1., 10.][index % 3]
        group = ["z", "a"][(index // 3) % 2]
        value = [8., 4., 2.][index % 3] + (3. if group == "a" else 0.)
        benefit = float(index % 4 + 1)
        constraints = {"limit": 1. if index == 4 else -1.}
        steps = {0: value + .5, 2: value}
        first = start + timedelta(seconds=5 * index)
        last = first + timedelta(seconds=2 + index % 3)
        args = dict(state=optuna.trial.TrialState[state], params={"x": x, "group": group},
                    distributions=distributions, intermediate_values=steps, constraints=constraints)
        for study, values in [(single, [value]), (multi, [value, benefit])]:
            trial = optuna.trial.create_trial(**args, values=values if state == "COMPLETE" else None)
            trial.datetime_start = first
            trial.datetime_complete = last
            study.add_trial(trial)
        rows.append(dict(state=state, x=x, group=group, value=value, benefit=benefit,
                         constraint=constraints["limit"], steps=list(steps.values()),
                         start=first.isoformat(), end_time=last.isoformat()))
    return single, multi, rows


def vec(values):
    return np.asarray(values).tolist() if values is not None else []


def normalize_figure(figure):
    layout = figure.layout
    traces = []
    for trace in figure.data:
        item = {
            "name": trace.name or "",
            "x": vec(trace.x),
            "y": vec(trace.y),
            "z": vec(getattr(trace, "z", None)),
        }
        traces.append(item)
    return dict(title=layout.title.text or "", xlabel=layout.xaxis.title.text or "",
                ylabel=layout.yaxis.title.text or "", traces=traces)


def main(output):
    pin = json.loads((Path(__file__).resolve().parents[1] / "upstream.json").read_text())["optuna"]
    assert optuna.__version__ == pin
    single, multi, rows = fixture()

    def target(trial):
        return trial.values[1]

    figure_cases = {
        "edf": vis.plot_edf(multi, target=target, target_name="Benefit"),
        "hypervolume_history": vis.plot_hypervolume_history(multi, [10, 0]),
        "intermediate_values": vis.plot_intermediate_values(single),
        "optimization_history": vis.plot_optimization_history(single),
        "param_importances": vis.plot_param_importances(single),
        "pareto_front": vis.plot_pareto_front(multi),
        "slice": vis.plot_slice(multi, ["group"], target=target, target_name="Benefit"),
        "terminator_improvement": vis.plot_terminator_improvement(
            single, plot_error=True, improvement_evaluator=BestValueStagnationEvaluator(10),
            min_n_trials=1),
        "timeline": vis.plot_timeline(single, n_recent_trials=8),
    }
    cases = {name: normalize_figure(figure) for name, figure in figure_cases.items()}
    pareto = _get_pareto_front_info(multi, None, True, None, None)
    for trace, group in zip(cases["pareto_front"]["traces"], (
        pareto.infeasible_trials_with_values, pareto.non_best_trials_with_values,
        pareto.best_trials_with_values,
    ), strict=True):
        trace["trials"] = [trial.number for trial, _ in group]
    contour = _get_contour_info(single, ["group", "x"], None, "Objective Value").sub_plot_infos[0][0]
    grid, _, _ = _calculate_griddata(contour)
    x_grid, _, _, _ = _calculate_axis_data(contour.xaxis, [])
    y_grid, _, _, _ = _calculate_axis_data(contour.yaxis, [])
    cases["contour"] = dict(title="Contour Plot", pairs=["group", "x"], x=vec(x_grid), y=vec(y_grid), z=vec(grid))
    rank = _get_rank_info(single, ["group", "x"], None, "Objective Value")
    subplot = rank.sub_plot_infos[0][0]
    cases["rank"] = dict(title="Rank (Objective Value)", ranks=vec(_get_order_with_same_order_averaging(rank.zs)),
                         colors=vec(rank.colors / 255), x=vec(subplot.xs), y=vec(subplot.ys),
                         trials=[trial.number for trial in subplot.trials])
    parallel = _get_parallel_coordinate_info(multi, ["group", "x"], None, "Objective Value")
    dimensions = parallel.dims_objectives + parallel.dims_params
    raw = np.asarray([dim.values for dim in dimensions]).T
    cases["parallel_coordinate"] = dict(title="Parallel Coordinate Plot", values=vec(raw), scores=vec(parallel.color_values),
                                        labels=[dim.label for dim in dimensions])
    bars = _get_timeline_info(single, 8).bars
    cases["timeline"]["bars"] = [dict(trial=bar.number, label="INFEASIBLE" if bar.infeasible and bar.state.name == "COMPLETE" else bar.state.name, start=bar.start.isoformat(),
                                      end_time=bar.complete.isoformat()) for bar in bars]
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(dict(optuna=pin, rows=rows, cases=cases),
                                 allow_nan=False, indent=2) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    main(parser.parse_args().output)
