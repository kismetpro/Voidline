//! The subset of humantime 2 used by Arti, humantime-serde and console-subscriber.
//! Keep fixed-length timeout units and UTC-only dates at this boundary.
#![forbid(unsafe_code)]

use std::fmt;
use std::str::FromStr;
use std::time::{Duration as StdDuration, SystemTime, UNIX_EPOCH};

use jiff::fmt::StdFmtWrite;
use jiff::fmt::friendly::{Designator, SpanParser, SpanPrinter};
use jiff::{Timestamp, civil::DateTime, tz::Offset};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct InvalidTime;

impl fmt::Display for InvalidTime {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("invalid or out-of-range time")
    }
}

impl std::error::Error for InvalidTime {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Duration(StdDuration);

impl From<StdDuration> for Duration {
    fn from(value: StdDuration) -> Self {
        Self(value)
    }
}

impl From<Duration> for StdDuration {
    fn from(value: Duration) -> Self {
        value.0
    }
}

impl FromStr for Duration {
    type Err = InvalidTime;

    fn from_str(text: &str) -> Result<Self, InvalidTime> {
        parse_duration(text).map(Self)
    }
}

pub type FormattedDuration = Duration;

pub fn format_duration(value: StdDuration) -> FormattedDuration {
    Duration(value)
}

impl fmt::Display for Duration {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        SpanPrinter::new()
            .designator(Designator::HumanTime)
            .print_unsigned_duration(&self.0, StdFmtWrite(f))
            .map_err(|_| fmt::Error)
    }
}

/// Parse each component separately. Legacy files can repeat units, use them
/// out of order, or include several fractional components in one timeout.
pub fn parse_duration(text: &str) -> Result<StdDuration, InvalidTime> {
    let mut rest = text.trim();
    if rest.is_empty() {
        return Err(InvalidTime);
    }
    let mut total = StdDuration::ZERO;
    if rest == "0" {
        return Ok(total);
    }
    while !rest.is_empty() {
        let after_number = rest.trim_start_matches(|c: char| c.is_ascii_digit() || c == '.');
        let number = &rest[..rest.len() - after_number.len()];
        let after_space = after_number.trim_start();
        let tail = after_space.trim_start_matches(|c: char| c.is_ascii_alphabetic() || c == 'µ');
        let unit = &after_space[..after_space.len() - tail.len()];
        let part = parse_component(&rest[..rest.len() - tail.len()], number, unit)?;
        total = total.checked_add(part).ok_or(InvalidTime)?;
        rest = tail.trim_start();
    }
    Ok(total)
}

fn parse_component(token: &str, number: &str, unit: &str) -> Result<StdDuration, InvalidTime> {
    let (whole, fraction) = match number.split_once('.') {
        Some((_, "")) => return Err(InvalidTime),
        Some((whole, digits)) => (whole, digits),
        None => (number, ""),
    };
    let value = whole.parse::<u64>().map_err(|_| InvalidTime)?;
    // A timeout has no calendar reference. Preserve the old fixed seconds
    // for days and larger units, including uppercase M for months.
    let seconds = match unit {
        "years" | "year" | "yrs" | "yr" | "y" => 31_557_600,
        "months" | "month" | "M" => 2_630_016,
        "weeks" | "week" | "wks" | "wk" | "w" => 604_800,
        "days" | "day" | "d" => 86_400,
        "hours" | "hour" | "hrs" | "hr" | "h" => 3_600,
        "minutes" | "minute" | "mins" | "min" | "m" => {
            let whole = StdDuration::from_secs(value.checked_mul(60).ok_or(InvalidTime)?);
            let nanos = scaled_fraction(fraction, 60_000_000_000)?;
            return whole
                .checked_add(StdDuration::from_nanos(nanos))
                .ok_or(InvalidTime);
        }
        _ => {
            // Reject precision that Jiff would otherwise silently truncate.
            let precision = match unit {
                "seconds" | "second" | "secs" | "sec" | "s" => 9,
                "millis" | "msec" | "ms" => 6,
                "usec" | "us" | "µs" => 3,
                "nanos" | "nsec" | "ns" if !number.contains('.') => 0,
                _ => return Err(InvalidTime),
            };
            if fraction.trim_end_matches('0').len() > precision {
                return Err(InvalidTime);
            }
            // Discard only trailing zeroes beyond Jiff's nine-digit limit.
            if fraction.len() > 9 {
                let shortened = format!("{value}.{}{unit}", &fraction[..9]);
                return SpanParser::new()
                    .parse_unsigned_duration(shortened)
                    .map_err(|_| InvalidTime);
            }
            return SpanParser::new()
                .parse_unsigned_duration(token)
                .map_err(|_| InvalidTime);
        }
    };
    let whole = value.checked_mul(seconds).ok_or(InvalidTime)?;
    let extra = scaled_fraction(fraction, seconds)?;
    let total = whole.checked_add(extra).ok_or(InvalidTime)?;
    Ok(StdDuration::from_secs(total))
}

fn scaled_fraction(fraction: &str, factor: u64) -> Result<u64, InvalidTime> {
    let fraction = fraction.trim_end_matches('0');
    if fraction.is_empty() {
        return Ok(0);
    }
    let digits = fraction.parse::<u64>().map_err(|_| InvalidTime)?;
    let exponent = u32::try_from(fraction.len()).map_err(|_| InvalidTime)?;
    let scale = 10_u64.checked_pow(exponent).ok_or(InvalidTime)?;
    let scaled = digits.checked_mul(factor).ok_or(InvalidTime)?;
    if !scaled.is_multiple_of(scale) {
        return Err(InvalidTime);
    }
    Ok(scaled / scale)
}

pub fn parse_rfc3339(text: &str) -> Result<SystemTime, InvalidTime> {
    if text.as_bytes().get(10) != Some(&b'T') || !has_utc_suffix(text) {
        return Err(InvalidTime);
    }
    parse_rfc3339_weak(text)
}

fn has_utc_suffix(text: &str) -> bool {
    text.ends_with('Z') || text.ends_with("+00:00")
}

/// The serde adapter also reads space-separated UTC dates without a suffix.
pub fn parse_rfc3339_weak(text: &str) -> Result<SystemTime, InvalidTime> {
    let local = text
        .strip_suffix('Z')
        .or_else(|| text.strip_suffix("+00:00"))
        .unwrap_or(text);
    let (base, suffix) = local.split_at_checked(19).ok_or(InvalidTime)?;
    let bytes = base.as_bytes();
    if bytes[4] != b'-'
        || bytes[7] != b'-'
        || !matches!(bytes[10], b'T' | b' ')
        || bytes[13] != b':'
        || bytes[16] != b':'
    {
        return Err(InvalidTime);
    }
    let date = if suffix.is_empty() {
        base
    } else {
        let digits = suffix.strip_prefix('.').ok_or(InvalidTime)?;
        if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
            return Err(InvalidTime);
        }
        &local[..20 + digits.len().min(9)]
    };
    let civil = date.parse::<DateTime>().map_err(|_| InvalidTime)?;
    let timestamp = Offset::UTC.to_timestamp(civil).map_err(|_| InvalidTime)?;
    let time = SystemTime::try_from(timestamp).map_err(|_| InvalidTime)?;
    if time < UNIX_EPOCH {
        return Err(InvalidTime);
    }
    Ok(time)
}

#[derive(Debug, Clone, Copy)]
pub struct Rfc3339Timestamp {
    time: SystemTime,
    seconds_only: bool,
}

pub fn format_rfc3339(time: SystemTime) -> Rfc3339Timestamp {
    Rfc3339Timestamp {
        time,
        seconds_only: false,
    }
}

pub fn format_rfc3339_seconds(time: SystemTime) -> Rfc3339Timestamp {
    Rfc3339Timestamp {
        time,
        seconds_only: true,
    }
}

impl fmt::Display for Rfc3339Timestamp {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let Ok(timestamp) = Timestamp::try_from(self.time) else {
            return f.write_str("out-of-range timestamp");
        };
        if self.seconds_only || timestamp.subsec_nanosecond() == 0 {
            write!(f, "{timestamp:.0}")
        } else {
            write!(f, "{timestamp:.9}")
        }
    }
}

#[cfg(test)]
mod tests;
