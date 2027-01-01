//! The official API publishes one complete CSV response with inline profiles.
//! Keep it separate from the independently pinned rolling mirror cache.
use super::*;
use csv_core::{ReadRecordResult, Reader};

pub const OFFICIAL_URL: &str = "https://www.vpngate.net/api/iphone/";
const REQUIRED: [&str; 9] = [
    "HostName",
    "IP",
    "CountryShort",
    "CountryLong",
    "Score",
    "Ping",
    "Speed",
    "NumVpnSessions",
    "OpenVPN_ConfigData_Base64",
];

fn row(fields: [&str; 9]) -> Result<WireServer, DirectoryError> {
    let [host, ip, code, name, score, ping, speed, sessions, encoded] = fields;
    let hostname = host.trim().trim_end_matches('.').to_ascii_lowercase();
    let ip = ip.parse().map_err(|_| DirectoryError::InvalidDirectory)?;
    if encoded.len() > MAX_CONFIG_BYTES.div_ceil(3) * 4 {
        return Err(DirectoryError::SizeLimit);
    }
    let bytes = Zeroizing::new(
        STANDARD
            .decode(encoded)
            .map_err(|_| DirectoryError::InvalidDirectory)?,
    );
    let code = code.trim().to_ascii_uppercase();
    let metric = |v: &str| v.parse::<u64>().ok().filter(|n| *n <= MAX_SAFE_INTEGER);
    let wire = WireServer {
        id: node_id(&hostname, ip),
        hostname,
        ip: ip.to_string(),
        country_code: valid_country(&code).then_some(code),
        country_name: (!name.trim().is_empty()).then(|| name.trim().to_owned()),
        score: metric(score),
        ping_ms: metric(ping),
        speed_bps: metric(speed),
        num_vpn_sessions: metric(sessions),
        openvpn_config_base64: encoded.to_owned(),
        openvpn_config_sha256: hash(&bytes),
        openvpn_config_bytes: bytes.len(),
    };
    // Apply the same endpoint and directive restrictions as pinned profiles.
    if validate_server(&wire)?.0.unsupported_reason.is_some() {
        return Err(DirectoryError::UnsupportedProfile);
    }
    Ok(wire)
}

pub(super) fn parse(bytes: &[u8]) -> Result<WireDirectory, DirectoryError> {
    if bytes.len() > MAX_DIRECTORY_BYTES {
        return Err(DirectoryError::SizeLimit);
    }
    let invalid = DirectoryError::InvalidDirectory;
    let mut reader = Reader::new();
    let mut input = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes);
    let mut buffer = Zeroizing::new(vec![0; MAX_CONFIG_JSON_BYTES]);
    let mut ends = [0; 64];
    let mut columns = [0; REQUIRED.len()];
    let mut width = 0;
    let mut started = false;
    let mut ended = false;
    let mut records = 0;
    let mut servers = BTreeMap::new();
    loop {
        let (mut len, mut count) = (0, 0);
        let result = loop {
            let (result, read, written, fields) =
                reader.read_record(input, &mut buffer[len..], &mut ends[count..]);
            input = &input[read..];
            len += written;
            count += fields;
            if result != ReadRecordResult::InputEmpty {
                break result;
            }
        };
        match result {
            ReadRecordResult::End => break,
            ReadRecordResult::Record if !ended => {}
            ReadRecordResult::OutputFull | ReadRecordResult::OutputEndsFull => {
                return Err(DirectoryError::SizeLimit);
            }
            _ => return Err(invalid),
        }
        let record = std::str::from_utf8(&buffer[..len]).map_err(|_| invalid.clone())?;
        if ends[..count].iter().any(|&i| !record.is_char_boundary(i)) {
            return Err(invalid);
        }
        let field = |i: usize| &record[if i == 0 { 0 } else { ends[i - 1] }..ends[i]];
        if !started {
            if count != 1 || record != "*vpn_servers" {
                return Err(invalid);
            }
            started = true;
        } else if width == 0 {
            if count == 0 || !field(0).starts_with('#') {
                return Err(invalid);
            }
            let mut names = BTreeMap::new();
            for i in 0..count {
                let name = field(i);
                let name = if i == 0 { &name[1..] } else { name };
                if name.is_empty() || names.insert(name, i).is_some() {
                    return Err(invalid);
                }
            }
            for (slot, name) in columns.iter_mut().zip(REQUIRED) {
                *slot = *names.get(name).ok_or_else(|| invalid.clone())?;
            }
            width = count;
        } else if count == 1 && record == "*" {
            ended = true;
        } else {
            if count != width {
                return Err(invalid);
            }
            records += 1;
            if records > MAX_SERVERS {
                return Err(DirectoryError::SizeLimit);
            }
            // One unsupported volunteer must not hide all the other nodes.
            if let Ok(wire) = row(columns.map(field)) {
                servers.entry(wire.id.clone()).or_insert(wire);
            }
        }
    }
    if !ended || !servers.values().any(|s| s.country_code.is_some()) {
        return Err(invalid);
    }
    Ok(WireDirectory {
        schema_version: 1,
        source_csv_sha256: hash(bytes),
        server_count: servers.len(),
        servers: servers.into_values().collect(),
    })
}

pub(super) struct ActivePool {
    pub servers: Vec<ServerSummary>,
    pub mirror: Option<PoolCatalogue>,
    pub inline: Option<Catalogue>,
    pub time: u64,
    pub source: String,
    pub fetched: String,
    pub skip_raw: bool,
}

impl ActivePool {
    pub fn selected(&self, selection: &Selection) -> Result<&ServerSummary, DirectoryError> {
        self.servers
            .iter()
            .find(|s| s.id == selection.server_id && s.config_sha256 == selection.config_sha256)
            .ok_or(DirectoryError::StaleSelection)
    }

    /// Keep cached countries absent from the short CSV. Never transfer a
    /// probe verdict to a different configuration of the same volunteer.
    fn overlay(&mut self, catalogue: Catalogue, time: u64) -> Result<(), DirectoryError> {
        let stamp = jiff::Timestamp::from_millisecond(
            i64::try_from(time).map_err(|_| DirectoryError::InvalidDirectory)?,
        )
        .map_err(|_| DirectoryError::InvalidDirectory)?;
        let fetched = format!("{stamp:.3}");
        let mut existing = BTreeMap::new();
        for node in &mut self.servers {
            if let Some(meta) = &mut node.pool {
                meta.present_in_latest_source = false;
                existing.insert((&node.id, &node.config_sha256), meta);
            }
        }
        let mut nodes = catalogue.servers.clone();
        let mut ids = HashSet::new();
        for node in &mut nodes {
            ids.insert(node.id.clone());
            let mut metadata = existing
                .get(&(&node.id, &node.config_sha256))
                .map(|previous| (**previous).clone())
                .unwrap_or_else(|| PoolMetadata {
                    inline: true,
                    first_seen_at: fetched.clone(),
                    last_seen_at: fetched.clone(),
                    present_in_latest_source: true,
                    vpn_status: VpnProbeStatus::Unknown,
                    vpn_checked_at: None,
                    vpn_last_success_at: None,
                    vpn_https_ms: None,
                    scheduled_probe: None,
                    sweep_probe: None,
                    in_pool: true,
                });
            metadata.last_seen_at.clone_from(&fetched);
            metadata.inline = true;
            metadata.present_in_latest_source = true;
            node.pool = Some(metadata);
        }
        self.servers.retain(|s| !ids.contains(&s.id));
        self.servers.sort_by(|a, b| ListSort::Status.compare(a, b));
        nodes.append(&mut self.servers);
        nodes.truncate(MAX_SERVERS);
        self.servers = nodes;
        self.inline = Some(catalogue);
        self.time = time;
        self.fetched = fetched;
        self.source = OFFICIAL_URL.into();
        Ok(())
    }
}

impl CatalogueStore {
    fn load_official(&self) -> Result<Option<(Catalogue, u64)>, DirectoryError> {
        let path = self.directory.join("official-cache.json");
        let bytes = match bounded_read(&path, MAX_DIRECTORY_BYTES * 2) {
            Ok(bytes) => bytes,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(_) => return Err(DirectoryError::CacheIo),
        };
        let cache: CacheRecord =
            serde_json::from_slice(&bytes).map_err(|_| DirectoryError::InvalidDirectory)?;
        if cache.version != 1 || cache.source_url != OFFICIAL_URL {
            return Err(DirectoryError::InvalidDirectory);
        }
        let catalogue = Catalogue::validate(cache.document)?;
        if catalogue
            .servers
            .iter()
            .any(|s| s.unsupported_reason.is_some())
        {
            return Err(DirectoryError::InvalidDirectory);
        }
        Ok(Some((catalogue, cache.fetched_at_unix_ms)))
    }

    pub(super) fn load_active(&self) -> Result<Option<ActivePool>, DirectoryError> {
        let mirror = self.load_pool();
        let official = self.load_official();
        let mut active = match mirror {
            Ok(Some((pool, time, source, skip_raw))) => ActivePool {
                servers: pool
                    .nodes
                    .iter()
                    .map(|s| s.summary())
                    .collect::<Result<_, _>>()?,
                fetched: pool.index.source_fetched_at.clone(),
                mirror: Some(pool),
                inline: None,
                time,
                source,
                skip_raw,
            },
            _ if matches!(official, Ok(Some(_))) => ActivePool {
                servers: Vec::new(),
                mirror: None,
                inline: None,
                time: 0,
                source: String::new(),
                fetched: String::new(),
                skip_raw: false,
            },
            Err(error) => return Err(error),
            Ok(None) => return official.map(|_| None),
        };
        if let Ok(Some((catalogue, time))) = official
            && time > active.time
        {
            active.overlay(catalogue, time)?;
        }
        Ok(Some(active))
    }

    pub(super) fn save_official(
        &self,
        document: WireDirectory,
        time: u64,
    ) -> Result<(), DirectoryError> {
        let path = self.directory.join("official-cache.json");
        let file = stage_json(
            &path,
            &CacheRecord {
                version: 1,
                document,
                source_url: OFFICIAL_URL.into(),
                fetched_at_unix_ms: time,
            },
        )?;
        let _writer = favorites::STORE_WRITE
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        if let Ok(Some((_, previous))) = self.load_official()
            && previous > time
        {
            return Err(DirectoryError::InvalidDirectory);
        }
        file.persist(path).map_err(|_| DirectoryError::CacheIo)?;
        Ok(())
    }
}

#[cfg(test)]
pub(super) fn fixture() -> Vec<u8> {
    let mut csv = String::from(
        "\u{feff}*vpn_servers\r\n#HostName,IP,Score,Ping,Speed,CountryLong,CountryShort,NumVpnSessions,Message,OpenVPN_ConfigData_Base64\r\n",
    );
    let data: WireDirectory = serde_json::from_slice(&super::tests::fixture()).unwrap();
    for server in &data.servers {
        csv.push_str(&format!(
            "{},{},{},-,250,Japan,JP,7,\"a,b\r\nc\",{}\r\n",
            server.hostname,
            server.ip,
            server.score.unwrap(),
            server.openvpn_config_base64
        ));
    }
    csv.push('*');
    csv.into_bytes()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_csv_supports_quotes_bom_reordered_headers_and_an_unterminated_last_line() {
        let csv = fixture();
        let data = parse(&csv).unwrap();
        assert_eq!(data.server_count, 3);
        assert_eq!(data.source_csv_sha256, hash(&csv));
        let node = &data.servers[0];
        assert_eq!(node.country_code.as_deref(), Some("JP"));
        assert_eq!(node.ping_ms, None);
        assert_eq!(node.speed_bps, Some(250));
        assert_eq!(node.num_vpn_sessions, Some(7));
        assert!(approved_url(OFFICIAL_URL));
        assert_eq!(response_limit(OFFICIAL_URL), MAX_DIRECTORY_BYTES);
        assert!(!approved_url(&format!("{OFFICIAL_URL}?next=1")));
        assert!(!approved_url("https://www.vpngate.net/"));
    }

    #[test]
    fn malformed_or_empty_directory_is_not_published_and_bad_endpoints_are_skipped() {
        let text = String::from_utf8(fixture()).unwrap();
        for bad in [
            text.replace("*vpn_servers", "<html>"),
            text.replace("#HostName", "HostName"),
            text.replace("CountryShort", "IP"),
            text.replace("NumVpnSessions", "Sessions"),
            text.trim_end_matches('*').to_owned(),
            format!("{text}\r\nextra"),
            text.replace(",Japan,", ",Japan,more,"),
            text.replace(",JP,", ",ZZ,"),
            text.replace("c\",", "c\",!"),
        ] {
            assert!(parse(bad.as_bytes()).is_err());
        }
        let changed = text.replace("8.8.8.8", "1.2.3.4");
        assert_eq!(parse(changed.as_bytes()).unwrap().server_count, 2);
        assert!(parse(b"*vpn_servers\n#\xc2,\xa2\n*").is_err());
        let oversized = vec![0; MAX_DIRECTORY_BYTES + 1];
        assert_eq!(parse(&oversized).unwrap_err(), DirectoryError::SizeLimit);
    }
}
