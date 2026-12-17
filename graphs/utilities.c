#include "utilities.h"

#include <math.h>
#include <omp.h>
#include <stdlib.h>

gsize
filter_nonfinite (gdouble *xdata, gdouble *ydata, gsize n)
{
  if (!xdata || !ydata || n == 0)
    return 0;

  gchar *mask = (gchar *)g_malloc_n (n, sizeof (gchar));
  gsize *prefix = (gsize *)g_malloc_n (n, sizeof (gsize));

  if (!mask || !prefix)
    {
      free (mask);
      free (prefix);
      return 0;
    }

    /* Build a mask for finite values */
#pragma omp parallel for
  for (gsize i = 0; i < n; ++i)
    {
      mask[i] = isfinite (ydata[i]) ? 1 : 0;
    }

  /* Build a prefix sum - carries loop depenency */
  int count = 0;
  for (gsize i = 0; i < n; ++i)
    {
      prefix[i] = count;
      count += mask[i];
    }

    /* Compact data in place */
  for (gsize i = 0; i < n; ++i)
    {
      if (mask[i])
        {
          gsize dst = prefix[i];
          xdata[dst] = xdata[i];
          ydata[dst] = ydata[i];
        }
    }

  g_free (mask);
  g_free (prefix);

  return count;
}
