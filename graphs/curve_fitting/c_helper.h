#pragma once

#include "../graphs.h"

void fit_metrics (const gdouble *restrict ydata1,
                  const gdouble *restrict ydata2,
                  gdouble *restrict residuals_data, size_t n,
                  size_t n_params, gdouble *r2, gdouble *adjusted_r2,
                  gdouble *rmse, gdouble *sse);

GraphsFillHolder* calculate_confidence (GraphsVector *x_fit, GraphsVector *y_fit,
                                        const gdouble *restrict covars,
                                        GraphsProgram **derivatives,
                                        gsize n_vars,gdouble c);
