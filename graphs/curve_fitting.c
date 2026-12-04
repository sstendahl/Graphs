#include "curve_fitting.h"

void
fit_metrics (const gdouble *restrict ydata1, const gdouble *restrict ydata2, gdouble *restrict residuals_data, size_t n, gdouble *r2, gdouble *rmse) {
  gdouble sum_y = 0.0;

#pragma omp simd reduction(+ : sum_y)
  for (gsize i = 0; i < n; ++i) {
    sum_y += ydata1[i];
  }

  const gdouble mean = sum_y / (gdouble)n;

  gdouble ss_res = 0.0;
  gdouble ss_tot = 0.0;

#pragma omp simd reduction(+ : ss_res, ss_tot)
  for (gsize i = 0; i < n; ++i) {
    const gdouble y = ydata1[i];
    const gdouble r = y - ydata2[i];
    const gdouble d = y - mean;
    residuals_data[i] = r;

    ss_res += r * r;
    ss_tot += d * d;
  }

  *rmse = sqrt (ss_res / (gdouble)n);
  *r2 = 1.0 - ss_res / ss_tot;
}

GraphsFillHolder *
calculate_confidence (gdouble *x_fit, gdouble *y_fit, gsize n,
                      const gdouble *restrict diag_covars,
                      GraphsProgram **derivatives, gsize n_vars, gdouble c) {
  // Initialize accumulated variance
  gdouble *variance = g_malloc_n (n, sizeof (gdouble));
#pragma omp simd
  for (gsize i = 0; i < n; i++)
    variance[i] = 0.0;

  // Accumulate diagonal covariance contributions
  for (gsize j = 0; j < n_vars; j++) {
    GraphsProgram *derivative = derivatives[j];
    gdouble *result = graphs_program_eval (derivative, x_fit, n, NULL);
    const gdouble covariance = diag_covars[j];

#pragma omp simd
    for (gsize i = 0; i < n; i++) {
      const gdouble d = result[i];
      variance[i] += covariance * d * d;
    }

    g_free (result);
  }

  // Convert variance to confidence and apply band
  gdouble *xdata = g_malloc_n (n, sizeof (gdouble));
  gdouble *lower = g_malloc_n (n, sizeof (gdouble));
  gdouble *upper = g_malloc_n (n, sizeof (gdouble));
#pragma omp simd
  for (gsize i = 0; i < n; i++) {
    const gdouble confidence = c * sqrt (fabs (variance[i]));
    upper[i] = y_fit[i] + confidence;
    lower[i] = y_fit[i] - confidence;
    xdata[i] = x_fit[i];
  }

  return graphs_fill_holder_new (xdata, n, lower, n, upper, n);
}
