#pragma once

#include "../graphs.h"

GraphsFitMetrics *fit_metrics (GraphsVector *ydata1, GraphsVector *ydata2,
                               GraphsVector *residuals_data, size_t n,
                               size_t n_params);

GraphsFillHolder *calculate_confidence (GraphsVector *x_fit,
                                        GraphsVector *y_fit,
                                        const gdouble *restrict covars,
                                        GraphsProgram **derivatives,
                                        gsize n_vars, gdouble c);
