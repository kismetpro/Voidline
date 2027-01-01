//! Keep existing macro imports in Arti and the standalone network stack working.
#![no_std]
#![forbid(unsafe_code)]

pub use pastey::{expr, item, paste};

#[cfg(test)]
mod tests {
    use super::{expr, item, paste};

    item! {
        const [<HALF _ VALUE>]: u32 = 21;
    }

    paste! {
        fn [<double _ value>]() -> u32 {
            HALF_VALUE * 2
        }
    }

    #[test]
    fn expands_identifiers_in_items_and_expressions() {
        assert_eq!(expr! { [<double _ value>]() }, 42);
    }
}
