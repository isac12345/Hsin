//! Parser key=value per baris, padanan `Hsin.kv` (Kotlin): kunci dan nilai di-trim, baris tanpa kunci dilewati,
//! kunci ganda menimpa nilai (posisi kemunculan pertama dipertahankan).

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Kv(pub Vec<(String, String)>);

impl Kv {
    pub fn get(&self, k: &str) -> Option<&str> {
        self.0.iter().find(|(key, _)| key == k).map(|(_, v)| v.as_str())
    }
    pub fn contains(&self, k: &str) -> bool {
        self.get(k).is_some()
    }
    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }
}

pub fn parse_kv(text: &str) -> Kv {
    let mut m: Vec<(String, String)> = Vec::new();
    for line in text.lines() {
        let i = match line.find('=') {
            Some(i) if i > 0 => i,
            _ => continue,
        };
        let k = line[..i].trim();
        let v = line[i + 1..].trim();
        if let Some(e) = m.iter_mut().find(|(key, _)| key == k) {
            e.1 = v.to_string();
        } else {
            m.push((k.to_string(), v.to_string()));
        }
    }
    Kv(m)
}
