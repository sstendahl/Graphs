#pragma once

#include <stdbool.h>
#include <stddef.h>

#include "graphs.h"

gboolean _vector_arange (gdouble *restrict data, gsize len);

void _vector_copy (const gdouble *restrict data, gsize len,
                   gdouble *restrict out);

gboolean _vector_fill_equidistant (gdouble *restrict data, gsize len,
                                   gdouble start, gdouble stop,
                                   GraphsScale scale);

gboolean _vector_minmax (const gdouble *restrict data, gsize len,
                         gboolean ignore_zero,
                         gdouble *out_min, gdouble *out_max);

void _vector_set_constant (gdouble *restrict data, gsize len, gdouble value);
