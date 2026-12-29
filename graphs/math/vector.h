#pragma once

#include <stdbool.h>
#include <stddef.h>

#include "graphs.h"

void _vector_add_constant (gdouble *restrict data, gsize len, gdouble value);

gboolean _vector_arange (gdouble *restrict data, gsize len);

gboolean _vector_fill_equidistant (gdouble *restrict data, gsize len,
                                   gdouble start, gdouble stop,
                                   GraphsScale scale);

bool _vector_is_sorted (const gdouble *restrict data, gsize len);

void _vector_mask_between (const gdouble *restrict data, gsize len,
                           GtkBitset *mask, const gdouble min,
                           const gdouble max);

void _vector_masked (const gdouble *restrict data, gsize len,
                     gdouble *restrict new_data, GtkBitset *mask,
                     gboolean inverse);

gboolean _vector_minmax (const gdouble *restrict data, gsize len,
                         gboolean ignore_zero, gdouble *out_min,
                         gdouble *out_max);

gboolean _vector_minmax_index (const gdouble *restrict data, gsize len,
                               gboolean ignore_zero, guint *out_min,
                               guint *out_max);

void _vector_multiply_constant (gdouble *restrict data, gsize len,
                                gdouble value);

void _vector_reordered (const gdouble *restrict data, gsize len,
                        gdouble *restrict other_data, guint *restrict indices);

guint *_vector_sorted_indices (gdouble *restrict data, gsize len,
                               int *array_len);

void _vector_set_constant (gdouble *restrict data, gsize len, gdouble value);

void _vector_set_masked (gdouble *restrict data, gsize len,
                         const GtkBitset *mask,
                         const gdouble *restrict other_data);

gdouble _vector_sum (gdouble *restrict data, gsize len);
