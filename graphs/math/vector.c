#include <omp.h>

#include "../graphs.h"

#define MIN_LOG_VALUE 1e-300
#define MAX_LOG_VALUE 1e300

static inline gdouble
clamp_log_lower (gdouble x)
{
  return x < MIN_LOG_VALUE ? MIN_LOG_VALUE : x;
}

static gint
value_compare_func (gconstpointer ap, gconstpointer bp, gpointer user_data)
{
  (void)user_data;

  const gdouble a = *(const gdouble *)ap;
  const gdouble b = *(const gdouble *)bp;

  return (a > b) - (a < b);
}

static gint
index_compare_func (gconstpointer ap, gconstpointer bp, gpointer user_data)
{
  const gdouble *restrict data = (gdouble *)user_data;
  const gdouble a = data[*(const guint *)ap];
  const gdouble b = data[*(const guint *)bp];

  return (a > b) - (a < b);
}

void
graphs_vector_add_constant (GraphsVector *self, gdouble value)
{
  g_return_if_fail (self != NULL);

  gdouble *restrict data = self->data;
  const guint len = self->data_length1;

#pragma omp parallel for simd
  for (guint i = 0; i < len; i++)
    data[i] += value;
}

gboolean
graphs_vector_fill_equidistant (GraphsVector *self, gdouble start,
                                gdouble stop, GraphsScale scale)
{
  g_return_val_if_fail (self != NULL, FALSE);

  gdouble *restrict data = self->data;
  const guint len = self->data_length1;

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
        for (guint i = 0; i < len; i++)
          {
            const gdouble t = (gdouble)i * inv_steps;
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
        for (guint i = 0; i < len; i++)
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
        for (guint i = 0; i < len; i++)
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
        for (guint i = 0; i < len; i++)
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
        for (guint i = 0; i < len; i++)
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

gboolean
graphs_vector_is_sorted (GraphsVector *self)
{
  g_return_val_if_fail (self != NULL, FALSE);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  gboolean unsorted = false;

#pragma omp simd reduction(|| : unsorted)
  for (uint i = 1; i < len; i++)
    {
      if (data[i] < data[i - 1])
        unsorted = true;
    }

  return !unsorted;
}

GtkBitset *
graphs_vector_mask_between (GraphsVector *self, const gdouble min,
                            const gdouble max)
{
  g_return_val_if_fail (self != NULL, NULL);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  GtkBitset *mask = gtk_bitset_new_empty ();

#pragma omp simd
  for (guint i = 0; i < len; i++)
    {
      if (data[i] >= min && data[i] <= max)
        gtk_bitset_add (mask, i);
    }

  return mask;
}

GraphsVector *
graphs_vector_masked (GraphsVector *self, GtkBitset *mask, gboolean inverse)
{
  g_return_val_if_fail (self != NULL, NULL);
  g_return_val_if_fail (mask != NULL, NULL);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  const guint m_size = gtk_bitset_get_size (mask);
  const guint n = inverse ? len - m_size : m_size;

  GraphsVector *result = graphs_vector_new_empty (n);
  gdouble *restrict new_data = result->data;

  guint j = 0;
  for (guint i = 0; i < len; i++)
    {
      if (gtk_bitset_contains (mask, i) != inverse)
        new_data[j++] = data[i];
    }

  return result;
}

gdouble
graphs_vector_median (GraphsVector *self)
{
  g_return_val_if_fail (self != NULL, FALSE);

  const guint len = self->data_length1;

  gdouble *restrict copy = g_malloc_n (len, sizeof (gdouble));
  memcpy (copy, self->data, len * sizeof (gdouble));

  g_sort_array (copy, len, sizeof (gdouble), &value_compare_func, NULL);

  gdouble result = (len % 2)
                       ? copy[len / 2]
                       : (gdouble)(copy[len / 2 - 1] + copy[len / 2]) / 2.0;

  g_free (copy);

  return result;
}

gboolean
graphs_vector_minmax (GraphsVector *self, gdouble *restrict out_min,
                      gdouble *restrict out_max, gboolean ignore_zero)
{
  g_return_val_if_fail (self != NULL, FALSE);
  g_return_val_if_fail (out_min != NULL, FALSE);
  g_return_val_if_fail (out_max != NULL, FALSE);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  gdouble minv = INFINITY;
  gdouble maxv = -INFINITY;
  gboolean found = FALSE;

#pragma omp simd reduction(min : minv) reduction(max : maxv)                  \
    reduction(|| : found)
  for (guint i = 0; i < len; i++)
    {
      gdouble v = data[i];

      if (!isfinite (v) || (ignore_zero && v == 0.0))
        continue;

      found = TRUE;

      if (v < minv)
        minv = v;

      if (v > maxv)
        maxv = v;
    }

  if (!found)
    return FALSE;

  *out_min = minv;
  *out_max = maxv;

  return TRUE;
}

gboolean
graphs_vector_minmax_index (GraphsVector *self, guint *restrict out_min,
                            guint *restrict out_max, gboolean ignore_zero)
{
  g_return_val_if_fail (self != NULL, FALSE);
  g_return_val_if_fail (out_min != NULL, FALSE);
  g_return_val_if_fail (out_max != NULL, FALSE);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  gdouble minv = INFINITY;
  gdouble maxv = -INFINITY;
  gboolean found = FALSE;
  guint min = 0, max = 0;

  for (guint i = 0; i < len; i++)
    {
      gdouble v = data[i];

      if (!isfinite (v) || (ignore_zero && v == 0.0))
        continue;

      found = TRUE;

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

  if (!found)
    return FALSE;

  *out_min = min;
  *out_max = max;

  return TRUE;
}

void
graphs_vector_multiply_constant (GraphsVector *self, gdouble value)
{
  g_return_if_fail (self != NULL);

  gdouble *restrict data = self->data;
  const guint len = self->data_length1;

#pragma omp parallel for simd
  for (guint i = 0; i < len; i++)
    data[i] *= value;
}

GraphsVector *
graphs_vector_reordered (GraphsVector *self, guint *restrict indices,
                         gint ilen)
{
  g_return_val_if_fail (self != NULL, NULL);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  g_return_val_if_fail ((guint)ilen == len, NULL);

  GraphsVector *result = graphs_vector_new_empty (len);
  gdouble *restrict other_data = result->data;

#pragma omp parallel for simd
  for (guint i = 0; i < len; i++)
    other_data[i] = data[indices[i]];

  return result;
}

void
graphs_vector_set_aranged (GraphsVector *self)
{
  g_return_if_fail (self != NULL);

  gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  if (len == 0)
    return;

#pragma omp parallel for simd
  for (guint i = 0; i < len; i++)
    data[i] = i;
}

void
graphs_vector_set_constant (GraphsVector *self, gdouble value)
{
  g_return_if_fail (self != NULL);

  gdouble *restrict data = self->data;
  const guint len = self->data_length1;

#pragma omp parallel for simd
  for (guint i = 0; i < len; i++)
    data[i] = value;
}

void
graphs_vector_set_masked (GraphsVector *self, GtkBitset *mask,
                          GraphsVector *other)
{
  g_return_if_fail (self != NULL);
  g_return_if_fail (mask != NULL);
  g_return_if_fail (other != NULL);

  gdouble *restrict data = self->data;
  const gdouble *restrict other_data = other->data;
  const guint len = self->data_length1;

  if (gtk_bitset_is_empty (mask))
    return;

  g_return_if_fail (gtk_bitset_get_size (mask) != len);
  g_return_if_fail (gtk_bitset_get_maximum (mask) < len);

  guint i, j = 0;

  GtkBitsetIter iter;
  gtk_bitset_iter_init_first (&iter, mask, &i);

  do
    {
      data[i] = other_data[j++];
    }
  while (gtk_bitset_iter_next (&iter, &i));
}

void
graphs_vector_sort (GraphsVector *self)
{
  g_return_if_fail (self != NULL);

  g_sort_array (self->data, self->data_length1, sizeof (gdouble),
                &value_compare_func, NULL);
}

guint *
graphs_vector_sorted_indices (GraphsVector *self, gint *array_len)
{
  g_return_val_if_fail (self != NULL, NULL);

  const guint len = self->data_length1;

  guint *indices = g_malloc_n (len, sizeof (guint));

#pragma omp parallel for simd
  for (guint i = 0; i < len; i++)
    indices[i] = i;

  g_sort_array (indices, len, sizeof (guint), &index_compare_func, self->data);

  *array_len = len;
  return indices;
}

gdouble
graphs_vector_ssd (GraphsVector *self)
{
  g_return_val_if_fail (self != NULL, 0.0);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  const gdouble mean = graphs_vector_mean (self);

  gdouble ssd = 0.0;

#pragma omp simd reduction(+ : ssd)
  for (guint i = 0; i < len; i++)
    {
      const gdouble diff = data[i] - mean;

      ssd += diff * diff;
    }

  return ssd;
}

gdouble
graphs_vector_sum (GraphsVector *self)
{
  g_return_val_if_fail (self != NULL, 0.0);

  const gdouble *restrict data = self->data;
  const guint len = self->data_length1;

  gdouble sum = 0.0;

#pragma omp simd reduction(+ : sum)
  for (guint i = 0; i < len; i++)
    sum += data[i];

  return sum;
}
