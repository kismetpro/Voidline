use super::*;

#[test]
fn legacy_units_retain_their_fixed_lengths() {
    for (text, seconds) in [
        ("0", 0),
        ("1M", 2_630_016),
        ("1m", 60),
        ("1 year 2 months", 31_557_600 + 2 * 2_630_016),
        ("1wk1.5days", 604_800 + 129_600),
        ("1hr 30mins", 5_400),
        ("15s 2min 45s", 180),
        ("0.5h30m", 3_600),
    ] {
        let parsed = text.parse::<Duration>().unwrap();
        assert_eq!(StdDuration::from(parsed), StdDuration::from_secs(seconds));
    }
}

#[test]
fn fractions_and_formatted_durations_round_trip_exactly() {
    let expected = StdDuration::new(1, 234_567_789);
    assert_eq!(parse_duration("1.234s0.567ms789ns"), Ok(expected));
    assert_eq!(parse_duration("1.234567s 0.789µs"), Ok(expected));
    assert_eq!(parse_duration("1.23456778900s"), Ok(expected));
    assert_eq!(
        parse_duration("0.0000000001m"),
        Ok(StdDuration::from_nanos(6))
    );
    for value in [StdDuration::ZERO, expected, StdDuration::MAX] {
        let text = format_duration(value).to_string();
        assert_eq!(parse_duration(&text), Ok(value), "{text}");
    }
}

#[test]
fn invalid_durations_never_round_or_wrap() {
    for text in [
        "",
        "1",
        "m",
        "1..5s",
        "1.s",
        "-1m",
        "1ms trailing",
        "0.0001us",
        "1.5ns",
        "0.00000005d",
        "18446744073709551616s",
        "18446744073709551615s1s",
        "18446744073709551615y",
    ] {
        assert_eq!(parse_duration(text), Err(InvalidTime), "{text}");
    }
}

#[test]
fn serde_and_directory_dates_use_utc_and_whole_or_nine_digit_seconds() {
    let instant = UNIX_EPOCH + StdDuration::from_millis(123);
    let nanos = "1970-01-01T00:00:00.123000000Z";
    assert_eq!(format_rfc3339(instant).to_string(), nanos);
    assert_eq!(parse_rfc3339(nanos), Ok(instant));
    assert_eq!(parse_rfc3339("1970-01-01T00:00:00.123+00:00"), Ok(instant));
    let weak = "1970-01-01 00:00:00.1230000009";
    assert_eq!(parse_rfc3339_weak(weak), Ok(instant));
    assert_eq!(parse_rfc3339(weak), Err(InvalidTime));
    let seconds = "1970-01-01T00:00:00Z";
    assert_eq!(format_rfc3339_seconds(instant).to_string(), seconds);
    assert_eq!(format_rfc3339(UNIX_EPOCH).to_string(), seconds);
    for text in [
        "1969-12-31T23:59:59Z",
        "2026-02-29 12:00:00",
        "2026-01-01T00:00:00+01:00",
        "2026-01-01T00:00:00.1+01:00",
        "2026-01-01T00:00:00Ztext",
        "2026-01-01T00:00:0é",
    ] {
        assert_eq!(parse_rfc3339_weak(text), Err(InvalidTime), "{text}");
    }
}
