namespace Graphs.CurveFitting {
    [CCode (cname = "fit_metrics", cheader_filename = "curve_fitting/c_helper.h")]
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

    [CCode (cname = "calculate_confidence", cheader_filename = "curve_fitting/c_helper.h")]
    private extern FillHolder calculate_confidence (
        [CCode (array_length = false)]
        double[] x_fit,
        double[] y_fit,
        [CCode (array_length = false)]
        double[] covars,
        (unowned Program)[] derivatives,
        double c
    );
}
