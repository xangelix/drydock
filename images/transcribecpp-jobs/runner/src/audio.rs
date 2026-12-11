//! Decoding any media file to what the models take: 16 kHz mono f32.

use std::io::Read;
use std::path::Path;
use std::process::{Command, Stdio};

use crate::{Error, Result};

pub const SAMPLE_RATE: usize = 16_000;

/// Decode the first audio stream of `path` with ffmpeg (`$FFMPEG`, default
/// `ffmpeg`). Holds the whole track in memory: about 230 MB per hour.
pub fn decode(path: &Path) -> Result<Vec<f32>> {
    let ffmpeg = std::env::var_os("FFMPEG").unwrap_or_else(|| "ffmpeg".into());
    let mut child = Command::new(&ffmpeg)
        .args(["-nostdin", "-hide_banner", "-loglevel", "error", "-i"])
        .arg(path)
        .args(["-map", "0:a:0", "-vn", "-ac", "1", "-ar"])
        .arg(SAMPLE_RATE.to_string())
        .args(["-f", "f32le", "pipe:1"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| Error::internal(format!("starting {}: {e}", ffmpeg.to_string_lossy())))?;

    // Drain stderr on a thread so neither pipe can fill and stall ffmpeg.
    let mut stderr = child.stderr.take().expect("piped");
    let errors = std::thread::spawn(move || {
        let mut text = String::new();
        let _ = (&mut stderr).take(64 * 1024).read_to_string(&mut text);
        text
    });

    let mut stdout = child.stdout.take().expect("piped");
    let mut pcm = Vec::new();
    let mut buf = vec![0u8; 256 * 1024];
    let mut filled = 0;
    loop {
        let n = stdout
            .read(&mut buf[filled..])
            .map_err(|e| Error::internal(format!("reading ffmpeg's output: {e}")))?;
        if n == 0 {
            break;
        }
        filled += n;
        let (samples, _) = buf[..filled].as_chunks::<4>();
        pcm.extend(samples.iter().map(|b| f32::from_le_bytes(*b)));
        // Keep a sample split across reads for the next one.
        let whole = samples.len() * 4;
        buf.copy_within(whole..filled, 0);
        filled -= whole;
    }
    let status = child
        .wait()
        .map_err(|e| Error::internal(format!("waiting for ffmpeg: {e}")))?;
    let errors = errors.join().unwrap_or_default();
    if status.success() {
        return Ok(pcm);
    }
    tracing::warn!("ffmpeg failed ({status}): {}", errors.trim());
    Err(if errors.contains("matches no streams") {
        Error::input("the input has no audio stream")
    } else {
        // ffmpeg's last line sums it up; earlier ones name local paths.
        let summary = errors.lines().map(str::trim).rfind(|l| !l.is_empty());
        Error::input(format!(
            "could not decode the input: {}",
            summary.unwrap_or("no error output")
        ))
    })
}

/// Duration of `samples` at 16 kHz, in milliseconds.
pub fn duration_ms(samples: usize) -> u64 {
    (samples as u64 * 1000) / SAMPLE_RATE as u64
}
