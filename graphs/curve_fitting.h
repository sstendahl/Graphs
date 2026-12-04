#pragma once

#include "graphs.h"

void fit_metrics (const gdouble *restrict ydata1,
                  const gdouble *restrict ydata2,
                  gdouble *restrict residuals_data, size_t n,
                  gdouble *r2, gdouble *rmse);

GraphsFillHolder* calculate_confidence (gdouble *x_fit, gdouble *y_fit, gsize n,
                                        const gdouble *restrict diag_covars,
                                        GraphsProgram **derivatives,
                                        gsize n_vars,gdouble c);
