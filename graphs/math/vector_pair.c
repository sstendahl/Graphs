#include "../graphs.h"

GraphsVectorPair *
graphs_vector_pair_filter_nonfinite (GraphsVectorPair *self)
{
  g_return_val_if_fail (self != NULL, NULL);

  const gsize n = graphs_vector_pair_get_length (self);

  const gdouble *restrict xdata = self->a->data;
  const gdouble *restrict ydata = self->b->data;

  gchar *mask = g_malloc_n (n, sizeof (gchar));
  gsize *prefix = g_malloc_n (n, sizeof (gsize));

  /* Build a mask for finite values */
#pragma omp parallel for
  for (gsize i = 0; i < n; ++i) {
    const gboolean finite = isfinite (ydata[i]);
    mask[i] = finite ? 1 : 0;
  }

  /* Build a prefix sum - carries loop depenency */
  int count = 0;
  for (gsize i = 0; i < n; ++i)
    {
      prefix[i] = count;
      count += mask[i];
    }

  GraphsVector *a = graphs_vector_new_empty (count);
  GraphsVector *b = graphs_vector_new_empty (count);

  gdouble *restrict new_xdata = a->data;
  gdouble *restrict new_ydata = b->data;

  /* Compact data in place */
#pragma omp parallel for
  for (gsize i = 0; i < n; ++i)
    {
      if (mask[i])
        {
          const gsize dst = prefix[i];
          new_xdata[dst] = xdata[i];
          new_ydata[dst] = ydata[i];
        }
    }

  g_free (mask);
  g_free (prefix);

  return graphs_vector_pair_new (a, b);
}
