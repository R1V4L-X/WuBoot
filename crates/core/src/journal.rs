use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

use crate::{BootMethod, Error, Firmware, Result};

const JOURNAL_DIR: &str = "C:\\WuBoot";
const JOURNAL_FILE: &str = "C:\\WuBoot\\installations.json";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Installation {
    pub id: String,
    pub label: String,
    pub vhd_path: PathBuf,
    pub edition: String,
    pub method: BootMethod,
    pub firmware: Firmware,
    pub bcd_id: String,
    pub bcd_backup: PathBuf,
    pub created: String,
}

#[derive(Debug, Default, Serialize, Deserialize)]
pub struct Journal {
    pub installations: Vec<Installation>,
}

impl Journal {
    pub fn load() -> Result<Self> {
        let path = Path::new(JOURNAL_FILE);
        if !path.exists() {
            return Ok(Journal::default());
        }
        let data = fs::read_to_string(path)?;
        let journal: Journal = serde_json::from_str(&data)?;
        Ok(journal)
    }

    pub fn save(&self) -> Result<()> {
        let dir = Path::new(JOURNAL_DIR);
        if !dir.exists() {
            fs::create_dir_all(dir)?;
        }
        let data = serde_json::to_string_pretty(self)?;
        fs::write(JOURNAL_FILE, data)?;
        Ok(())
    }

    pub fn add(&mut self, installation: Installation) -> Result<()> {
        self.installations.push(installation);
        self.save()
    }

    pub fn remove(&mut self, id: &str) -> Result<Installation> {
        let pos = self
            .installations
            .iter()
            .position(|i| i.id == id)
            .ok_or_else(|| Error::InstallationNotFound(id.to_string()))?;
        let inst = self.installations.remove(pos);
        self.save()?;
        Ok(inst)
    }

    pub fn find(&self, id: &str) -> Option<&Installation> {
        self.installations.iter().find(|i| i.id == id)
    }

    pub fn generate_id() -> String {
        use std::time::{SystemTime, UNIX_EPOCH};
        let ts = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        format!("wb-{:x}", ts)
    }
}
