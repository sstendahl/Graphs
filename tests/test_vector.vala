// SPDX-License-Identifier: GPL-3.0-or-later
using Graphs;

private const double EPSILON = 1e-10;

private inline bool double_eq (double actual, double expected) {
    return Math.fabs (actual - expected) < EPSILON;
}

private void assert_value (double actual, double expected) {
    if (double_eq (actual, expected)) return;

    Test.fail_printf ("expected %lf, got %lf", expected, actual);
}

private void assert_vector (Vector actual, double[] expected) {
    if (actual.length != expected.length)
        Test.fail_printf ("length mismatch!");

    for (uint i = 0; i < actual.length; i++) {
        assert_value (actual[i], expected[i]);
    }
}

// Construction

private void test_vector_construction () {
    var v = new Vector.empty (3);

    assert (v.length == 3);
    assert_vector (v, { 0.0, 0.0, 0.0 });

    var empty = new Vector.empty ();
    assert (empty.length == 0);

    double[] input = { 1.0, 2.0, 3.0 };
    var initialized = new Vector (input);

    assert_vector (initialized, input);
}

private void test_vector_arange () {
    var v = new Vector.arange (5);

    assert_vector (v, { 0.0, 1.0, 2.0, 3.0, 4.0 });

    var empty = new Vector.arange (0);
    assert (empty.length == 0);

    var single = new Vector.arange (1);
    assert_vector (single, { 0.0 });
}

// Access

private void test_vector_get_set () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    assert (v.get (0) == 1.0);
    assert (v.get (1) == 2.0);
    assert (v.get (2) == 3.0);

    v.set (1, 42.0);

    assert (v.get (1) == 42.0);
}

// Copying and ownership

private void test_vector_copy () {
    var original = new Vector ({ 1.0, 2.0, 3.0 });
    var copy = original.copy ();

    assert_vector (copy, { 1.0, 2.0, 3.0 });

    copy.set (0, 99.0);

    assert (original.get (0) == 1.0);
    assert (copy.get (0) == 99.0);
}

private void test_vector_steal () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    double[] data = v.steal ();

    assert (data.length == 3);
    assert (data[0] == 1.0);
    assert (data[1] == 2.0);
    assert (data[2] == 3.0);
}

// Variant conversion

private void test_vector_variant_roundtrip () {
    var original = new Vector ({ 1.5, 2.5, 3.5 });

    Variant variant = original.to_variant ();
    var restored = new Vector.from_variant (variant);

    assert_vector (restored, { 1.5, 2.5, 3.5 });
}

private void test_vector_variant_empty () {
    var original = new Vector.empty ();

    Variant variant = original.to_variant ();
    var restored = new Vector.from_variant (variant);

    assert (restored.length == 0);
}

// Arithmetic

private void test_vector_add_constant () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    v.add_constant (5.0);

    assert_vector (v, { 6.0, 7.0, 8.0 });
}

private void test_vector_multiply_constant () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    v.multiply_constant (2.0);

    assert_vector (v, { 2.0, 4.0, 6.0 });
}

private void test_vector_set_constant () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    v.set_constant (7.5);

    assert_vector (v, { 7.5, 7.5, 7.5 });
}

private void test_vector_sum () {
    var v = new Vector ({ 1.0, 2.0, 3.0, 4.0 });

    assert_value (v.sum (), 10.0);
}

private void test_vector_mean () {
    var v = new Vector ({ 1.0, 2.0, 3.0, 4.0 });

    assert_value (v.mean (), 2.5);
}

// Statistics

private void test_vector_median () {
    var odd = new Vector ({ 1.0, 3.0, 2.0 });
    var even = new Vector ({ 1.0, 4.0, 2.0, 3.0 });

    assert_value (odd.median (), 2.0);
    assert_value (even.median (), 2.5);
}

private void test_vector_minmax () {
    var v = new Vector ({ 4.0, -2.0, 8.0, 1.0 });

    double min, max;

    assert (v.minmax (out min, out max));

    assert_value (min, -2.0);
    assert_value (max, 8.0);
}

private void test_vector_minmax_ignore_zero () {
    var v = new Vector ({ 0.0, 3.0, -2.0, 0.0, 8.0 });

    double min, max;

    assert (v.minmax (out min, out max, true));

    assert_value (min, -2.0);
    assert_value (max, 8.0);
}

private void test_vector_minmax_index () {
    var v = new Vector ({ 4.0, -2.0, 8.0, 1.0 });

    uint min_index, max_index;

    assert (v.minmax_index (out min_index, out max_index));

    assert (min_index == 1);
    assert (max_index == 2);
}

private void test_vector_midrange () {
    var v = new Vector ({ 2.0, 4.0, 6.0, 10.0 });

    assert_value (v.midrange (), 6.0);
}

private void test_vector_ssd () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    assert_value (v.ssd (),  2.0);
}

private void test_vector_variance () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    assert_value (v.variance (), 2.0 / 3.0);
}

private void test_vector_std_dev () {
    var v = new Vector ({ 1.0, 2.0, 3.0 });

    assert_value (v.std_dev (), Math.sqrt (2.0 / 3.0));
}

// Sorting

private void test_vector_is_sorted () {
    var sorted = new Vector ({ 1.0, 2.0, 3.0 });
    var unsorted = new Vector ({ 3.0, 1.0, 2.0 });

    assert (sorted.is_sorted ());
    assert (!unsorted.is_sorted ());
}

private void test_vector_sort () {
    var v = new Vector ({ 3.0, 1.0, 4.0, 2.0 });

    v.sort ();

    assert_vector (v, { 1.0, 2.0, 3.0, 4.0 });
}

private void test_vector_sorted_indices () {
    var v = new Vector ({ 30.0, 10.0, 20.0 });

    uint[] indices = v.sorted_indices ();

    assert (indices.length == 3);
    assert (indices[0] == 1);
    assert (indices[1] == 2);
    assert (indices[2] == 0);
}

private void test_vector_reordered () {
    var v = new Vector ({ 10.0, 20.0, 30.0 });

    var reordered = v.reordered ({ 2, 0, 1 });

    assert_vector (reordered, { 30.0, 10.0, 20.0 });

    // Reordering must not modify the original.
    assert_vector (v, { 10.0, 20.0, 30.0 });
}

// Equidistant sequences

private void test_vector_equidistant_linear () {
    var v = new Vector.empty (5);

    assert (v.fill_equidistant (0.0, 10.0, Scale.LINEAR));

    assert_vector (v, { 0.0, 2.5, 5.0, 7.5, 10.0 });
}

// Masking

private void test_vector_mask_between () {
    var v = new Vector ({ 1.0, 2.0, 3.0, 4.0, 5.0 });

    Gtk.Bitset mask = v.mask_between (2.0, 4.0);

    assert (mask.get_size () == 3);
}

private void test_vector_masked () {
    var v = new Vector ({ 1.0, 2.0, 3.0, 4.0, 5.0 });

    Gtk.Bitset mask = v.mask_between (2.0, 4.0);

    var selected = v.masked (mask);

    assert_vector (selected, { 2.0, 3.0, 4.0 });

    var inverted = v.masked (mask, true);

    assert_vector (inverted, { 1.0, 5.0 });
}

private void test_vector_set_masked () {
    var v = new Vector ({ 1.0, 2.0, 3.0, 4.0, 5.0 });
    var replacement = new Vector ({ 20.0, 40.0 });

    Gtk.Bitset mask = new Gtk.Bitset.empty ();
    mask.add (1);
    mask.add (3);

    v.set_masked (mask, replacement);

    assert_vector (v, { 1.0, 20.0, 3.0, 40.0, 5.0 });
}

// Test registration

public static int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/vector/construction", test_vector_construction);
    Test.add_func ("/vector/arange", test_vector_arange);

    Test.add_func ("/vector/access/get-set", test_vector_get_set);

    Test.add_func ("/vector/copy", test_vector_copy);
    Test.add_func ("/vector/steal", test_vector_steal);

    Test.add_func ("/vector/variant/roundtrip", test_vector_variant_roundtrip);
    Test.add_func ("/vector/variant/empty", test_vector_variant_empty);

    Test.add_func ("/vector/arithmetic/add", test_vector_add_constant);
    Test.add_func ("/vector/arithmetic/multiply", test_vector_multiply_constant);
    Test.add_func ("/vector/arithmetic/set", test_vector_set_constant);
    Test.add_func ("/vector/arithmetic/sum", test_vector_sum);
    Test.add_func ("/vector/arithmetic/mean", test_vector_mean);

    Test.add_func ("/vector/statistics/median", test_vector_median);
    Test.add_func ("/vector/statistics/minmax", test_vector_minmax);
    Test.add_func ("/vector/statistics/minmax-ignore-zero", test_vector_minmax_ignore_zero);
    Test.add_func ("/vector/statistics/minmax-index", test_vector_minmax_index);
    Test.add_func ("/vector/statistics/midrange", test_vector_midrange);
    Test.add_func ("/vector/statistics/ssd", test_vector_ssd);
    Test.add_func ("/vector/statistics/variance", test_vector_variance);
    Test.add_func ("/vector/statistics/std-dev", test_vector_std_dev);

    Test.add_func ("/vector/sorting/is-sorted", test_vector_is_sorted);
    Test.add_func ("/vector/sorting/sort", test_vector_sort);
    Test.add_func ("/vector/sorting/sorted-indices", test_vector_sorted_indices);
    Test.add_func ("/vector/sorting/reordered", test_vector_reordered);

    Test.add_func ("/vector/equidistant/linear", test_vector_equidistant_linear);

    Test.add_func ("/vector/masking/mask-between", test_vector_mask_between);
    Test.add_func ("/vector/masking/masked", test_vector_masked);
    Test.add_func ("/vector/masking/set-masked", test_vector_set_masked);

    return Test.run ();
}
