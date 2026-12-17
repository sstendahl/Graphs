[CCode (cprefix = "", lower_case_cprefix = "", cheader_filename = "utilities.h")]
namespace Graphs.CUtilities {
    [CCode (cname = "filter_nonfinite")]
    private extern int filter_nonfinite (
        [CCode (array_length = false)]
        double[] xdata,
        [CCode (array_length = false)]
        double[] ydata,
        size_t n
    );
}
