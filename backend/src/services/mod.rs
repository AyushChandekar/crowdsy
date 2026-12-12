//! Business-logic services shared by the HTTP routes.

pub mod geohash;
pub mod movement;
pub mod pet;
#[cfg(feature = "native-pet")]
pub mod pet_native;
pub mod pet_remote;
pub mod prediction;
pub mod routing;
pub mod storage;
pub mod weather;
