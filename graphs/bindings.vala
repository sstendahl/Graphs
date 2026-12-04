[CCode (cprefix = "", lower_case_cprefix = "", cheader_filename = "utilities.h")]
namespace Graphs.CUtilities {

    [CCode (cname = "array_minmax")]
    private extern bool array_minmax (
        [CCode (array_length = true)]
        double[] data,
        bool ignore_zero,
        out double out_min,
        out double out_max
    );

    [CCode (cname = "fill_double")]
    private extern void fill_double (
        [CCode (array_length = true)]
        double[] output,
        double value
    );

    [CCode (cname = "arange")]
    private extern bool arange (
        [CCode (array_length = true)]
        double[] output
    );

    [CCode (cname = "create_equidistant_data")]
    private extern bool create_equidistant_data (
        double start,
        double stop,
        Scale scale,
        [CCode (array_length = true)]
        double[] out
    );

    [CCode (cname = "filter_nonfinite")]
    private extern int filter_nonfinite (
        [CCode (array_length = false)]
        double[] xdata,
        [CCode (array_length = false)]
        double[] ydata,
        size_t n
    );

    [CCode (cname = "array_sum")]
    private extern void array_sum (
        [CCode (array_length = false)]
        double[] output,
        [CCode (array_length = false)]
        double[] a,
        [CCode (array_length = false)]
        double[] b,
        size_t n
    );

    [CCode (cname = "array_diff")]
    private extern void array_diff (
        [CCode (array_length = false)]
        double[] output,
        [CCode (array_length = false)]
        double[] a,
        [CCode (array_length = false)]
        double[] b,
        size_t n
    );

    [CCode (cname = "fit_metrics", cheader_filename = "curve_fitting.h")]
    private extern void fit_metrics (
        [CCode (array_length = false)]
        double[] ydata1,
        [CCode (array_length = false)]
        double[] ydata2,
        [CCode (array_length = false)]
        double[] residuals,
        size_t n,
        out double r2,
        out double rmse
    );

    [CCode (cname = "calculate_confidence", cheader_filename = "curve_fitting.h")]
    private extern FillHolder calculate_confidence (
        [CCode (array_length = false)]
        double[] x_fit,
        double[] y_fit,
        [CCode (array_length = false)]
        double[] diag_covars,
        (unowned Program)[] derivatives,
        double c
    );
}
