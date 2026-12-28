namespace Graphs.CurveFitting {
    [CCode (cname = "fit_metrics", cheader_filename = "curve_fitting/c_helper.h")]
    private extern FitMetrics fit_metrics (
        Vector ydata1,
        Vector ydata2,
        Vector residuals,
        size_t n,
        size_t n_params
    );

    [CCode (cname = "calculate_confidence", cheader_filename = "curve_fitting/c_helper.h")]
    private extern FillHolder calculate_confidence (
        Vector x_fit,
        Vector y_fit,
        [CCode (array_length = false)]
        double[] covars,
        (unowned Program)[] derivatives,
        double c
    );
}
