//! Shared plumbing for the job runners (`asr`, `diarize`) that
//! capstan runs. A runner knows nothing about HTTP, tenants
//! or object storage: it reads params and input files, writes output files.
//!
//! Two ways to run, picked by capstan's `JOB_MODE`:
//!
//! - **oneshot**: one process per job, described by env vars (`JOB_PARAMS`,
//!   `JOB_INPUT_DIR`, `JOB_OUTPUT_DIR`, `JOB_PROGRESS`, `JOB_ERROR_FILE`).
//!   Exit 0 on success, 2 for bad input, 1 otherwise.
//! - **worker** (`JOB_WORKER_SLOT` set): a long-lived process that loads the
//!   model once, prints `{"ready":true}`, then takes one job per stdin line
//!   (the same paths as JSON fields) and answers `{"ok":true}` or
//!   `{"ok":false,"error":"..."}`. The weights stay in (GPU) memory between
//!   jobs. Stdout carries only the protocol; everything else logs to stderr.

pub mod audio;
pub mod model;

use std::fmt;
use std::io::{BufRead, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};

/// Why a job failed.
#[derive(Debug)]
pub struct Error {
    /// The submitter's fault: bad params, unusable media.
    pub bad_input: bool,
    pub message: String,
}

impl Error {
    pub fn input(message: impl Into<String>) -> Self {
        Self {
            bad_input: true,
            message: message.into(),
        }
    }
    pub fn internal(message: impl Into<String>) -> Self {
        Self {
            bad_input: false,
            message: message.into(),
        }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

pub type Result<T> = std::result::Result<T, Error>;

/// A runner: state loaded once (the model), then any number of jobs.
pub trait Task: Sized {
    /// Load the model. `job` is the job being served in oneshot mode (for
    /// progress), `None` when a worker loads before its first job.
    fn load(job: Option<&Job>) -> Result<Self>;
    fn run(&mut self, job: &Job) -> Result<()>;
}

/// One job, as described by capstan.
#[derive(Deserialize)]
pub struct Job {
    #[serde(default)]
    pub id: String,
    pub params: PathBuf,
    pub input_dir: PathBuf,
    pub output_dir: PathBuf,
    pub progress: Option<PathBuf>,
    pub error_file: Option<PathBuf>,
}

fn required(name: &str) -> Result<PathBuf> {
    std::env::var_os(name).map(PathBuf::from).ok_or_else(|| {
        Error::internal(format!(
            "{name} is not set (run this through capstan)"
        ))
    })
}

impl Job {
    fn from_env() -> Result<Self> {
        Ok(Self {
            id: std::env::var("JOB_ID").unwrap_or_default(),
            params: required("JOB_PARAMS")?,
            input_dir: required("JOB_INPUT_DIR")?,
            output_dir: required("JOB_OUTPUT_DIR")?,
            progress: std::env::var_os("JOB_PROGRESS").map(PathBuf::from),
            error_file: std::env::var_os("JOB_ERROR_FILE").map(PathBuf::from),
        })
    }

    /// The params, strictly: unknown fields are an error, so a typo doesn't
    /// silently fall back to a default.
    pub fn params<T: DeserializeOwned>(&self) -> Result<T> {
        let bytes = std::fs::read(&self.params)
            .map_err(|e| Error::internal(format!("reading params: {e}")))?;
        let value: serde_json::Value = if bytes.iter().all(u8::is_ascii_whitespace) {
            serde_json::Value::Null
        } else {
            serde_json::from_slice(&bytes).map_err(|e| Error::input(format!("params: {e}")))?
        };
        // An empty or null params object means "all defaults".
        let value = if value.is_null() {
            serde_json::json!({})
        } else {
            value
        };
        serde_json::from_value(value).map_err(|e| Error::input(format!("params: {e}")))
    }

    /// The input file named `name`, or the only input when `name` is `None`.
    pub fn input(&self, name: Option<&str>) -> Result<PathBuf> {
        if let Some(name) = name {
            let path = self.input_dir.join(name);
            if name.contains('/') || !path.is_file() {
                return Err(Error::input(format!("no input named {name:?}")));
            }
            return Ok(path);
        }
        let entries: Vec<PathBuf> = std::fs::read_dir(&self.input_dir)
            .map_err(|e| Error::internal(format!("reading {}: {e}", self.input_dir.display())))?
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.is_file())
            .collect();
        match entries.as_slice() {
            [only] => Ok(only.clone()),
            [] => Err(Error::input("the job has no input file")),
            _ => Err(Error::input(
                "the job has several inputs; name one with \"input\"",
            )),
        }
    }

    /// Report progress (best effort): `{"message": ..., "fraction": ...}`.
    pub fn progress(&self, message: &str, fraction: Option<f64>) {
        tracing::info!("{message}");
        if let Some(path) = &self.progress {
            let body = serde_json::json!({ "message": message, "fraction": fraction });
            let _ = write_atomic(path, body.to_string().as_bytes());
        }
    }

    /// Write a JSON result to the output directory.
    pub fn write_output<T: Serialize>(&self, name: &str, value: &T) -> Result<()> {
        let json = serde_json::to_vec_pretty(value)
            .map_err(|e| Error::internal(format!("{name}: {e}")))?;
        write_atomic(&self.output_dir.join(name), &json)
            .map_err(|e| Error::internal(format!("writing {name}: {e}")))
    }

    fn record_error(&self, error: &Error) {
        if let Some(path) = &self.error_file {
            let _ = std::fs::write(path, &error.message);
        }
    }
}

/// Write beside `path`, then rename over it, so readers never see half a file.
pub fn write_atomic(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let mut tmp = path.as_os_str().to_owned();
    tmp.push(".tmp");
    std::fs::write(&tmp, bytes)?;
    std::fs::rename(&tmp, path)
}

/// The entry point of a runner binary.
pub fn main<T: Task>() -> ExitCode {
    // Logs go to stderr: in worker mode stdout carries the protocol.
    tracing_subscriber::fmt()
        .with_writer(std::io::stderr)
        .with_ansi(false)
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "info,transcribe_cpp=warn".into()),
        )
        .init();
    // Library and ggml diagnostics through `log`, then the backend modules
    // (a no-op unless transcribe.cpp was built with loadable backends).
    transcribe_cpp::init_logging();
    if let Err(e) = transcribe_cpp::init_backends_default() {
        tracing::error!("initializing compute backends: {e}");
        return ExitCode::FAILURE;
    }
    if std::env::var_os("JOB_WORKER_SLOT").is_some() {
        worker::<T>()
    } else {
        oneshot::<T>()
    }
}

fn oneshot<T: Task>() -> ExitCode {
    let job = match Job::from_env() {
        Ok(job) => job,
        Err(e) => {
            tracing::error!("{e}");
            return ExitCode::FAILURE;
        }
    };
    match T::load(Some(&job)).and_then(|mut task| task.run(&job)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            tracing::error!("{e}");
            job.record_error(&e);
            ExitCode::from(if e.bad_input { 2 } else { 1 })
        }
    }
}

fn worker<T: Task>() -> ExitCode {
    // Keep the real stdout for the protocol, and point fd 1 at stderr so
    // anything a library prints can't interleave with it.
    let mut protocol = match protocol_stdout() {
        Ok(file) => file,
        Err(e) => {
            tracing::error!("setting up the protocol stream: {e}");
            return ExitCode::FAILURE;
        }
    };
    let mut task = match T::load(None) {
        Ok(task) => task,
        Err(e) => {
            tracing::error!("{e}");
            return ExitCode::FAILURE;
        }
    };
    let say = |out: &mut std::fs::File, value: serde_json::Value| -> std::io::Result<()> {
        writeln!(out, "{value}")?;
        out.flush()
    };
    if say(&mut protocol, serde_json::json!({ "ready": true })).is_err() {
        return ExitCode::FAILURE;
    }
    for line in std::io::stdin().lock().lines() {
        let Ok(line) = line else { break };
        let reply = match serde_json::from_str::<Job>(&line) {
            Err(e) => serde_json::json!({ "ok": false, "error": format!("bad job request: {e}") }),
            Ok(job) => {
                tracing::info!("job {}", job.id);
                match task.run(&job) {
                    Ok(()) => serde_json::json!({ "ok": true }),
                    Err(e) => {
                        tracing::error!("{e}");
                        job.record_error(&e);
                        serde_json::json!({ "ok": false, "error": e.message })
                    }
                }
            }
        };
        if say(&mut protocol, reply).is_err() {
            break;
        }
    }
    // Stdin closed: capstan is shutting down.
    ExitCode::SUCCESS
}

/// Duplicate stdout for the protocol, then make fd 1 a copy of stderr.
fn protocol_stdout() -> std::io::Result<std::fs::File> {
    let stdout: OwnedFd = std::io::stdout().as_fd().try_clone_to_owned()?;
    // SAFETY: dup2 onto fd 1 with valid descriptors; nothing else holds a
    // Rust-level handle that assumes fd 1's identity.
    if unsafe { libc::dup2(libc::STDERR_FILENO, libc::STDOUT_FILENO) } < 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok(std::fs::File::from(stdout))
}

/// `m:ss` or `h:mm:ss`.
pub fn clock(ms: u64) -> String {
    let s = (ms + 500) / 1000;
    if s >= 3600 {
        format!("{}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60)
    } else {
        format!("{}:{:02}", s / 60, s % 60)
    }
}

/// Milliseconds from transcribe.cpp's signed times.
pub fn ms(value: i64) -> u64 {
    u64::try_from(value).unwrap_or(0)
}
