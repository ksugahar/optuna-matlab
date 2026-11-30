#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

// Deterministic Parzen density and candidate selection on the host CPU.
// Management, ordered RNG and candidate generation stay with the callers.
namespace optuna_kernels {
struct Estimator {
    const std::vector<double>* weights;
    const std::vector<double>* mu;
    const std::vector<double>* sigma;
    const std::vector<double>* probabilities;
    std::size_t choices;
    double low, high, step;
    bool categorical, log_scale;
    const std::vector<double>* denominator = nullptr; // optional cached log mass per kernel
};
struct Statistics {
    std::uint64_t cpu_density_calls = 0, cpu_selection_calls = 0;
    std::uint64_t cpu_parallel_density_calls = 0;
    int cpu_max_density_threads = 0;
    int cpu_last_density_threads = 0; // team size of the most recent density
    std::uint64_t cpu_preparation_calls = 0, cpu_cached_normalizer_values = 0;
};
std::vector<double> log_pdf(const std::vector<double>& samples,
                            const std::vector<Estimator>& estimators);
std::size_t best(const std::vector<double>& candidates,
                 const std::vector<Estimator>& below,
                 const std::vector<Estimator>& above);
Statistics statistics();
}
