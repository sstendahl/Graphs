// SPDX-License-Identifier: GPL-3.0-or-later
using Graphs;

private void assert_date (string text, string expected, DateFormat format = DateFormat.YEAR_MONTH_DAY) {
    double days;
    if (!DateTimeUnit.parse_date (text, format, out days)) {
        Test.fail_printf ("%s could not be parsed", text);
        return;
    }
    string result = DateTimeUnit.to_datetime (days).format ("%Y-%m-%d %H:%M:%S");
    if (result != expected) Test.fail_printf ("%s should have been %s, but was %s", text, expected, result);
}

private void assert_invalid (string text, DateFormat format = DateFormat.YEAR_MONTH_DAY) {
    double days;
    if (DateTimeUnit.parse_date (text, format, out days)) Test.fail_printf ("%s should have been invalid", text);
}

private void test_iso8601 () {
    assert_date ("2024-01-15", "2024-01-15 00:00:00");
    assert_date ("2024-01-15T10:30", "2024-01-15 10:30:00");
    assert_date ("2024-01-15 10:30:45", "2024-01-15 10:30:45");
    assert_date ("2024-01-15T10:30:00Z", "2024-01-15 10:30:00");
    assert_date ("2024-01-15T10:30:00+02:00", "2024-01-15 08:30:00");
    assert_date ("2024-01-15T10:30+02:00", "2024-01-15 08:30:00");
    assert_date ("  2024-01-15  ", "2024-01-15 00:00:00");
}

private void test_date_formats () {
    assert_date ("15/01/2024", "2024-01-15 00:00:00", DateFormat.DAY_MONTH_YEAR);
    assert_date ("15.01.2024 10:30", "2024-01-15 10:30:00", DateFormat.DAY_MONTH_YEAR);
    assert_date ("01/02/2024", "2024-02-01 00:00:00", DateFormat.DAY_MONTH_YEAR);
    assert_date ("01/02/2024", "2024-01-02 00:00:00", DateFormat.MONTH_DAY_YEAR);
    assert_date ("01/02/2024", "2024-01-02 00:00:00");
    assert_date ("2024/1/5", "2024-01-05 00:00:00", DateFormat.DAY_MONTH_YEAR);
    assert_invalid ("15/01/2024", DateFormat.MONTH_DAY_YEAR);
}

private void test_two_digit_years () {
    assert_date ("1/15/24", "2024-01-15 00:00:00", DateFormat.MONTH_DAY_YEAR);
    assert_date ("1/15/68", "2068-01-15 00:00:00", DateFormat.MONTH_DAY_YEAR);
    assert_date ("1/15/69", "1969-01-15 00:00:00", DateFormat.MONTH_DAY_YEAR);
}

private void test_times () {
    assert_date ("10:30", "1970-01-01 10:30:00");
    assert_date ("10:30:15", "1970-01-01 10:30:15");
    assert_date ("12:30 AM", "1970-01-01 00:30:00");
    assert_date ("12:30 PM", "1970-01-01 12:30:00");
    assert_date ("1/15/2024 3:05pm", "2024-01-15 15:05:00", DateFormat.MONTH_DAY_YEAR);
    assert_date ("2024-01-15 10:30 UTC", "2024-01-15 10:30:00");
    assert_date ("2024-01-15 10:30 -0500", "2024-01-15 15:30:00");
    assert_date ("1/15/2024 3:05 PM -05:00", "2024-01-15 20:05:00", DateFormat.MONTH_DAY_YEAR);
}

private void test_days_since_epoch () {
    double days;
    DateTimeUnit.parse_date ("1970-01-01", DateFormat.YEAR_MONTH_DAY, out days);
    assert_true (days == 0);
    DateTimeUnit.parse_date ("2024-01-15 10:30", DateFormat.YEAR_MONTH_DAY, out days);
    assert_true (days == 19737.4375);
    DateTimeUnit.parse_date ("0001-01-01", DateFormat.YEAR_MONTH_DAY, out days);
    assert_true (days == -719162);
}

private void test_invalid () {
    assert_invalid ("2024-02-30");
    assert_invalid ("0000-01-01");
    assert_invalid ("25:00");
    assert_invalid ("13:00 PM");
    assert_invalid ("10:30+25:00");
    assert_invalid ("1/2/3");
    assert_invalid ("Jan 15 2024");
}

private void test_numbers_are_not_dates () {
    string[] numbers = {"42", "1.5", "-3", "1e3", "20240115", "1700000000", "1/2"};
    foreach (string text in numbers) {
        if (DateTimeUnit.looks_like_date (text)) Test.fail_printf ("%s should not look like a date", text);
    }
}

void main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/date-time/parse/iso8601", test_iso8601);
    Test.add_func ("/date-time/parse/date-formats", test_date_formats);
    Test.add_func ("/date-time/parse/two-digit-years", test_two_digit_years);
    Test.add_func ("/date-time/parse/times", test_times);
    Test.add_func ("/date-time/parse/days-since-epoch", test_days_since_epoch);
    Test.add_func ("/date-time/parse/invalid", test_invalid);
    Test.add_func ("/date-time/parse/numbers", test_numbers_are_not_dates);

    Test.run ();
}
