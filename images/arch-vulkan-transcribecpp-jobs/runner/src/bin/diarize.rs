//! Speaker diarization: one audio/video input in, `diarization.json` out
//! (who speaks when; no text).
//!
//! Params (all optional):
//!
//! ```json
//! {"input": "audio.flac"}
//! ```
//!
//! - `input`: which input file to use; needed only when there are several.

use std::collections::BTreeSet;
use std::process::ExitCode;
use std::time::Instant;

use serde::{Deserialize, Serialize};
use transcribe_cpp::{DiarizeOptions, DiarizeSession, Model};
use transcribecpp_jobs::{Error, Job, Result, Task, audio, clock, model, ms};

/// Nemotron 3 Diarization, Q8_0 (OpenMDW-1.1), pinned to a commit.
const MODEL: model::Source = model::Source {
    url: "https://huggingface.co/handy-computer/Nemotron-3-Diarization-gguf/resolve/dfb4385f5adcd8a108821404b787dbf3835b4590/Nemotron-3-Diarization-Q8_0.gguf",
    sha256: "8bb6dbb3de10c94f2b413e83e0219f6a7c4a86e3a9be3074e2b46e17b9770028",
};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Params {
    input: Option<String>,
}

/// `diarization.json`. Times are milliseconds from the start of the input.
#[derive(Serialize)]
struct Diarization<'a> {
    schema: &'static str,
    model: &'a ModelInfo,
    duration_ms: u64,
    /// Distinct speakers found.
    speakers: usize,
    /// Speaker turns in time order. Speakers are numbered 1, 2, ... in order
    /// of first appearance; turns of different speakers may overlap.
    turns: Vec<Turn>,
}

#[derive(Serialize)]
struct ModelInfo {
    arch: String,
    variant: String,
    backend: String,
}

#[derive(Serialize)]
struct Turn {
    start_ms: u64,
    end_ms: u64,
    speaker: u32,
}

struct Diarize {
    info: ModelInfo,
    session: DiarizeSession,
    // Keeps the weights loaded for the session's lifetime.
    _model: Model,
}

impl Task for Diarize {
    fn load(job: Option<&Job>) -> Result<Self> {
        let model = model::load(job, &MODEL)?;
        let session = model
            .diarize_session()
            .map_err(|e| Error::internal(format!("this model can't diarize: {e}")))?;
        Ok(Diarize {
            info: ModelInfo {
                arch: model.arch(),
                variant: model.variant(),
                backend: model.backend(),
            },
            session,
            _model: model,
        })
    }

    fn run(&mut self, job: &Job) -> Result<()> {
        let params: Params = job.params()?;
        let input = job.input(params.input.as_deref())?;

        job.progress("decoding the audio", None);
        let pcm = audio::decode(&input)?;
        let duration_ms = audio::duration_ms(pcm.len());
        if duration_ms < 100 {
            return Err(Error::input("the input's audio is empty"));
        }

        job.progress(
            &format!("finding speakers in {} of audio", clock(duration_ms)),
            None,
        );
        let started = Instant::now();
        let segments = self
            .session
            .run(&pcm, &DiarizeOptions::default())
            .map_err(|e| Error::internal(format!("diarizing: {e}")))?;
        let elapsed = started.elapsed();

        let mut turns: Vec<Turn> = segments
            .into_iter()
            .filter_map(|s| {
                let speaker = u32::try_from(s.speaker_id).ok().filter(|&id| id > 0)?;
                Some(Turn {
                    start_ms: ms(s.t0_ms),
                    end_ms: ms(s.t1_ms),
                    speaker,
                })
            })
            .collect();
        // The library groups turns by speaker; consumers want time order.
        turns.sort_by_key(|t| (t.start_ms, t.end_ms, t.speaker));
        let speakers = turns
            .iter()
            .map(|t| t.speaker)
            .collect::<BTreeSet<_>>()
            .len();
        tracing::info!(
            "diarized {} of audio in {:.2} s: {speakers} speakers, {} turns",
            clock(duration_ms),
            elapsed.as_secs_f64(),
            turns.len()
        );

        let output = Diarization {
            schema: "diarization.v1",
            model: &self.info,
            duration_ms,
            speakers,
            turns,
        };
        job.write_output("diarization.json", &output)?;
        job.progress("done", Some(1.0));
        Ok(())
    }
}

fn main() -> ExitCode {
    transcribecpp_jobs::main::<Diarize>()
}
