//! Speech recognition: one audio/video input in, `transcript.json` out.
//!
//! Params (all optional):
//!
//! ```json
//! {"input": "audio.flac", "language": "en", "style": "verbatim", "timestamps": "word"}
//! ```
//!
//! - `input`: which input file to use; needed only when there are several.
//! - `language`: an ISO code the model supports. Omitted, the model detects
//!   it (and `transcript.json`'s `language` is null).
//! - `style`: `verbatim` keeps fillers and repetitions, `clean` removes them
//!   (models without the feature ignore it).
//! - `timestamps`: `word` (default), `segment` or `none`.

use std::process::ExitCode;
use std::time::Instant;

use serde::{Deserialize, Serialize};
use transcribe_cpp::{Model, RunOptions, Session, TimestampKind, TranscriptStyle};
use transcribecpp_jobs::{Error, Job, Result, Task, audio, clock, model, ms};

/// Cohere Transcribe 2.0, 2B, Q8_0 (Apache-2.0), pinned to a commit.
const MODEL: model::Source = model::Source {
    url: "https://huggingface.co/handy-computer/cohere-transcribe-2.0-gguf/resolve/c5ee570b152bafdede71a08da15a10526d889209/cohere-transcribe-2.0-Q8_0.gguf",
    sha256: "5541edf296d1c2eac72aa299d653ad750dc1161c8986e1a3df560c3f1507d9ca",
};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Params {
    input: Option<String>,
    language: Option<String>,
    #[serde(default)]
    style: Style,
    #[serde(default)]
    timestamps: Timestamps,
}

#[derive(Deserialize, Default, Clone, Copy)]
#[serde(rename_all = "lowercase")]
enum Style {
    #[default]
    Verbatim,
    Clean,
}

#[derive(Deserialize, Default, Clone, Copy)]
#[serde(rename_all = "lowercase")]
enum Timestamps {
    #[default]
    Word,
    Segment,
    None,
}

/// `transcript.json`. Times are milliseconds from the start of the input.
#[derive(Serialize)]
struct Transcript<'a> {
    schema: &'static str,
    model: &'a ModelInfo,
    /// The language requested, or the one the model reported; null if neither.
    language: Option<String>,
    duration_ms: u64,
    text: String,
    segments: Vec<Span>,
    /// Empty unless word timestamps were requested and produced.
    words: Vec<Span>,
}

#[derive(Serialize)]
struct ModelInfo {
    arch: String,
    variant: String,
    backend: String,
}

#[derive(Serialize)]
struct Span {
    start_ms: u64,
    end_ms: u64,
    text: String,
}

struct Asr {
    info: ModelInfo,
    languages: Vec<String>,
    session: Session,
    // Keeps the weights loaded for the session's lifetime.
    _model: Model,
}

impl Task for Asr {
    fn load(job: Option<&Job>) -> Result<Self> {
        let model = model::load(job, &MODEL)?;
        let session = model
            .session()
            .map_err(|e| Error::internal(format!("creating a session: {e}")))?;
        Ok(Asr {
            info: ModelInfo {
                arch: model.arch(),
                variant: model.variant(),
                backend: model.backend(),
            },
            languages: model
                .capabilities()
                .map(|c| c.languages)
                .unwrap_or_default(),
            session,
            _model: model,
        })
    }

    fn run(&mut self, job: &Job) -> Result<()> {
        let params: Params = job.params()?;
        let input = job.input(params.input.as_deref())?;
        if let Some(language) = &params.language
            && !self.languages.is_empty()
            && !self.languages.contains(language)
        {
            return Err(Error::input(format!(
                "language {language:?} is not supported by this model (supported: {})",
                self.languages.join(", ")
            )));
        }

        job.progress("decoding the audio", None);
        let pcm = audio::decode(&input)?;
        let duration_ms = audio::duration_ms(pcm.len());
        if duration_ms < 100 {
            return Err(Error::input("the input's audio is empty"));
        }

        job.progress(
            &format!("transcribing {} of audio", clock(duration_ms)),
            None,
        );
        let options = RunOptions {
            timestamps: match params.timestamps {
                Timestamps::Word => TimestampKind::Word,
                Timestamps::Segment => TimestampKind::Segment,
                Timestamps::None => TimestampKind::None,
            },
            transcript_style: match params.style {
                Style::Verbatim => TranscriptStyle::Verbatim,
                Style::Clean => TranscriptStyle::Clean,
            },
            language: params.language.clone(),
            ..RunOptions::default()
        };
        let started = Instant::now();
        let result = self
            .session
            .run(&pcm, &options)
            .map_err(|e| Error::internal(format!("transcribing: {e}")))?;
        let elapsed = started.elapsed();
        if self.session.was_truncated() {
            tracing::warn!(
                "a piece of the audio hit the model's output cap; its text is cut short"
            );
        }
        tracing::info!(
            "transcribed {} of audio in {:.2} s ({:.0}x real time): {} words",
            clock(duration_ms),
            elapsed.as_secs_f64(),
            duration_ms as f64 / 1000.0 / elapsed.as_secs_f64().max(0.001),
            result.words.len(),
        );

        let span = |t0: i64, t1: i64, text: String| Span {
            start_ms: ms(t0),
            end_ms: ms(t1),
            text: text.trim().to_owned(),
        };
        let transcript = Transcript {
            schema: "asr.v1",
            model: &self.info,
            language: params.language.or(result.language),
            duration_ms,
            text: result.text,
            segments: result
                .segments
                .into_iter()
                .map(|s| span(s.t0_ms, s.t1_ms, s.text))
                .collect(),
            words: result
                .words
                .into_iter()
                .map(|w| span(w.t0_ms, w.t1_ms, w.text))
                .collect(),
        };
        job.write_output("transcript.json", &transcript)?;
        job.progress("done", Some(1.0));
        Ok(())
    }
}

fn main() -> ExitCode {
    transcribecpp_jobs::main::<Asr>()
}
