#include "c_helper.h"

GraphsFitMetrics *
fit_metrics (GraphsVector *ydata1, GraphsVector *ydata2,
             GraphsVector *residuals, size_t n, size_t n_params)
{
  const gdouble mean = graphs_vector_mean (ydata1);

  const gdouble *restrict ydata1_arr = ydata1->data;
  const gdouble *restrict ydata2_arr = ydata2->data;
  gdouble *restrict residuals_data = residuals->data;

  gdouble ss_res = 0.0;
  gdouble ss_tot = 0.0;

#pragma omp simd reduction(+ : ss_res, ss_tot)
  for (gsize i = 0; i < n; ++i)
    {
      const gdouble y = ydata1_arr[i];
      const gdouble r = y - ydata2_arr[i];
      const gdouble d = y - mean;
      residuals_data[i] = r;

      ss_res += r * r;
      ss_tot += d * d;
    }

  GraphsFitMetrics *metrics = graphs_fit_metrics_new ();
  metrics->sse = ss_res;
  metrics->rmse = sqrt (ss_res / (gdouble)n);
  const gdouble r2 = 1.0 - ss_res / ss_tot;
  metrics->r2 = r2;
  metrics->adjusted_r2
      = 1.0 - (1.0 - r2) * (gdouble)(n - 1) / (gdouble)(n - n_params);
  return metrics;
}

GraphsFillHolder *
calculate_confidence (GraphsVector *x_fit, GraphsVector *y_fit,
                      const gdouble *restrict covars,
                      GraphsProgram **derivatives, gsize n_vars, gdouble c)
{
  gsize n = graphs_vector_get_length (x_fit);

  // Evaluate derivatives
  GraphsVector **results = g_malloc_n (n_vars, sizeof (GraphsVector *));

  for (gsize i = 0; i < n_vars; i++)
    results[i] = graphs_program_eval (derivatives[i], x_fit);

  // Initialize accumulated variance
  gdouble *variance = g_malloc_n (n, sizeof (gdouble));

  // Accumulate full covariance contributions and abuse diagonal symmetry
  // (covars[j,k] = covars[k,j])
#pragma omp simd
  for (gsize i = 0; i < n; i++)
    {
      gdouble sum = 0.0;

      for (gsize j = 0; j < n_vars; j++)
        {
          const gdouble dj = results[j]->data[i];
          sum += covars[j * n_vars + j] * dj * dj;
          for (gsize k = j + 1; k < n_vars; k++)
            sum += 2.0 * covars[j * n_vars + k] * dj * results[k]->data[i];
        }

      variance[i] = sum;
    }

  for (gsize i = 0; i < n_vars; i++)
    g_object_unref (results[i]);
  g_free (results);

  // Convert variance to confidence and apply band
  GraphsVector *xdata = graphs_vector_new_empty (n);
  GraphsVector *lower = graphs_vector_new_empty (n);
  GraphsVector *upper = graphs_vector_new_empty (n);
#pragma omp simd
  for (gsize i = 0; i < n; i++)
    {
      const gdouble confidence = c * sqrt (MAX (variance[i], 0.0));
      const gdouble y = y_fit->data[i];
      upper->data[i] = y + confidence;
      lower->data[i] = y - confidence;
      xdata->data[i] = x_fit->data[i];
    }

  g_free (variance);

  return graphs_fill_holder_new (xdata, lower, upper);
}
