//! CrowdNavia unified Rust backend — library crate (the binary in `main.rs`
//! wires it into a runnable server; integration tests reuse it directly).

pub mod auth;
pub mod config;
pub mod error;
pub mod firebase;
pub mod jobs;
pub mod models;
pub mod routes;
pub mod services;
pub mod state;
pub mod test_support;
