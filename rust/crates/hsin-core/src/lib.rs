//! Inti HSIN dalam Rust. Hanya `std`: tidak ada dependensi, supaya build di CI tidak bergantung jaringan
//! dan ukuran `.so` tetap kecil. Setiap parser punya golden test dari keluaran asli `hsinctl`.

pub mod adapt;
pub mod catalog;
pub mod adaptmath;
pub mod diagnose;
pub mod fpsd;
pub mod gamesheet;
pub mod governor;
pub mod kv;
pub mod log;
pub mod models;
pub mod proto;
pub mod settings;
pub mod procid;
pub mod store;
pub mod uibus;
pub mod status;
