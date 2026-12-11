//! Finding and loading the model.
//!
//! - `MODEL_PATH`: a local GGUF file (baked into an image, or mounted).
//! - Otherwise a URL is downloaded once into `MODEL_CACHE_DIR` (default
//!   `/models`), verified against its SHA-256, and reused: each runner's
//!   pinned default model, or `MODEL_URL` (with `MODEL_SHA256`) to pick
//!   another. Concurrent loads share one download through a lock file.
//! - `DEVICE`: `auto` (default), `cpu`, `vulkan`, `cuda` or `rocm`.

use std::fs::File;
use std::io::{BufWriter, Read, Write};
use std::path::{Path, PathBuf};
use std::time::Instant;

use aws_lc_rs::digest::{Context, SHA256};
use transcribe_cpp::{Backend, Model, ModelOptions};

use crate::{Error, Job, Result};

/// Load the configured model, downloading it first if needed.
/// `job` gets the progress reports when there is one (oneshot mode); a
/// worker loads before its first job and just logs.
pub fn load(job: Option<&Job>, default: &Source) -> Result<Model> {
    let path = resolve(job, default)?;
    report(job, "loading the model", None);
    let started = Instant::now();
    let options = ModelOptions {
        backend: device()?,
        ..ModelOptions::default()
    };
    let model = Model::load_with(&path, &options)
        .map_err(|e| Error::internal(format!("loading {}: {e}", path.display())))?;
    tracing::info!(
        "loaded {} ({} {}) on {} in {} ms",
        path.display(),
        model.arch(),
        model.variant(),
        model.backend(),
        started.elapsed().as_millis()
    );
    Ok(model)
}

fn device() -> Result<Backend> {
    Ok(match std::env::var("DEVICE").unwrap_or_default().trim() {
        "" | "auto" => Backend::Auto,
        "cpu" => Backend::Cpu,
        "vulkan" => Backend::Vulkan,
        "cuda" => Backend::Cuda,
        "rocm" => Backend::Rocm,
        other => {
            return Err(Error::internal(format!(
                "DEVICE={other:?}: use auto, cpu, vulkan, cuda or rocm"
            )));
        }
    })
}

/// The model file's path, downloading it into the cache if needed.
fn report(job: Option<&Job>, message: &str, fraction: Option<f64>) {
    match job {
        Some(job) => job.progress(message, fraction),
        None => tracing::info!("{message}"),
    }
}

/// A model to download: a URL pinned to an exact file, and its SHA-256.
pub struct Source {
    pub url: &'static str,
    pub sha256: &'static str,
}

fn resolve(job: Option<&Job>, default: &Source) -> Result<PathBuf> {
    if let Some(path) = std::env::var_os("MODEL_PATH") {
        return Ok(PathBuf::from(path));
    }
    // MODEL_URL replaces the default; its checksum is MODEL_SHA256 (optional).
    let (url, sha256) = match std::env::var("MODEL_URL") {
        Ok(url) => (
            url,
            std::env::var("MODEL_SHA256")
                .ok()
                .map(|s| s.trim().to_ascii_lowercase()),
        ),
        Err(_) => (default.url.to_string(), Some(default.sha256.to_string())),
    };
    let dir =
        PathBuf::from(std::env::var_os("MODEL_CACHE_DIR").unwrap_or_else(|| "/models".into()));
    let name = url
        .split(['?', '#'])
        .next()
        .and_then(|u| u.rsplit('/').next())
        .filter(|n| !n.is_empty() && !n.starts_with('.') && !n.contains(['\\', ':']))
        .ok_or_else(|| Error::internal(format!("MODEL_URL has no file name: {url}")))?;
    let path = dir.join(name);
    if path.is_file() {
        return Ok(path);
    }

    std::fs::create_dir_all(&dir)
        .map_err(|e| Error::internal(format!("creating {}: {e}", dir.display())))?;
    // One download at a time: other jobs wait here, then find the file.
    let lock_path = dir.join(format!(".{name}.lock"));
    let lock = File::create(&lock_path)
        .map_err(|e| Error::internal(format!("creating {}: {e}", lock_path.display())))?;
    lock.lock()
        .map_err(|e| Error::internal(format!("locking {}: {e}", lock_path.display())))?;
    if !path.is_file() {
        download(job, &url, &path, sha256.as_deref())?;
    }
    Ok(path)
}

fn download(job: Option<&Job>, url: &str, path: &Path, sha256: Option<&str>) -> Result<()> {
    let shown = url.split('?').next().unwrap_or(url);
    tracing::info!("downloading the model from {shown}");
    let failed = |e: &dyn std::fmt::Display| {
        Error::internal(format!("downloading the model from {shown}: {e}"))
    };
    let mut response = ureq::get(url).call().map_err(|e| failed(&e))?;
    let total: Option<u64> = response
        .headers()
        .get("content-length")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.parse().ok());

    let partial = path.with_extension("part");
    let file = File::create(&partial).map_err(|e| failed(&e))?;
    let mut out = BufWriter::with_capacity(1 << 20, file);
    let mut reader = response.body_mut().as_reader();
    let mut hasher = Context::new(&SHA256);
    let mut buf = vec![0u8; 1 << 20];
    let mut got = 0u64;
    let mut reported = Instant::now();
    loop {
        let n = reader.read(&mut buf).map_err(|e| failed(&e))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        out.write_all(&buf[..n]).map_err(|e| failed(&e))?;
        got += n as u64;
        if reported.elapsed().as_secs() >= 2 {
            reported = Instant::now();
            let fraction = total.filter(|&t| t > 0).map(|t| got as f64 / t as f64);
            report(
                job,
                &format!("downloading the model ({} MB)", got >> 20),
                fraction,
            );
        }
    }
    out.into_inner()
        .map_err(|e| failed(e.error()))?
        .sync_all()
        .map_err(|e| failed(&e))?;

    let digest = hex::encode(hasher.finish());
    if let Some(expected) = sha256
        && digest != expected
    {
        let _ = std::fs::remove_file(&partial);
        return Err(Error::internal(format!(
            "model checksum mismatch: got {digest}, MODEL_SHA256 is {expected}"
        )));
    }
    std::fs::rename(&partial, path).map_err(|e| failed(&e))?;
    tracing::info!(
        "model saved to {} ({got} bytes, sha256 {digest})",
        path.display()
    );
    Ok(())
}
