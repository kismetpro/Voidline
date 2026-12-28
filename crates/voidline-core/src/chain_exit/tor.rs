//! Managed Tor exit. No imported endpoint or credential belongs here.
use super::*;

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TorProfile {
    /// ISO 3166-1 alpha-2 exit country. None asks Tor for any country.
    pub country: Option<String>,
}

impl TorProfile {
    pub fn validate(&self) -> Result<(), ImportError> {
        if let Some(country) = &self.country
            && !voidline_geo::CountryCode::parse(country).is_ok_and(|code| code.as_str() == country)
        {
            return Err(ImportError::new(0, "tor_country", "invalid_selection"));
        }
        Ok(())
    }
}

/// Build the managed selection used by a Tor chain exit or regional helper.
pub fn selection(
    country: Option<&str>,
    cache_dir: Option<std::path::PathBuf>,
) -> Result<
    (
        crate::vpngate::ServerSummary,
        crate::vpngate::PreparedProfile,
    ),
    ImportError,
> {
    let profile = TorProfile {
        country: country.map(str::to_owned),
    };
    profile.validate()?;
    let parsed = ValidatedProfile::Tor(profile);
    let mut summary = parsed.summary("Tor", Uuid::nil(), Uuid::nil())?;
    summary.source = ChainSource::Tor;
    let server = summary.server_summary();
    let mut prepared =
        crate::vpngate::PreparedProfile::imported(summary, parsed, ImportSecrets::default());
    prepared.tor_cache_dir = cache_dir;
    Ok((server, prepared))
}
