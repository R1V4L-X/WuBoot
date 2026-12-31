pub mod svbus;

pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}
