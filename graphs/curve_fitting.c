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
                      const gdouble *restrict covars,
                      GraphsProgram **derivatives, gsize n_vars, gdouble c) {
  // Evaluate derivatives
  gdouble **results = g_malloc_n (n_vars, sizeof (gdouble *));

#pragma omp parallel for
  for (gsize i = 0; i < n_vars; i++)
    results[i] = graphs_program_eval (derivatives[i], x_fit, n, NULL);

  // Initialize accumulated variance
  gdouble *variance = g_malloc_n (n, sizeof (gdouble));

  // Accumulate full covariance contributions and abuse diagonal symmetry
  // (covars[j,k] = covars[k,j])
#pragma omp simd
  for (gsize i = 0; i < n; i++) {
    gdouble sum = 0.0;

    for (gsize j = 0; j < n_vars; j++) {
      const gdouble dj = results[j][i];
      sum += covars[j * n_vars + j] * dj * dj;
      for (gsize k = j + 1; k < n_vars; k++) {
        sum += 2.0 * covars[j * n_vars + k] * dj * results[k][i];
      }
    }

    variance[i] = sum;
  }

  for (gsize i = 0; i < n_vars; i++)
    g_free (results[i]);

  // Convert variance to confidence and apply band
  gdouble *xdata = g_malloc_n (n, sizeof (gdouble));
  gdouble *lower = g_malloc_n (n, sizeof (gdouble));
  gdouble *upper = g_malloc_n (n, sizeof (gdouble));
#pragma omp simd
  for (gsize i = 0; i < n; i++) {
    const gdouble confidence = c * sqrt (MAX (variance[i], 0.0));
    const gdouble y = y_fit[i];
    upper[i] = y + confidence;
    lower[i] = y - confidence;
    xdata[i] = x_fit[i];
  }

  g_free (variance);

  return graphs_fill_holder_new (xdata, n, lower, n, upper, n);
}
