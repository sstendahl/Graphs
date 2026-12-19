#include "vector.h"

#include <math.h>
#include <omp.h>
#include <stdlib.h>

#define MIN_LOG_VALUE 1e-300
#define MAX_LOG_VALUE 1e300

static inline gdouble
clamp_log_lower (gdouble x)
{
  return x < MIN_LOG_VALUE ? MIN_LOG_VALUE : x;
}

static gint
index_compare_func (gconstpointer ap, gconstpointer bp, gpointer user_data)
{
  const gdouble *restrict data = (gdouble *)user_data;
  const gdouble a = data[*(guint *)ap];
  const gdouble b = data[*(guint *)bp];

  if (a < b)
    return -1;
  if (a > b)
    return 1;
  return 0;
}

void
_vector_add_constant (gdouble *restrict data, gsize len, gdouble value)
{
#pragma omp parallel for simd
  for (gsize i = 0; i < len; i++)
    data[i] += value;
}

gboolean
_vector_arange (gdouble *restrict data, gsize len)
{
  if (len == 0)
    return FALSE;

#pragma omp parallel for simd
  for (gsize i = 0; i < len; i++)
    data[i] = i;

  return TRUE;
}

gboolean
_vector_fill_equidistant (gdouble *restrict data, gsize len, gdouble start,
                          gdouble stop, GraphsScale scale)
{
  if (len < 2)
    return FALSE;

  const gdouble inv_steps = 1.0 / (gdouble)(len - 1);

  switch (scale)
    {
    case GRAPHS_SCALE_LINEAR:
    case GRAPHS_SCALE_RADIANS:
      {
        const gdouble delta = stop - start;

#pragma omp parallel for simd
        for (gsize i = 0; i < len; i++)
          {
            const double t = (gdouble)i * inv_steps;
            data[i] = start + t * delta;
          }

        break;
      }

    case GRAPHS_SCALE_LOG:
      {
        start = clamp_log_lower (start);

        if (!isfinite (stop))
          stop = MAX_LOG_VALUE;

        const gdouble log_start = log10 (start);
        const gdouble log_stop = log10 (stop);
        const gdouble delta = log_stop - log_start;

#pragma omp parallel for simd
        for (gsize i = 0; i < len; i++)
          {
            const gdouble t = (gdouble)i * inv_steps;

            data[i] = pow (10.0, log_start + t * delta);
          }

        break;
      }

    case GRAPHS_SCALE_LOG2:
      {
        start = clamp_log_lower (start);

        if (!isfinite (stop))
          stop = MAX_LOG_VALUE;

        const gdouble log_start = log2 (start);
        const gdouble log_stop = log2 (stop);
        const gdouble delta = log_stop - log_start;

#pragma omp parallel for simd
        for (gsize i = 0; i < len; i++)
          {
            const gdouble t = (gdouble)i * inv_steps;

            data[i] = exp2 (log_start + t * delta);
          }

        break;
      }

    case GRAPHS_SCALE_SQUAREROOT:
      {
        start = clamp_log_lower (start);

        const gdouble sqrt_start = sqrt (start);
        const gdouble sqrt_stop = sqrt (stop);
        const gdouble delta = sqrt_stop - sqrt_start;

#pragma omp parallel for simd
        for (gsize i = 0; i < len; i++)
          {
            const gdouble t = (gdouble)i * inv_steps;

            const gdouble v = sqrt_start + t * delta;

            data[i] = v * v;
          }

        break;
      }

    case GRAPHS_SCALE_INVERSE:
      {
        const gdouble inv_start = 1.0 / start;
        const gdouble inv_stop = 1.0 / stop;
        const gdouble delta = inv_stop - inv_start;

#pragma omp parallel for simd
        for (gsize i = 0; i < len; i++)
          {
            const gdouble t = (gdouble)i * inv_steps;

            data[i] = 1.0 / (inv_start + t * delta);
          }

        break;
      }

    default:
      return FALSE;
    }

  return TRUE;
}

bool
_vector_is_sorted (const gdouble *restrict data, gsize len)
{
  gboolean unsorted = false;

#pragma omp simd reduction(|| : unsorted)
  for (uint i = 1; i < len; i++)
    {
      if (data[i] < data[i - 1])
        unsorted = true;
    }

  return !unsorted;
}

void
_vector_mask_between (const gdouble *restrict data, gsize len, GtkBitset *mask,
                      const gdouble min, const gdouble max)
{
#pragma omp simd
  for (guint i = 0; i < len; i++)
    {
      if (data[i] >= min && data[i] <= max)
        gtk_bitset_add (mask, i);
    }
}

void
_vector_masked (const gdouble *restrict data, gsize len,
                gdouble *restrict new_data, GtkBitset *mask, gboolean inverse)
{
  guint j = 0;
  for (guint i = 0; i < len; i++)
    {
      if (gtk_bitset_contains (mask, i) != inverse)
        new_data[j++] = data[i];
    }
}

gboolean
_vector_minmax (const gdouble *restrict data, gsize len, gboolean ignore_zero,
                gdouble *restrict out_min, gdouble *restrict out_max)
{
  if (!data || !out_min || !out_max || len == 0)
    return FALSE;

  gdouble minv = INFINITY;
  gdouble maxv = -INFINITY;
  gboolean found = FALSE;

/*
 * OpenMP SIMD reductions:
 * - reduction(min:maxv)
 * - reduction(max:minv)
 *
 * We cannot safely reduce a bool, so track validity separately.
 */
#pragma omp simd reduction(min : minv) reduction(max : maxv)
  for (gsize i = 0; i < len; i++)
    {
      gdouble v = data[i];

      if (!isfinite (v) || (ignore_zero && v == 0.0))
        continue;

      if (v < minv)
        minv = v;

      if (v > maxv)
        maxv = v;
    }

/*
 * Second pass to determine whether at least one
 * valid value existed.
 *
 * This keeps the SIMD loop vectorizable.
 */
#pragma omp simd reduction(|| : found)
  for (gsize i = 0; i < len; i++)
    {
      gdouble v = data[i];

      if (!isfinite (v) || (ignore_zero && v == 0.0))
        continue;

      found = TRUE;
    }

  if (!found)
    return FALSE;

  *out_min = minv;
  *out_max = maxv;

  return TRUE;
}

gboolean
_vector_minmax_index (const gdouble *restrict data, gsize len,
                      gboolean ignore_zero, guint *restrict out_min,
                      guint *restrict out_max)
{
  if (!data || !out_min || !out_max || len == 0)
    return FALSE;

  gdouble minv = INFINITY;
  gdouble maxv = -INFINITY;
  gboolean found = FALSE;
  guint min = 0, max = 0;

/*
 * OpenMP SIMD reductions:
 * - reduction(min:maxv)
 * - reduction(max:minv)
 *
 * We cannot safely reduce a bool, so track validity separately.
 */
  for (gsize i = 0; i < len; i++)
    {
      gdouble v = data[i];

      if (!isfinite (v) || (ignore_zero && v == 0.0))
        continue;

      if (v < minv)
        {
          minv = v;
          min = i;
        }

      if (v > maxv)
        {
          maxv = v;
          max = i;
        }
    }

/*
 * Second pass to determine whether at least one
 * valid value existed.
 *
 * This keeps the SIMD loop vectorizable.
 */
#pragma omp simd reduction(|| : found)
  for (gsize i = 0; i < len; i++)
    {
      gdouble v = data[i];

      if (!isfinite (v) || (ignore_zero && v == 0.0))
        continue;

      found = TRUE;
    }

  if (!found)
    return FALSE;

  *out_min = min;
  *out_max = max;

  return TRUE;
}

void
_vector_multiply_constant (gdouble *restrict data, gsize len, gdouble value)
{
#pragma omp parallel for simd
  for (gsize i = 0; i < len; i++)
    data[i] *= value;
}

void
_vector_reordered (const gdouble *restrict data, gsize len,
                   gdouble *restrict other_data, guint *restrict indices)
{
#pragma omp parallel for simd
  for (guint i = 0; i < len; i++)
    other_data[i] = data[indices[i]];
}

guint *
_vector_sorted_indices (gdouble *restrict data, gsize len, int *array_len)
{
  guint *indices = g_new (guint, len);

#pragma omp parallel for simd
  for (gsize i = 0; i < len; i++)
    indices[i] = i;

  g_sort_array (indices, len, sizeof (guint), &index_compare_func, data);

  *array_len = len;
  return indices;
}

void
_vector_set_constant (gdouble *restrict data, gsize len, gdouble value)
{
#pragma omp parallel for simd
  for (gsize i = 0; i < len; i++)
    data[i] = value;
}

void
_vector_set_masked (gdouble *restrict data, gsize len, const GtkBitset *mask,
                    const gdouble *restrict other_data)
{
  guint i, j = 0;

  GtkBitsetIter iter;
  gtk_bitset_iter_init_first (&iter, mask, &i);

  do
    {
      data[i] = other_data[j++];
    }
  while (gtk_bitset_iter_next (&iter, &i));
}
