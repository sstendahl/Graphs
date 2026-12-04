#include "curve_fitting.h"

void
fit_metrics (const gdouble *restrict y, const gdouble *restrict residuals, size_t n, gdouble *r2, gdouble *rmse) {
  gdouble sum_y = 0.0;

#pragma omp simd reduction(+ : sum_y)
  for (size_t i = 0; i < n; ++i) {
    sum_y += y[i];
  }

  const gdouble mean = sum_y / (double)n;

  gdouble ss_res = 0.0;
  gdouble ss_tot = 0.0;

#pragma omp simd reduction(+ : ss_res, ss_tot)
  for (size_t i = 0; i < n; ++i) {
      const gdouble r = residuals[i];
      const gdouble d = y[i] - mean;

      ss_res += r * r;
      ss_tot += d * d;
  }

  *rmse = sqrt(ss_res / (gdouble)n);
  *r2 = 1.0 - ss_res / ss_tot;
}

void calculate_confidence (gdouble *x_fit, gsize n,
                           const gdouble *restrict diag_covars,
                           GraphsProgram **derivatives, gsize n_vars,
                           gdouble c, gdouble *restrict confidence) {
  // Initialize accumulated variance
#pragma omp simd
  for (gsize j = 0; j < n; j++)
    confidence[j] = 0.0;

  // Accumulate diagonal covariance contributions
  for (gsize i = 0; i < n_vars; i++) {
    GraphsProgram *derivative = derivatives[i];

    gdouble *result = graphs_program_eval (derivative, x_fit, n, NULL);
    gdouble covariance = diag_covars[i];

#pragma omp simd
    for (gsize j = 0; j < n; j++) {
      gdouble d = result[j];
      confidence[j] += covariance * d * d;
    }

    g_free (result);
  }

  // Convert variance to confidence
#pragma omp simd
  for (gsize j = 0; j < n; j++)
    confidence[j] = c * sqrt (fabs (confidence[j]));
}
